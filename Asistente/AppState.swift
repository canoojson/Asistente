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
            self.fase = .pensando
            self.pensar(sobre: orden)
        }
        isla.modelo.alEnviar = { [weak self] in self?.enviarEscrito($0) }
        isla.modelo.alCancelarEscritura = { [isla] in isla.cerrar() }
        KeyboardShortcuts.onKeyDown(for: .escribir) { [weak self] in self?.escribir() }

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
            if self.escuchando { print("🎤 pulsada otra vez sin haberla soltado; empiezo de nuevo") }
            self.empezarAEscuchar()
        }
        KeyboardShortcuts.onKeyUp(for: .hablar) { [weak self] in
            guard let self, self.escuchando else { return }
            self.dejarDeEscuchar()
        }
    }

    /// Escucha la palabra solo en reposo: ni mientras habla él (se oiría a sí mismo) ni con la tecla.
    private func ponerAtencion() {
        atencion?.cancel()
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
        // Si estaba pensando o hablando, lo cortamos: manda lo nuevo.
        respuesta?.cancel()
        voz.callar()
        escrito = false
        porPalabra = false
        activacion.apagar() // un solo micro abierto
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

    private func cancelarEscucha() {
        tope?.cancel()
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
        ultimaPregunta = texto
        isla.modelo.textoEnVivo = texto

        // ¿Es la respuesta a "¿Envío el mensaje…?"
        if Mensajes.pendiente != nil {
            switch Mensajes.interpretar(texto) {
            case .si:
                respuesta = Task { [self] in await hablar(await Mensajes.enviarPendiente()) }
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
            } catch is CancellationError {
                return
            } catch {
                print("Error al pensar: \(error)")
                contestacion = "Lo siento, no he podido contestar a eso."
            }
            guard !Task.isCancelled else { return }
            await hablar(contestacion, voz: voz)
        }
    }

    private func responderEnVoz(_ texto: String) {
        respuesta = Task { [self] in await hablar(texto) }
    }

    private func hablar(_ texto: String, voz dicho: String? = nil) async {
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
        await voz.decir(dicho ?? limpio)
        guard !Task.isCancelled, fase == .hablando else { return }
        fase = .reposo
        Musica.reanudarSiProcede()
        siguientePreguntaDePrueba()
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
