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
}

final class Transcriptor {
    private let motorAudio = AVAudioEngine()
    private var analizador: SpeechAnalyzer?
    private var continuacion: AsyncStream<AnalyzerInput>.Continuation?
    private var tareaResultados: Task<String, any Error>?
    
    func preparar() async throws{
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
        let modulo = crearModulo()
        let analizador = SpeechAnalyzer(modules: [modulo])
        
        guard let formato = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [modulo]) else {
            throw ErrorTranscriptor.formatoNoDisponible
        }
        
        let (flujo, continuacion) = AsyncStream<AnalyzerInput>.makeStream()
        
        tareaResultados = Task {
            var texto = ""
            for try await resultado in modulo.results {
                texto += String(resultado.text.characters)
            }
            return texto
        }
        try await analizador.start(inputSequence: flujo)
        motorAudio.inputNode.removeTap(onBus: 0)
        Microfono.usarIntegrado(en: motorAudio)
        try Self.conectarMicrofono(motorAudio, a:continuacion, formato: formato)
        try motorAudio.start()
        
        self.analizador = analizador
        self.continuacion = continuacion
    }
    
    func terminar() async throws -> String{
        motorAudio.stop()
        
        motorAudio.inputNode.removeTap(onBus: 0)
        
        continuacion?.finish()
        try await analizador?.finalizeAndFinishThroughEndOfInput()
        let texto = try await tareaResultados?.value ?? ""
        
        analizador = nil
        continuacion = nil
        tareaResultados = nil
        
        return texto
    }
    
    private func crearModulo() -> SpeechTranscriber {
            SpeechTranscriber(locale: Locale(identifier: "es-ES"),
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: []
        )
    }
    
    nonisolated private static func conectarMicrofono(
        _ motor: AVAudioEngine,
        a continuacion: AsyncStream<AnalyzerInput>.Continuation,
        formato destino: AVAudioFormat
    ) throws {
        let entrada = motor.inputNode
        let origen = entrada.outputFormat(forBus: 0)
        guard let conversor = Conversor(de: origen, a: destino) else {
            throw ErrorTranscriptor.conversorNoDisponible
        }

        // installAudioTap (macOS 27) sustituye a installTap: el bloque es @Sendable
        // y recibe buffers de solo lectura, seguros entre hilos.
        try entrada.installAudioTap(onBus: 0, bufferSize: 4096, format: origen) { lectura, _ in
            if let salida = conversor.convertir(AVAudioPCMBuffer(copying: lectura)) {
                continuacion.yield(AnalyzerInput(buffer: salida))
            }
        }
    }
}

/// Convierte el audio del micro al formato que pide SpeechAnalyzer.
/// Solo se usa desde el hilo de audio del tap, de uno en uno: por eso es seguro marcarlo @unchecked Sendable.
nonisolated private final class Conversor: @unchecked Sendable {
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
