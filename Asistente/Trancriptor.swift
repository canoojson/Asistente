//
//  Trancriptor.swift
//  Asistente
//
//

import AVFoundation
import Speech

enum ErrorTranscriptor: Error {
    case formatoNoDisponible
    case conversorNoDisponible
    case sinPermiso
}

final class Transcriptor {
    private var motorAudio = AVAudioEngine()
    private var vigia: Task<Void, Never>?
    private var analizador: SpeechAnalyzer?
    private var continuacion: AsyncStream<AnalyzerInput>.Continuation?
    private var tareaResultados: Task<String, any Error>?
    /// Lo que se lleva entendido, según hablas (puede corregirse sobre la marcha).
    var alOir: (String) -> Void = { _ in }
    var medidor = Medidor()
    
    private var oido = ""

    func preparar() async throws{
        // El permiso, al arrancar: si salta con 🎤 pulsada, se pierde el momento de soltarla.
        if !(await AVCaptureDevice.requestAccess(for: .audio)) { print("Sin permiso para el micrófono") }
        let modulo = crearModulo()
        if let peticion = try await AssetInventory.assetInstallationRequest(supporting:[modulo]){
            print("Descargando el modelo de voz en español...")
            try await peticion.downloadAndInstall()
        }
        // Precalentar el micrófono: el primer acceso a inputNode tarda varios segundos
        // (crea la unidad de audio y cambia de dispositivo). Mejor pagarlo al arrancar.
        Microfono.usarIntegrado(en: motorAudio)
        _ = motorAudio.inputNode.outputFormat(forBus: 0)
        print("Modelo de voz listo")
    }
    
    func empezar() async throws {
        descartar() // por si quedó una grabación a medias
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw ErrorTranscriptor.sinPermiso }
        medidor.reiniciar()
        oido = ""
        Grabadora.vaciar()
        let modulo = crearModulo()
        let analizador = SpeechAnalyzer(modules: [modulo])
        
        guard let formato = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [modulo]) else {
            throw ErrorTranscriptor.formatoNoDisponible
        }
        
        let (flujo, continuacion) = AsyncStream<AnalyzerInput>.makeStream()
        
        tareaResultados = Task {
            var texto = ""
            for try await resultado in modulo.results {
                let trozo = String(resultado.text.characters)
                // Los provisionales solo se enseñan; al texto final van los definitivos.
                if resultado.isFinal { texto += trozo }
                guard !Task.isCancelled else { break }
                oido = resultado.isFinal ? texto : texto + trozo
                alOir(oido)
            }
            return texto
        }
        // Antes de arrancar, para que terminar() y descartar() lo encuentren si algo falla.
        self.analizador = analizador
        self.continuacion = continuacion
        try await analizador.start(inputSequence: flujo)
        motorAudio.inputNode.removeTap(onBus: 0)
        Microfono.usarIntegrado(en: motorAudio)
        try Self.conectarMicrofono(motorAudio, a:continuacion, formato: formato, medidor: medidor)
        try motorAudio.start()
        // Tras un rato parado (o al cambiar algo del audio) el motor puede arrancar sin dar sonido.
        vigia = Task { [weak self] in
            for _ in 0 ..< 2 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled, let continuacion = self.continuacion, self.medidor.ultimoSonido == nil else { return }
                print("El micro no da sonido; lo abro de nuevo")
                self.motorAudio.inputNode.removeTap(onBus: 0)
                self.motorAudio.stop()
                self.motorAudio = AVAudioEngine()
                Microfono.usarIntegrado(en: self.motorAudio)
                do {
                    try Self.conectarMicrofono(self.motorAudio, a: continuacion, formato: formato, medidor: self.medidor)
                    try self.motorAudio.start()
                } catch { print("No se pudo reabrir el micro: \(error)") }
            }
        }
    }
    
    /// Para de grabar y devuelve lo dicho. Si el analizador no acaba a tiempo, lo que se llevara oído.
    func terminar() async -> String {
        pararMicro()
        guard let analizador, let resultados = tareaResultados else { return "" }
        self.analizador = nil
        tareaResultados = nil
        let final = Task { () async throws -> String in
            try await analizador.finalizeAndFinishThroughEndOfInput()
            return try await resultados.value
        }
        if let texto = await conLimite(.seconds(5), final) { return texto }
        print("La transcripción no ha terminado; uso lo que llevaba: \(oido)")
        resultados.cancel()
        Task { await analizador.cancelAndFinishNow() }
        return oido
    }

    /// Tira lo grabado sin transcribirlo.
    func descartar() {
        pararMicro()
        tareaResultados?.cancel()
        tareaResultados = nil
        if let analizador { Task { await analizador.cancelAndFinishNow() } }
        analizador = nil
    }

    private func pararMicro() {
        vigia?.cancel()
        motorAudio.stop()
        medidor.valor = 0
        motorAudio.inputNode.removeTap(onBus: 0)
        continuacion?.finish()
        continuacion = nil
    }

    private func crearModulo() -> SpeechTranscriber {
            SpeechTranscriber(locale: Locale(identifier: "es-ES"),
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
    }
    
    nonisolated private static func conectarMicrofono(
        _ motor: AVAudioEngine,
        a continuacion: AsyncStream<AnalyzerInput>.Continuation,
        formato destino: AVAudioFormat,
        medidor: Medidor
    ) throws {
        let entrada = motor.inputNode
        let origen = entrada.outputFormat(forBus: 0)
        guard let conversor = Conversor(de: origen, a: destino) else {
            throw ErrorTranscriptor.conversorNoDisponible
        }

        // installAudioTap (macOS 27) sustituye a installTap: el bloque es @Sendable
        // y recibe buffers de solo lectura, seguros entre hilos.
        try entrada.installAudioTap(onBus: 0, bufferSize: 4096, format: origen) { lectura, _ in
            let buffer = AVAudioPCMBuffer(copying: lectura)
            medidor.medir(buffer)
            if let salida = conversor.convertir(buffer) {
                Grabadora.recibir(salida)
                continuacion.yield(AnalyzerInput(buffer: salida))
            }
        }
    }
}

/// Convierte el audio del micro al formato que pide SpeechAnalyzer.
/// Solo se usa desde el hilo de audio del tap, de uno en uno: por eso es seguro marcarlo @unchecked Sendable.
nonisolated final class Conversor: @unchecked Sendable {
    private let conversor: AVAudioConverter
    private let destino: AVAudioFormat
    private let proporcion: Double

    init?(de origen: AVAudioFormat, a destino: AVAudioFormat) {
        guard let conversor = AVAudioConverter(from: origen, to: destino) else { return nil }
        self.conversor = conversor
        self.destino = destino
        self.proporcion = destino.sampleRate / origen.sampleRate
    }

    func convertir(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let capacidad = AVAudioFrameCount(Double(buffer.frameLength) * proporcion) + 1
        guard let salida = AVAudioPCMBuffer(pcmFormat: destino, frameCapacity: capacidad) else { return nil }

        var entregado = false
        var error: NSError?
        conversor.convert(to: salida, error: &error) { _, estado in
            if entregado {
                estado.pointee = .noDataNow
                return nil
            }
            entregado = true
            estado.pointee = .haveData
            return buffer
        }
        return (error == nil && salida.frameLength > 0) ? salida : nil
    }
}
