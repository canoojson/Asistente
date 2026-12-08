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
    var fase = Fase.reposo
    var escuchando: Bool { fase == .escuchando }
    var ultimaPregunta = ""
    var ultimaRespuesta = ""
    var ultimoMotor: Motor?
    var estadoModeloGrande = "comprobando…"
    var abrirAlIniciar = Sistema.abrirAlIniciar {
        didSet { Sistema.abrirAlIniciar = abrirAlIniciar }
    }

    private let transcriptor = Transcriptor()
    private let cerebro = Cerebro()
    private let voz = Voz()
    private var cola: Task<Void, Never>?
    private var respuesta: Task<Void, Never>?

    init() {
        Sistema.quedarmeSolo()
        Sistema.remapearTeclaMicro()

        encolar { [self] in
            do {
                try await transcriptor.preparar()
            } catch {
                print("No se pudo preparar el modelo de voz: \(error)")
            }
        }
        Task { [cerebro] in await cerebro.prepararModeloGrande() }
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
                self?.responderEnVoz(aviso)
            }
        }

        // Para probar sin micro: Asistente.app/Contents/MacOS/Asistente --preguntar "¿Qué hora es?"
        if let i = CommandLine.arguments.firstIndex(of: "--preguntar"), i + 1 < CommandLine.arguments.count {
            fase = .pensando
            pensar(sobre: CommandLine.arguments[i + 1])
        }

        KeyboardShortcuts.onKeyDown(for: .hablar) { [weak self] in
            guard let self, !self.escuchando else { return }
            self.empezarAEscuchar()
        }
        KeyboardShortcuts.onKeyUp(for: .hablar) { [weak self] in
            guard let self, self.escuchando else { return }
            self.dejarDeEscuchar()
        }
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
        Musica.pausarParaEscuchar()
        fase = .escuchando
        encolar { [self] in
            do {
                try await transcriptor.empezar()
                print("Escuchando...")
            } catch {
                print("No se pudo empezar a escuchar: \(error)")
            }
        }
    }

    private func dejarDeEscuchar() {
        fase = .pensando
        encolar { [self] in
            let texto: String
            do {
                texto = try await transcriptor.terminar().trimmingCharacters(in: .whitespacesAndNewlines)
                print("Has dicho: \(texto)")
            } catch {
                print("Error al transcribir: \(error)")
                texto = ""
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
            do {
                let (t, motor) = try await cerebro.responder(texto)
                ultimoMotor = motor
                print("Contesta: \(motor.rawValue)")
                // Si ha preparado un mensaje, la pregunta de confirmación la hacemos nosotros,
                // con el texto exacto, en vez de fiarnos de cómo lo cuente el modelo.
                contestacion = Mensajes.pendiente?.pregunta ?? t
            } catch is CancellationError {
                return
            } catch {
                print("Error al pensar: \(error)")
                contestacion = "Lo siento, no he podido contestar a eso."
            }
            guard !Task.isCancelled else { return }
            await hablar(contestacion)
        }
    }

    private func responderEnVoz(_ texto: String) {
        respuesta = Task { [self] in await hablar(texto) }
    }

    private func hablar(_ texto: String) async {
        let limpio = Self.paraLeer(texto)
        ultimaRespuesta = limpio
        print("Respuesta: \(limpio)")
        fase = .hablando
        await voz.decir(limpio)
        guard !Task.isCancelled, fase == .hablando else { return }
        fase = .reposo
        Musica.reanudarSiProcede()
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
