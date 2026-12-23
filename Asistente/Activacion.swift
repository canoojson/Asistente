//
//  Activacion.swift
//  Asistente
//
//  "Oye, asistente…" sin tocar la tecla. Apagado por defecto: tiene el micro siempre abierto.
//  Todo en local. Solo se transcribe cuando hay sonido (Puerta), y lo que se oye antes de
//  la palabra de activación se tira: ni se guarda ni va al registro.
//

import AVFoundation
import Speech

final class Activacion {
    var alActivar: () -> Void = {}
    var alOir: (String) -> Void = { _ in }
    /// La orden, ya sin la palabra; vacía si no se dijo nada más.
    var alTerminar: (String) -> Void = { _ in }
    var medidor = Medidor()

    /// Mientras aprende el nombre: le llega cada frase tal cual, y no se activa.
    var aprendiendo: ((String) -> Void)?

    private(set) var encendida = false
    private var motor: AVAudioEngine?
    private var puerta: Puerta?
    private var analizador: SpeechAnalyzer?
    private var resultados: Task<Void, Never>?
    private var vigia: Task<Void, Never>?
    private var reaperturas = 0
    private var activada = false
    private var orden = ""
    private var ultimoCambio = Date()
    private var desde = Date()
    private var abierta = Date()

    /// Lo que va detrás de "oye, asistente"; nil si no se ha dicho.
    nonisolated static func trasLaPalabra(_ texto: String) -> String? {
        // Límite de palabra simple: con el normal, "pan.Oye" cuenta como una sola palabra.
        let r = /(?i)\b(?:oyes?|oye a|hoy|hey|ey|eh|hola)[\s,.!¡¿?]+asistent[ea]\b[\s,.:!?]*/.wordBoundaryKind(.simple)
        guard let ultima = texto.matches(of: r).last else { return Nombre.esPropio ? Nombre.tras(texto) : nil }
        return String(texto[ultima.range.upperBound...])
    }

    func encender() async {
        guard !encendida else { return }
        encendida = true
        Grabadora.vaciar()
        do {
            let motor = AVAudioEngine()
            Microfono.usarIntegrado(en: motor)
            let puerta = try await preparar(origen: motor.inputNode.outputFormat(forBus: 0))
            guard encendida else { return apagar() }
            try Self.conectar(motor, a: puerta)
            try motor.start()
            self.motor = motor
            abierta = Date()
            print("👂 Atento a «oye, asistente»\(Nombre.esPropio ? " y «oye, \(Nombre.actual)»" : "")")
        } catch {
            print("No puedo estar atento a la palabra: \(error)")
            apagar()
        }
    }

    func apagar() {
        encendida = false
        activada = false
        motor?.inputNode.removeTap(onBus: 0)
        motor?.stop()
        motor = nil
        puerta?.cerrar()
        puerta = nil
        resultados?.cancel()
        vigia?.cancel()
        if let analizador { Task { await analizador.cancelAndFinishNow() } }
        analizador = nil
        medidor.valor = 0
    }

    /// Aparte del micro, para poder probarlo con un fichero de audio.
    func preparar(origen: AVAudioFormat) async throws -> Puerta {
        // Sin fastResults no suelta ni una palabra hasta tener muchos segundos de audio.
        let modulo = SpeechTranscriber(locale: Locale(identifier: "es-ES"), transcriptionOptions: [],
                                       reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        let analizador = SpeechAnalyzer(modules: [modulo])
        guard let formato = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [modulo]),
              let conversor = Conversor(de: origen, a: formato) else { throw ErrorTranscriptor.formatoNoDisponible }
        let (flujo, continuacion) = AsyncStream<AnalyzerInput>.makeStream()
        let puerta = Puerta(conversor: conversor, salida: continuacion, medidor: medidor) {
            // Se ha callado: que dé la frase por buena ya, sin esperar más audio.
            Task { try? await analizador.finalize(through: nil) }
        }
        activada = false
        orden = ""
        resultados = Task { [weak self] in
            var firme = ""
            do {
                for try await r in modulo.results {
                    guard let self, !Task.isCancelled else { return }
                    let trozo = String(r.text.characters)
                    let todo = firme.isEmpty ? trozo : firme + " " + trozo
                    if let aprendiendo = self.aprendiendo {
                        if r.isFinal, trozo.contains(where: \.isLetter) { aprendiendo(trozo) }
                        continue
                    }
                    if r.isFinal { firme = todo }
                    self.oido(todo)
                    if r.isFinal, !self.activada, trozo.localizedCaseInsensitiveContains("asistent") {
                        print("👂 He oído «asistente», pero no «oye, asistente»") // sin decir el resto
                    }
                    // Sin activar, no hace falta recordar más que el final.
                    if !self.activada, r.isFinal { firme = String(firme.suffix(40)) }
                }
            } catch { print("La escucha continua se ha parado: \(error)") }
        }
        try await analizador.start(inputSequence: flujo)
        self.analizador = analizador
        self.puerta = puerta
        vigilar()
        return puerta
    }

    private func oido(_ texto: String) {
        guard let resto = Self.trasLaPalabra(texto) else { return }
        if !activada {
            activada = true
            Grabadora.vaciar(dejando: 3) // lo de antes de llamarle no se guarda
            desde = Date()
            ultimoCambio = Date()
            puerta?.siempreAbierta = true
            alActivar()
        }
        if resto != orden {
            orden = resto
            ultimoCambio = Date()
            alOir(resto)
        }
    }

    /// Da la orden por acabada tras un silencio.
    private func vigilar() {
        vigia?.cancel()
        vigia = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { return }
                guard self.activada else {
                    // Micro muerto (tras reposo, o al cambiar algo del audio): se abre otra vez, cada vez con más calma.
                    let sinSonido = Date().timeIntervalSince(max(self.medidor.ultimoSonido ?? .distantPast, self.abierta))
                    if sinSonido < 1 { self.reaperturas = 0 }
                    if self.motor != nil, sinSonido > min(4 * pow(2, Double(self.reaperturas)), 120) {
                        self.reaperturas += 1
                        print("👂 El micro no da sonido; lo abro de nuevo")
                        self.apagar()
                        Task { await self.encender() }
                        return
                    }
                    continue
                }
                let callado = min(Date().timeIntervalSince(self.ultimoCambio), self.puerta?.silencio ?? 0)
                let vacia = self.orden.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty
                guard callado > (vacia ? 5 : 1.3) || Date().timeIntervalSince(self.desde) > 30 else { continue }
                // Las últimas palabras pueden estar aún sin salir.
                if !vacia, let analizador = self.analizador {
                    _ = await conLimite(.seconds(1), Task { () async throws -> Bool in
                        try await analizador.finalize(through: nil)
                        return true
                    })
                    try? await Task.sleep(for: .milliseconds(100))
                    guard self.activada, !Task.isCancelled else { return }
                }
                let orden = vacia ? "" : self.orden
                self.apagar()
                self.alTerminar(orden)
                return
            }
        }
    }

    nonisolated private static func conectar(_ motor: AVAudioEngine, a puerta: Puerta) throws {
        try motor.inputNode.installAudioTap(onBus: 0, bufferSize: 4096, format: motor.inputNode.outputFormat(forBus: 0)) { lectura, _ in
            puerta.recibir(AVAudioPCMBuffer(copying: lectura))
        }
    }
}

/// Deja pasar el audio solo cuando alguien habla, con medio segundo de antes para no comerse el "oye".
/// `recibir` llega siempre del hilo de audio, de uno en uno; lo compartido va con cerrojo.
nonisolated final class Puerta: @unchecked Sendable {
    private let conversor: Conversor
    private let salida: AsyncStream<AnalyzerInput>.Continuation
    private let medidor: Medidor
    private let alCallar: @Sendable () -> Void
    private let cerrojo = NSLock()
    private var previos: [AVAudioPCMBuffer] = []
    private var ultimaVoz = Date()
    private var abierta = false
    private var ruido: Float = 0.1
    private var _siempre = false
    private let margen: Float

    /// `margen`: cuánto tiene que sobresalir del ruido de fondo para contar como voz.
    init(conversor: Conversor, salida: AsyncStream<AnalyzerInput>.Continuation, medidor: Medidor, margen: Float = 0.18,
         alCallar: @escaping @Sendable () -> Void) {
        self.alCallar = alCallar
        self.margen = margen
        self.conversor = conversor
        self.salida = salida
        self.medidor = medidor
    }

    var siempreAbierta: Bool {
        get { cerrojo.withLock { _siempre } }
        set { cerrojo.withLock { _siempre = newValue } }
    }
    var silencio: TimeInterval { cerrojo.withLock { Date().timeIntervalSince(ultimaVoz) } }
    func cerrar() { salida.finish() }

    func recibir(_ buffer: AVAudioPCMBuffer) {
        medidor.medir(buffer)
        let nivel = medidor.valor
        // El ruido de fondo se aprende: baja enseguida y sube muy despacio.
        ruido = nivel < ruido ? nivel : ruido + (nivel - ruido) * 0.005
        let hayVoz = nivel > ruido + margen
        guard let listo = conversor.convertir(buffer) else { return }
        Grabadora.recibir(listo)
        let pasa = cerrojo.withLock { () -> Bool in
            if hayVoz { ultimaVoz = Date() }
            return _siempre || Date().timeIntervalSince(ultimaVoz) < 1.2
        }
        if pasa {
            if !abierta { previos.forEach { salida.yield(AnalyzerInput(buffer: $0)) }; previos = [] }
            salida.yield(AnalyzerInput(buffer: listo))
        } else {
            if abierta { alCallar() }
            previos.append(listo)
            if previos.count > 6 { previos.removeFirst() }
        }
        abierta = pasa
    }
}
