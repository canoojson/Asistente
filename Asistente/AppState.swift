//
//  AppState.swift
//  Asistente
//
//
//  El flujo completo: mantener 🎤 → escuchar → soltar → transcribir →
//  pensar (Cerebro) → hablar (Voz) → reanudar la música.
//

import SwiftUI
import KeyboardShortcuts

enum Fase {
    case reposo, escuchando, pensando, hablando

    var icono: String {
        switch self {
        case .reposo: "waveform"
        case .escuchando: "waveform.circle.fill"
        case .pensando: "ellipsis.circle"
        case .hablando: "speaker.wave.2.fill"
        }
    }

    var texto: String {
        switch self {
        case .reposo: "Mantén 🎤 para hablar"
        case .escuchando: "Escuchando…"
        case .pensando: "Pensando…"
        case .hablando: "Hablando…"
        }
    }
}

@MainActor
@Observable
final class AppState {
    var fase = Fase.reposo {
        didSet {
            guard fase != oldValue else { return }
            isla.cambiar(a: fase)
            ponerAtencion()
        }
    }
    var escuchando: Bool { fase == .escuchando }
    var ultimaPregunta = ""
    var ultimaRespuesta = "" {
        didSet { isla.modelo.respuesta = ultimaRespuesta }
    }
    var ultimoMotor: Motor?
    var estadoModeloGrande = "comprobando…"
    var abrirAlIniciar = Sistema.abrirAlIniciar {
        didSet { Sistema.abrirAlIniciar = abrirAlIniciar }
    }

    /// Contestar a "oye, asistente" sin tocar la tecla.
    var manosLibres = UserDefaults.standard.bool(forKey: "manosLibres") {
        didSet {
            UserDefaults.standard.set(manosLibres, forKey: "manosLibres")
            ponerAtencion()
        }
    }
    /// Tras contestar, seguir escuchando un momento; y poder cortarle mientras habla.
    var seguirHablando = UserDefaults.standard.object(forKey: "seguirHablando") as? Bool ?? true {
        didSet { UserDefaults.standard.set(seguirHablando, forKey: "seguirHablando") }
    }
    var nombre = Nombre.actual {
        didSet { Nombre.actual = nombre }
    }
    /// Lo que se cuenta en Ajustes mientras aprende cómo suena su nombre; nil si no está en ello.
    var aprendizaje: String?
    private(set) var aprendiendoNombre = false

    /// Lo dices tres veces y guarda cómo le llega.
    func aprenderNombre() {
        guard !aprendiendoNombre, Nombre.esPropio, fase == .reposo else { return }
        aprendiendoNombre = true
        atencion?.cancel()
        activacion.apagar()
        aprendizaje = "Di «oye, \(Nombre.actual)» y espera un momento. Tres veces."
        Task {
            var veces = 0, claras = 0
            activacion.aprendiendo = { [weak self] oido in
                veces += 1
                Grabadora.guardar("nombre")
                Grabadora.vaciar()
                if Activacion.trasLaPalabra(oido) != nil { claras += 1 }
                else if let frase = Nombre.aprendible(oido) { Nombre.aprendidos.append(frase); claras += 1 }
                print("👂 Aprendiendo el nombre: «\(oido)»")
                self?.aprendizaje = "\(veces) de 3. He oído «\(oido)»."
            }
            await activacion.encender()
            let inicio = Date()
            while veces < 3, Date().timeIntervalSince(inicio) < 25, fase == .reposo { try? await Task.sleep(for: .milliseconds(200)) }
            activacion.aprendiendo = nil
            activacion.apagar()
            aprendiendoNombre = false
            aprendizaje = veces == 0 ? "No te he oído. Prueba otra vez."
                : claras >= 2 ? "Listo, ya lo reconozco."
                : "Lo oigo distinto cada vez o muy parecido a una frase corriente. Prueba otra vez o con otro nombre."
            ponerAtencion()
        }
    }

    var guardarAudio = Grabadora.activa {
        didSet { Grabadora.activa = guardarAudio }
    }
    private var via = "prueba"

    private let conversacion = Conversacion()
    private var enConversacion = false
    private var teclaEnConversacion = false
    private let activacion = Activacion()
    private var porPalabra = false
    private var atencion: Task<Void, Never>?
    /// La petición se ha escrito: la respuesta también, sin voz.
    private var escrito = false

    var vozElegida = VozNeural.elegida {
        didSet { if vozElegida != oldValue { probarVoz(anterior: oldValue) } }
    }

    private let isla = Isla()
    private let transcriptor = Transcriptor()
    private let cerebro = Cerebro()
    private let voz = Voz()
    private var cola: Task<Void, Never>?
    private var tope: Task<Void, Never>?
    private var respuesta: Task<Void, Never>?

    init() {
        // Solo la animación, sin micro, modelos ni voz, y sin cerrar la copia que esté en uso.
        if CommandLine.arguments.contains("--demo-isla") {
            demoIsla()
            return
        }

        if let i = CommandLine.arguments.firstIndex(of: "--probar-voces"), CommandLine.arguments.count > i + 2 {
            let (entrada, salida) = (CommandLine.arguments[i + 1], CommandLine.arguments[i + 2])
            Task {
                do { try await VozNeural().muestras(de: URL(fileURLWithPath: entrada), en: URL(fileURLWithPath: salida)) }
                catch { print("Fallaron las muestras: \(error)") }
                exit(0)
            }
            return
        }

        if let i = CommandLine.arguments.firstIndex(of: "--probar-lectura") {
            let args = Array(CommandLine.arguments[(i + 1)...])
            Task {
                do { try await VozNeural().lecturas(args) } catch { print("Falló: \(error)") }
                exit(0)
            }
            return
        }

        // Cuánto de lo que dice se oye a sí mismo por el micro, con y sin cancelación de eco.
        if CommandLine.arguments.contains("--probar-eco") {
            Task { [self] in
                // Que con la cancelación puesta el micro no se quede sordo: ruido de la habitación, en dB.
                if CommandLine.arguments.contains("--callado") { print("MICRO: \(await Conversacion.ruido(sinEco: true))") }
                if CommandLine.arguments.contains("--callado") { exit(0) }
                await voz.prepararNeural()
                for frase in ["Hoy en Valencia habrá cielo nublado, con máxima de 17 grados y mínima de 7 grados. No se espera lluvia.",
                              "¡Vaya! ¿Qué te preocupa ahora?", "Te recomiendo «Los otros», de Alejandro Amenábar: da miedo sin enseñar casi nada."] {
                    var cortado = false
                    conversacion.alInterrumpir = { cortado = true }
                    let tarde = CommandLine.arguments.contains("--tarde") // a mala idea, con la voz ya sonando
                    if tarde { Task { try? await Task.sleep(for: .seconds(3)); await conversacion.encender(diciendo: Lectura.preparar(frase)) } }
                    else { abrirMicro(diciendo: frase) }
                    let t = Date()
                    await voz.decir(frase)
                    print("dicho en \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
                    conversacion.heAcabado()
                    print("ECO suyas \(conversacion.cuentas.eco), ajenas \(conversacion.cuentas.ajenas), restos \(conversacion.restos), pico \(conversacion.medidor.pico), se corta solo: \(cortado)")
                    conversacion.apagar()
                    conversacion.medidor.reiniciar()
                    try? await Task.sleep(for: .milliseconds(700))
                }
                exit(0)
            }
            return
        }

        // --bateria <fichero.json> [--rapida] [--solo "texto"]: además, la personal si existe.
        if let i = CommandLine.arguments.firstIndex(of: "--bateria"), i + 1 < CommandLine.arguments.count {
            let args = CommandLine.arguments
            let propia = Diagnostico.carpeta.appending(path: "bateria.json")
            let ficheros = [URL(filePath: args[i + 1])] + (FileManager.default.fileExists(atPath: propia.path) ? [propia] : [])
            let solo = args.firstIndex(of: "--solo").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            Task { [cerebro] in
                exit(await Bateria.pasar(ficheros, rapida: args.contains("--rapida"), solo: solo, con: cerebro) == 0 ? 0 : 1)
            }
            return
        }

        // Para probar respuestas sin voz ni micro, y sin cerrar la copia que esté en uso.
        if let i = CommandLine.arguments.firstIndex(of: "--contestar") {
            let preguntas = CommandLine.arguments[(i + 1)...]
            Task { [cerebro] in
                for p in preguntas {
                    let inicio = Date()
                    let c = try? await cerebro.responder(p)
                    print("P: \(p)\nR (\(c?.motor.rawValue ?? "error"), \(Int(Date().timeIntervalSince(inicio) * 10)) décimas): \(c?.texto ?? "-")")
                }
                exit(0)
            }
            return
        }

        transcriptor.medidor = isla.modelo.medidorMicro
        transcriptor.alOir = { [isla] in isla.modelo.textoEnVivo = $0 }
        voz.medidor = isla.modelo.medidorVoz
        Seleccion.trabajar = { [cerebro] in try await cerebro.trabajar($0, con: $1) }
        voz.alAvanzar = { [isla] in isla.modelo.progreso = $0 }
        isla.modelo.alPulsar = { [weak self] in
            guard let self else { return }
            if self.escuchando { self.cancelarEscucha() } else { self.callar() }
            self.isla.cerrar()
        }

        activacion.medidor = isla.modelo.medidorMicro
        activacion.alActivar = { [weak self] in
            guard let self, self.fase == .reposo else { return }
            self.porPalabra = true
            self.escrito = false
            self.isla.modelo.textoEnVivo = ""
            self.fase = .escuchando
            Musica.pausarParaEscuchar()
            Ubicacion.actualizar()
        }
        activacion.alOir = { [isla] in isla.modelo.textoEnVivo = $0 }
        activacion.alTerminar = { [weak self] orden in
            guard let self, self.porPalabra else { return }
            self.porPalabra = false
            print("Has dicho (por la palabra): \(orden)")
            via = "por la palabra"
            Grabadora.guardar("palabra")
            self.fase = .pensando
            self.pensar(sobre: orden)
        }
        conversacion.medidor = isla.modelo.medidorMicro
        conversacion.alInterrumpir = { [weak self] in
            guard let self, self.fase == .hablando else { return }
            self.respuesta?.cancel()
            self.voz.callar()
            self.enConversacion = true
            self.isla.modelo.textoEnVivo = ""
            self.fase = .escuchando
        }
        conversacion.alOir = { [isla] in
            isla.modelo.conRespuesta = false
            isla.modelo.textoEnVivo = $0
        }
        conversacion.alTerminar = { [weak self] dicho in
            guard let self, self.enConversacion else { return }
            self.enConversacion = false
            // "Vale" es un sí si acaba de preguntar algo; si no, es que ya está.
            let esperaRespuesta = Confirmacion.esperando || Mensajes.pendiente != nil
            if dicho.isEmpty || !esperaRespuesta && Eco.despide(dicho) {
                print(dicho.isEmpty ? "Nadie ha dicho nada más; cierro el micro" : "Fin de la conversación")
                self.fase = .reposo
                Musica.reanudarSiProcede()
                return
            }
            print("Has dicho (seguido): \(dicho)")
            via = "seguido"
            Grabadora.guardar("seguido")
            self.escrito = false
            self.fase = .pensando
            self.pensar(sobre: dicho)
        }
        isla.modelo.alEnviar = { [weak self] in self?.enviarEscrito($0) }
        isla.modelo.alCancelarEscritura = { [isla] in isla.cerrar() }
        KeyboardShortcuts.onKeyDown(for: .escribir) { [weak self] in self?.escribir() }

        Grabadora.limpiar()
        Sistema.quedarmeSolo()
        Sistema.remapearTeclaMicro()

        encolar { [self] in
            do {
                try await transcriptor.preparar()
            } catch {
                print("No se pudo preparar el modelo de voz: \(error)")
            }
            ponerAtencion()
            Ubicacion.pedirPermiso() // después del aviso del micro, no los dos a la vez
        }
        Task { [cerebro] in await cerebro.prepararModeloGrande() }
        Task { [voz] in await voz.prepararNeural() }
        Task { [weak self] in
            // Refresca en el menú el estado del modelo grande hasta que esté listo.
            while let self {
                await self.cerebro.refrescarModeloGrande()
                self.estadoModeloGrande = self.cerebro.estadoModeloGrande
                if self.cerebro.modeloGrandeListo { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }

        Herramientas.avisar = { [weak self] aviso in
            Task { [weak self] in
                // Si estás hablando con él, espera a que acabe para avisar.
                while let self, self.fase != .reposo { try? await Task.sleep(for: .seconds(1)) }
                self?.escrito = false
                self?.responderEnVoz(aviso)
            }
        }

        // Para probar sin micro: Asistente.app/Contents/MacOS/Asistente --preguntar "¿Qué hora es?"
        // Se puede repetir (--preguntar "a" --preguntar "b"): cada una tras contestar la anterior.
        let args = CommandLine.arguments
        preguntasDePrueba = args.indices.dropLast().filter { args[$0] == "--preguntar" }.map { args[$0 + 1] }
        siguientePreguntaDePrueba()

        KeyboardShortcuts.onKeyDown(for: .hablar) { [weak self] in
            guard let self else { return }
            // Si seguía escuchando es que se perdió el soltar (un aviso de macOS, por ejemplo): de cero.
            if self.escuchando, !self.enConversacion { print("🎤 pulsada otra vez sin haberla soltado; empiezo de nuevo") }
            self.empezarAEscuchar()
        }
        KeyboardShortcuts.onKeyUp(for: .hablar) { [weak self] in
            guard let self, self.escuchando else { return }
            if self.teclaEnConversacion {
                self.teclaEnConversacion = false
                self.conversacion.soltar()
            } else { self.dejarDeEscuchar() }
        }
    }

    /// Escucha la palabra solo en reposo: ni mientras habla él (se oiría a sí mismo) ni con la tecla.
    private func ponerAtencion() {
        atencion?.cancel()
        if aprendiendoNombre { return }
        if manosLibres && fase == .reposo {
            atencion = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard let self, !Task.isCancelled, self.manosLibres, self.fase == .reposo else { return }
                await self.activacion.encender()
            }
        } else if !porPalabra {
            activacion.apagar()
        }
    }

    func escribir() {
        guard !escuchando else { return }
        dejarConversacion()
        respuesta?.cancel()
        voz.callar()
        fase = .reposo
        Ubicacion.actualizar()
        isla.escribir()
    }

    private func enviarEscrito(_ texto: String) {
        respuesta?.cancel()
        voz.callar()
        escrito = true
        print("Has escrito: \(texto)")
        via = "escrito"
        isla.modelo.textoEnVivo = texto
        fase = .pensando
        pensar(sobre: texto)
    }

    private var preguntasDePrueba: [String] = []

    private func siguientePreguntaDePrueba() {
        guard !preguntasDePrueba.isEmpty else { return }
        let pregunta = preguntasDePrueba.removeFirst()
        print("Tú (prueba): \(pregunta)")
        fase = .pensando
        pensar(sobre: pregunta)
    }

    /// Ejecuta las operaciones del micrófono en fila: cada una espera a que termine la anterior.
    private func encolar(_ trabajo: @escaping () async -> Void) {
        let anterior = cola
        cola = Task {
            await anterior?.value
            await trabajo()
        }
    }

    private func empezarAEscuchar() {
        if conversacion.sostener() {
            respuesta?.cancel()
            voz.callar()
            escrito = false
            enConversacion = true
            teclaEnConversacion = true
            isla.modelo.textoEnVivo = ""
            isla.modelo.conRespuesta = false
            fase = .escuchando
            print("Escuchando (con el micro que ya estaba abierto)")
            return
        }
        // Si estaba pensando o hablando, lo cortamos: manda lo nuevo.
        respuesta?.cancel()
        voz.callar()
        escrito = false
        porPalabra = false
        activacion.apagar() // un solo micro abierto
        dejarConversacion()
        isla.modelo.textoEnVivo = ""
        fase = .escuchando
        Ubicacion.actualizar() // mientras hablas, para tenerla al contestar
        Musica.pausarParaEscuchar() // puede bloquear si macOS pide permiso: después de cambiar de fase
        tope?.cancel()
        tope = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, !Task.isCancelled, self.escuchando else { return }
            print("Un minuto escuchando: lo doy por terminado")
            self.dejarDeEscuchar()
        }
        encolar { [self] in
            isla.modelo.textoEnVivo = "" // por si llegó tarde algo de la grabación anterior
            do {
                try await transcriptor.empezar()
                print("Escuchando...")
            } catch {
                print("No se pudo empezar a escuchar: \(error)")
                guard escuchando else { return }
                tope?.cancel()
                responderEnVoz("No puedo usar el micrófono. Mira si tengo permiso en Ajustes del Sistema, en Privacidad y seguridad.")
            }
        }
    }

    private func dejarConversacion() {
        enConversacion = false
        teclaEnConversacion = false
        conversacion.apagar()
    }

    private func cancelarEscucha() {
        tope?.cancel()
        dejarConversacion()
        if porPalabra { porPalabra = false; activacion.apagar() }
        fase = .reposo
        encolar { [self] in transcriptor.descartar() }
        Musica.reanudarSiProcede()
    }

    private func dejarDeEscuchar() {
        tope?.cancel()
        fase = .pensando
        encolar { [self] in
            let texto = await transcriptor.terminar().trimmingCharacters(in: .whitespacesAndNewlines)
            let pico = isla.modelo.medidorMicro.pico
            via = "con la tecla"
            Grabadora.guardar("tecla")
            print("Has dicho: \(texto) (volumen máximo \(String(format: "%.2f", pico)))")
            if texto.isEmpty, pico == 0, fase == .pensando {
                responderEnVoz("No me llega sonido del micrófono.")
                return
            }
            // Pensar va FUERA de la cola: así el micro queda libre por si vuelves a pulsar.
            pensar(sobre: texto)
        }
    }

    private func pensar(sobre texto: String) {
        guard fase == .pensando else { return } // ya has vuelto a pulsar 🎤
        guard !texto.isEmpty else {
            fase = .reposo
            Musica.reanudarSiProcede()
            return
        }
        // "Eso ha estado mal" habla de la respuesta de antes: no se pregunta a nadie ni la sustituye.
        if Fallos.esMarca(texto) {
            let hecho = Fallos.guardar(nota: Fallos.nota(texto))
            respuesta = Task { [self] in await hablar(hecho ? "Apuntado, con todo lo de esa respuesta." : "No tengo ninguna respuesta reciente que apuntar.", seguir: true) }
            return
        }
        Fallos.empieza(texto, via: via)
        ultimaPregunta = texto
        isla.modelo.textoEnVivo = texto

        // ¿Es la respuesta a "¿Envío el mensaje…?"
        if Mensajes.pendiente != nil {
            switch Mensajes.interpretar(texto) {
            case .si:
                respuesta = Task { [self] in await hablar(await Mensajes.enviarPendiente(), seguir: true) }
                return
            case .no:
                Mensajes.pendiente = nil
                responderEnVoz("Vale, no lo envío.")
                return
            case .otraCosa:
                Mensajes.pendiente = nil // has pasado a otra cosa: lo descartamos
            }
        }

        respuesta = Task { [self] in
            let contestacion: String
            var voz: String?
            do {
                let c = try await cerebro.responder(texto)
                ultimoMotor = c.motor
                voz = c.voz
                print("Contesta: \(c.motor.rawValue)")
                // Si ha preparado un mensaje, la pregunta de confirmación la hacemos nosotros,
                // con el texto exacto, en vez de fiarnos de cómo lo cuente el modelo.
                contestacion = Mensajes.pendiente?.pregunta ?? c.texto
                Fallos.contesta(contestacion, c.motor.rawValue)
            } catch is CancellationError {
                return
            } catch {
                print("Error al pensar: \(error)")
                contestacion = "Lo siento, no he podido contestar a eso."
                Fallos.contesta(contestacion, "error: \(error)")
            }
            guard !Task.isCancelled else { return }
            await hablar(contestacion, voz: voz, seguir: true)
        }
    }

    private func responderEnVoz(_ texto: String) {
        respuesta = Task { [self] in await hablar(texto) }
    }

    private func hablar(_ texto: String, voz dicho: String? = nil, seguir: Bool = false) async {
        let limpio = Self.paraLeer(texto)
        ultimaRespuesta = limpio
        isla.modelo.progreso = 0
        // Tiempo para leerla: si la has escrito, no se oye, así que más.
        isla.modelo.espera = escrito || dicho != nil ? min(max(6, Double(limpio.count) / 14), 40) : 4
        if escrito {
            isla.modelo.conRespuesta = true
            fase = .reposo
            Musica.reanudarSiProcede()
            return
        }
        print("Respuesta: \(limpio)")
        fase = .hablando
        let conMicro = seguir && seguirHablando && preguntasDePrueba.isEmpty 
            && (!CommandLine.arguments.contains("--preguntar") || CommandLine.arguments.contains("--con-micro"))
        // A la vez que prepara la primera frase, para no tardar más en contestar.
        if conMicro { abrirMicro(diciendo: dicho ?? limpio) }
        await voz.decir(dicho ?? limpio)
        guard !Task.isCancelled, fase == .hablando else { return }
        if conMicro, conversacion.encendida {
            enConversacion = true
            fase = .escuchando
            isla.modelo.textoEnVivo = ""
            isla.modelo.conRespuesta = true // se sigue viendo hasta que digas algo
            conversacion.heAcabado()
            return
        }
        fase = .reposo
        Musica.reanudarSiProcede()
        siguientePreguntaDePrueba()
    }

    /// Se abre a la vez que se prepara la primera frase, y esta no suena hasta que esté abierto:
    /// si se abre ya sonando, macOS reinicia el audio y se corta.
    private func abrirMicro(diciendo texto: String) {
        let abrir = Task { () async throws -> Bool in
            await self.conversacion.encender(diciendo: Lectura.preparar(texto))
            return true
        }
        voz.antesDeSonar = { _ = await conLimite(.seconds(2), abrir) }
    }

    private func demoIsla() {
        Task { [self] in
            let modelo = isla.modelo
            let ruido = Task {
                while !Task.isCancelled {
                    let nivel = Float.random(in: 0.1...0.95)
                    modelo.medidorMicro.valor = nivel
                    modelo.medidorVoz.valor = nivel
                    try? await Task.sleep(for: .milliseconds(90))
                }
            }
            try? await Task.sleep(for: .seconds(1))
            fase = .escuchando
            try? await Task.sleep(for: .seconds(1.5))
            var dicho = ""
            for palabra in "¿Qué tiempo va a hacer mañana por la tarde en Barcelona?".split(separator: " ") {
                dicho += (dicho.isEmpty ? "" : " ") + palabra
                modelo.textoEnVivo = dicho
                try? await Task.sleep(for: .milliseconds(180))
            }
            try? await Task.sleep(for: .seconds(0.5))
            fase = .pensando
            try? await Task.sleep(for: .seconds(2.5))
            ultimaRespuesta = "Esto es solo una demostración: mañana por la tarde habrá nubes y claros en Barcelona, "
                + "con unos catorce grados. No parece que vaya a llover, pero coge una chaqueta si sales al anochecer."
            fase = .hablando
            try? await Task.sleep(for: .seconds(5))
            ruido.cancel()
            fase = .reposo
            try? await Task.sleep(for: .seconds(6))
            NSApplication.shared.terminate(nil)
        }
    }

    /// Al elegir voz en el menú: la carga y dice algo con ella, para oírla.
    private func probarVoz(anterior: String) {
        let nueva = vozElegida
        guard nueva != VozNeural.elegida else { return }
        respuesta?.cancel()
        respuesta = Task { [self] in
            do {
                try await voz.cambiarNeural(a: nueva)
            } catch {
                print("No se pudo cambiar la voz: \(error)")
                vozElegida = anterior
                return
            }
            guard !Task.isCancelled, !escuchando, fase != .pensando else { return }
            await hablar("¡Muy buenas! A partir de ahora hablo así. ¿Qué te parece?")
        }
    }

    func callar() {
        dejarConversacion()
        respuesta?.cancel()
        voz.callar()
        if fase != .escuchando { fase = .reposo }
        Musica.reanudarSiProcede()
    }

    /// Quita restos de markdown que no deben leerse en voz alta.
    private static func paraLeer(_ texto: String) -> String {
        var t = texto
        for marca in ["**", "__", "`", "#"] { t = t.replacingOccurrences(of: marca, with: "") }
        t = t.replacingOccurrences(of: #"(?m)^\s*[-*•]\s+"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
