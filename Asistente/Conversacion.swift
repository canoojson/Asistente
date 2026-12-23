//
//  Conversacion.swift
//  Asistente
//
//  Seguir hablando sin repetir "oye, asistente": el micro se abre mientras contesta, para poder
//  cortarle, y se queda unos segundos después por si quieres decir algo más.
//
//  Para no oírse a sí mismo: la cancelación de eco de macOS y, por si se cuela algo, se descarta lo
//  que coincide con lo que está diciendo (Eco). No se guarda ni va al registro nada que no sea tuyo.
//

import AVFoundation
import os
import Speech

/// Separa en lo oído lo que dice el propio asistente de lo que dice el usuario.
nonisolated enum Eco {
    static func palabras(_ s: String) -> [String] {
        Apps.normalizar(s).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Desde qué palabra de `oidas` habla el usuario. El eco llega en el orden en que se dice:
    /// se va siguiendo por dónde va, y lo de después del último tramo reconocido es del usuario.
    static func inicioUsuario(_ oidas: [String], diciendo: [String]) -> Int {
        guard !diciendo.isEmpty else { return 0 }
        var p = 0, seguidas = 0, corte = 0
        for (i, w) in oidas.enumerated() {
            let ventana = p ..< min(p + 14, diciendo.count)
            if let j = ventana.first(where: { iguales(diciendo[$0], w) }) {
                seguidas = j <= p + 1 ? seguidas + 1 : 1
                p = j + 1
                // Una palabra suelta que coincide ("de", "que") no demuestra nada; dos seguidas, sí.
                if seguidas >= 2 || i == 0 && w.count > 3 { corte = i + 1 }
            } else { seguidas = 0 }
        }
        return corte
    }

    /// El eco se transcribe regular: "Iniesta" puede llegar como "iniestas".
    private static func iguales(_ a: String, _ b: String) -> Bool {
        a == b || a.count > 4 && b.count > 4 && a.prefix(4) == b.prefix(4)
    }

    /// Lo que basta con decir solo para cortarle.
    static let cortes: Set<String> = ["calla", "callate", "espera", "basta", "silencio", "asistente", "para"]

    /// Lo que el transcriptor saca de un ruido o de un resto de eco. Solas no son una petición,
    /// salvo que se acabe de preguntar algo.
    static let sueltas: Set<String> = ["no", "si", "eh", "ah", "oh", "uh", "mm", "hm", "y", "a", "o", "e", "ya", "bueno", "que", "hoy", "en", "de", "la", "el", "es", "un", "pues", "vale", "claro", "ok", "lo", "se", "me", "esta", "asi", "ay", "ja", "hola"]

    static func esRuido(_ palabras: [String]) -> Bool {
        // Un trozo de sílaba ("po"): resto de su propia voz que la cancelación de eco no quita.
        if palabras.count == 1, let p = palabras.first, p.count <= 3, p.allSatisfy(\.isLetter) { return true }
        return palabras.count <= 6 && palabras.allSatisfy(sueltas.contains)
    }

    static func interrumpe(_ usuario: [String]) -> Bool {
        usuario.count >= 2 && !esRuido(usuario) || usuario.count == 1 && usuario.first.map { cortes.contains($0) } ?? false
    }

    /// Lo que se dice para acabar, no para pedir algo.
    static func despide(_ texto: String) -> Bool {
        Ordenes.es(palabras(texto).joined(separator: " "),
                   #"^(no |vale |pues |ok )*(nada( mas)?|gracias|muchas gracias|eso es todo|ya esta|adios|hasta luego|para( ya)?|calla(te)?|silencio|basta|dejalo|vale|ok)( (vale|gracias|muchas gracias|nada mas|asistente|adios))*$"#)
    }
}

final class Conversacion {
    /// Ha empezado a hablar encima: hay que callarse.
    var alInterrumpir: () -> Void = {}
    var alOir: (String) -> Void = { _ in }
    /// Lo que ha dicho; vacío si ha pasado el rato sin decir nada.
    var alTerminar: (String) -> Void = { _ in }
    var medidor = Medidor()

    static let esperaRespuesta: TimeInterval = 6

    private(set) var encendida = false
    private var intento = 0
    private var motor: AVAudioEngine?
    private var puerta: Puerta?
    private var analizador: SpeechAnalyzer?
    private var resultados: Task<Void, Never>?
    private var vigia: Task<Void, Never>?

    private var hablando = false
    private var diciendo: [String] = []
    /// Palabras y texto oídos desde que se abrió el micro.
    private var oido = ""
    /// Palabras del principio que son eco, contadas al acabar él de hablar.
    private var saltar = 0
    /// Acaba de preguntar algo: un «sí» o un «no» a secas es una respuesta.
    private var haPreguntado = false
    /// Con la tecla pulsada: no se acaba hasta que se suelte.
    private var sostenida = false
    private var ultimoOido = Date()
    private var activada = false
    private var orden = ""
    private var ultimoCambio = Date()
    private var desde = Date()
    /// Para medir la cancelación de eco, sin guardar lo que se oye.
    private(set) var cuentas = (eco: 0, ajenas: 0)
    private(set) var restos: [String] = []

    /// Abre el micro mientras se dice `texto`. `sinEco: false` solo para comparar en las pruebas.
    func encender(diciendo texto: String, sinEco: Bool = true) async {
        apagar()
        encendida = true
        intento += 1
        let mio = intento
        hablando = true
        diciendo = Eco.palabras(texto)
        haPreguntado = texto.trimmingCharacters(in: .whitespaces).hasSuffix("?")
        (oido, orden, saltar, activada, cuentas) = ("", "", 0, false, (0, 0))
        desde = Date()
        sostenida = false
        medidor.reiniciar()
        Grabadora.vaciar()
        do {
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw ErrorTranscriptor.sinPermiso }
            let motor = AVAudioEngine()
            if sinEco {
                try motor.inputNode.setVoiceProcessingEnabled(true)
                motor.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            } else {
                Microfono.usarIntegrado(en: motor)
            }
            let formato = motor.inputNode.outputFormat(forBus: 0)
            guard formato.sampleRate > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: formato.sampleRate, channels: 1) else {
                throw ErrorTranscriptor.formatoNoDisponible
            }
            let modulo = SpeechTranscriber(locale: Locale(identifier: "es-ES"), transcriptionOptions: [],
                                           reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            let analizador = SpeechAnalyzer(modules: [modulo])
            guard let destino = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [modulo]),
                  let conversor = Conversor(de: mono, a: destino) else { throw ErrorTranscriptor.formatoNoDisponible }
            let (flujo, continuacion) = AsyncStream<AnalyzerInput>.makeStream()
            let puerta = Puerta(conversor: conversor, salida: continuacion, medidor: medidor, margen: 0.3) {
                Task { try? await analizador.finalize(through: nil) }
            }
            try await analizador.start(inputSequence: flujo)
            // Mientras se preparaba ha podido acabar o pulsarse la tecla.
            guard mio == intento, encendida else {
                puerta.cerrar()
                await analizador.cancelAndFinishNow()
                return
            }
            (self.analizador, self.puerta) = (analizador, puerta)
            resultados = Task { [weak self] in
                var firme = ""
                do {
                    for try await r in modulo.results {
                        guard let self, !Task.isCancelled else { return }
                        let todo = firme + " " + String(r.text.characters)
                        if r.isFinal { firme = todo }
                        self.recibir(todo)
                    }
                } catch { print("La conversación se ha parado: \(error)") }
            }
            try Self.conectar(motor, mono: mono, a: puerta)
            try motor.start()
            self.motor = motor
            vigilar()
        } catch {
            print("No puedo escuchar mientras hablo: \(error)")
            if mio == intento { apagar() }
        }
    }

    /// Ha terminado de hablar: desde ahora, todo lo que se oiga es del usuario.
    func heAcabado() {
        guard encendida, hablando else { return }
        let palabras = Eco.palabras(oido)
        saltar = Eco.inicioUsuario(palabras, diciendo: diciendo)
        cuentas = (saltar, palabras.count - saltar)
        restos = Array(palabras.dropFirst(saltar)).filter(Eco.sueltas.contains)
        // Lo oído mientras hablaba y que no bastó para cortarle no es una contestación, salvo que sea de ahora mismo.
        if Date().timeIntervalSince(ultimoOido) > 1 || Eco.esRuido(Array(palabras.dropFirst(saltar))) { saltar = palabras.count }
        hablando = false
        desde = Date()
        ultimoCambio = Date()
        recibir(oido) // por si ya había empezado a contestar
    }

    /// Han pulsado la tecla con este micro ya abierto: se aprovecha, en vez de perder un segundo
    /// (y las primeras palabras) abriendo otro. false si no está listo.
    func sostener() -> Bool {
        guard encendida, motor != nil else { return false }
        let teniaAlgo = !hablando && activada
        if !teniaAlgo { saltar = Eco.palabras(oido).count }
        hablando = false
        sostenida = true
        haPreguntado = true // lo que diga con la tecla pulsada va en serio, aunque sea "no"
        desde = Date()
        ultimoCambio = Date()
        puerta?.siempreAbierta = true
        return true
    }

    func soltar() {
        guard encendida, sostenida else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200)) // lo que aún viene de camino
            guard let self, self.encendida, self.sostenida else { return }
            if let analizador = self.analizador {
                _ = await conLimite(.seconds(2), Task { () async throws -> Bool in
                    try await analizador.finalize(through: nil)
                    return true
                })
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard self.encendida, self.sostenida else { return }
            let orden = self.orden
            self.apagar()
            self.alTerminar(orden)
        }
    }

    func apagar() {
        sostenida = false
        intento += 1
        encendida = false
        hablando = false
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

    private func recibir(_ texto: String) {
        guard encendida else { return }
        if texto != oido { ultimoOido = Date() }
        oido = texto
        let palabras = Eco.palabras(texto)
        if hablando {
            let inicio = Eco.inicioUsuario(palabras, diciendo: diciendo)
            guard Eco.interrumpe(Array(palabras.dropFirst(inicio))) else { return }
            saltar = inicio
            hablando = false
            desde = Date()
            print("✋ Le has cortado (volumen \(String(format: "%.2f", medidor.pico)))")
            Grabadora.guardar("corte")
            alInterrumpir()
        }
        let mio = Self.sinPrimeras(saltar, de: texto)
        guard !Eco.palabras(mio).isEmpty, mio != orden else { return }
        activada = true
        puerta?.siempreAbierta = true
        orden = mio
        ultimoCambio = Date()
        if haPreguntado || !Eco.esRuido(Eco.palabras(mio)) { alOir(mio) }
    }

    /// El texto sin sus primeras `n` palabras, con sus tildes y signos.
    nonisolated static func sinPrimeras(_ n: Int, de texto: String) -> String {
        var quedan = n, i = texto.startIndex
        while i < texto.endIndex {
            while i < texto.endIndex, !texto[i].isLetter, !texto[i].isNumber { i = texto.index(after: i) }
            if quedan == 0 { break }
            while i < texto.endIndex, texto[i].isLetter || texto[i].isNumber { i = texto.index(after: i) }
            quedan -= 1
        }
        return String(texto[i...]).trimmingCharacters(in: .whitespaces)
    }

    private func vigilar() {
        vigia?.cancel()
        vigia = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.encendida else { return }
                guard !self.hablando, !self.sostenida else { continue }
                if !self.activada {
                    // Si está sonando voz, puede ser que el texto aún no haya salido.
                    guard Date().timeIntervalSince(self.desde) > Self.esperaRespuesta, (self.puerta?.silencio ?? 9) > 1.5
                            || Date().timeIntervalSince(self.desde) > Self.esperaRespuesta * 2 else { continue }
                    self.apagar()
                    self.alTerminar("")
                    return
                }
                let callado = min(Date().timeIntervalSince(self.ultimoCambio), self.puerta?.silencio ?? 0)
                guard callado > 1.3 || Date().timeIntervalSince(self.desde) > 30 else { continue }
                if let analizador = self.analizador { // las últimas palabras pueden estar sin salir
                    _ = await conLimite(.seconds(1), Task { () async throws -> Bool in
                        try await analizador.finalize(through: nil)
                        return true
                    })
                    try? await Task.sleep(for: .milliseconds(100))
                    guard self.encendida, !Task.isCancelled else { return }
                }
                let orden = self.orden
                if !self.haPreguntado, Eco.esRuido(Eco.palabras(orden)) {
                    // Un ruido suelto: como si nada, y se sigue escuchando lo que quede.
                    print("(ruido, lo ignoro)")
                    Grabadora.guardar("ruido")
                    self.saltar = Eco.palabras(self.oido).count
                    self.orden = ""
                    self.activada = false
                    self.puerta?.siempreAbierta = false
                    continue
                }
                self.apagar()
                self.alTerminar(orden)
                return
            }
        }
    }

    /// Solo el nivel de cada canal durante dos segundos; no transcribe nada.
    static func ruido(sinEco: Bool) async -> String {
        let motor = AVAudioEngine()
        do {
            if sinEco { try motor.inputNode.setVoiceProcessingEnabled(true) } else { Microfono.usarIntegrado(en: motor) }
            let niveles = OSAllocatedUnfairLock(initialState: (n: 0, db: [Float]()))
            try escuchar(motor) { canales in niveles.withLock { $0.n += 1; $0.db = $0.db.isEmpty ? canales : zip($0.db, canales).map(max) } }
            try motor.start()
            try await Task.sleep(for: .seconds(2))
            motor.stop()
            let r = niveles.withLock { $0 }
            return "\(motor.inputNode.outputFormat(forBus: 0)), \(r.n) trozos, dB \(r.db.map { Int($0) })"
        } catch { return "falló: \(error)" }
    }

    nonisolated private static func escuchar(_ motor: AVAudioEngine, _ dar: @escaping @Sendable ([Float]) -> Void) throws {
        try motor.inputNode.installAudioTap(onBus: 0, bufferSize: 4096, format: motor.inputNode.outputFormat(forBus: 0)) { lectura, _ in
            let b = AVAudioPCMBuffer(copying: lectura)
            guard let c = b.floatChannelData, b.frameLength > 0 else { return }
            dar((0 ..< Int(b.format.channelCount)).map { k in
                var suma: Float = 0
                for i in 0 ..< Int(b.frameLength) { suma += c[k][i * b.stride] * c[k][i * b.stride] }
                return 20 * log10(max((suma / Float(b.frameLength)).squareRoot(), 1e-9))
            })
        }
    }

    /// Con la cancelación de eco el micro llega con varios canales: el primero es el limpio.
    nonisolated private static func conectar(_ motor: AVAudioEngine, mono: AVAudioFormat, a puerta: Puerta) throws {
        try motor.inputNode.installAudioTap(onBus: 0, bufferSize: 4096, format: motor.inputNode.outputFormat(forBus: 0)) { lectura, _ in
            let b = AVAudioPCMBuffer(copying: lectura)
            guard b.format.channelCount > 1 || b.format != mono else { return puerta.recibir(b) }
            guard let canal = b.floatChannelData?[0], let uno = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: b.frameLength) else { return }
            uno.frameLength = b.frameLength
            for i in 0 ..< Int(b.frameLength) { uno.floatChannelData![0][i] = canal[i * b.stride] }
            puerta.recibir(uno)
        }
    }
}
