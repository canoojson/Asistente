//
//  Cerebro.swift
//  Asistente
//
//  Decide qué modelo contesta:
//   - Foundation Models de Apple (rápido, ya instalado) para lo normal y las acciones.
//   - Qwen3 8B en MLX para preguntas complejas, o si el de Apple no puede.
//  Los dos se usan con la misma LanguageModelSession y las mismas herramientas,
//  gracias al adaptador MLXFoundationModels.
//

import Foundation
import FoundationModels
import HuggingFace
import MLXFoundationModels
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

enum Motor: String {
    case apple = "Apple Intelligence"
    case mlx = "Qwen3 8B (MLX)"
}

final class Cerebro {
    /// Unos 4,6 GB que se descargan la primera vez en ~/.cache/huggingface.
    /// Sin `.reasoning`: el adaptador apaga el "pensar en voz alta" de Qwen3 y contesta antes.
    private let modeloGrande = #huggingFaceLanguageModel(
        configuration: LLMRegistry.qwen3_8b_4bit,
        capabilities: [.guidedGeneration, .toolCalling]
    )

    private var sesionApple: LanguageModelSession?
    private var sesionGrande: LanguageModelSession?
    private var ultimaVez = Date.distantPast
    private var liberarMemoria: Task<Void, Never>?

    /// Tras este rato sin hablar se empieza una conversación nueva.
    private let olvidoTras: TimeInterval = 5 * 60
    /// Tras este rato sin usar el modelo grande se saca de memoria (~5 GB).
    private let liberarTras: Duration = .seconds(15 * 60)

    /// Última comprobación del modelo grande (consultarlo es asíncrono; ver `refrescarModeloGrande`).
    private(set) var modeloGrandeListo = false
    private(set) var estadoModeloGrande = "comprobando…"

    func refrescarModeloGrande() async {
        var disponibilidad = await modeloGrande.availability
        if disponibilidad == .available && !Self.pesosCompletos() {
            disponibilidad = MLXDownloadProgress.shared.activeDownloads.isEmpty
                ? .unavailable(.modelNotDownloaded) : .downloading
        }
        modeloGrandeListo = disponibilidad == .available
        estadoModeloGrande = switch disponibilidad {
        case .available: "listo"
        case .downloading:
            "descargando… \(Int(MLXDownloadProgress.shared.fractionCompleted * 100)) %"
        case .unavailable(.modelNotDownloaded): "sin descargar"
        case .unavailable(.downloadFailed): "falló la descarga"
        case .unavailable(.deviceNotCapable): "no compatible"
        case .unavailable: "no disponible"
        }
    }

    /// El adaptador da el modelo por disponible en cuanto ve config.json, aunque los pesos
    /// se quedaran a medias (p. ej. si cerraste la app descargando). Comprobamos los pesos de verdad.
    private static func pesosCompletos() -> Bool {
        let cache = HubCache.default
        guard let repo = Repo.ID(rawValue: LLMRegistry.qwen3_8b_4bit.name),
              let commit = cache.resolveRevision(repo: repo, kind: .model, ref: "main"),
              let carpeta = try? cache.snapshotPath(repo: repo, kind: .model, commitHash: commit),
              let datos = try? Data(contentsOf: carpeta.appending(path: "model.safetensors.index.json")),
              let indice = try? JSONSerialization.jsonObject(with: datos) as? [String: Any],
              let mapa = indice["weight_map"] as? [String: String]
        else { return false }
        return Set(mapa.values).allSatisfy { FileManager.default.fileExists(atPath: carpeta.appending(path: $0).path) }
    }

    var appleDisponible: Bool { SystemLanguageModel.default.availability == .available }

    /// Descarga el modelo grande si falta (en segundo plano, al arrancar la app).
    func prepararModeloGrande() async {
        await refrescarModeloGrande()
        guard !modeloGrandeListo else { return }
        defer { Task { await refrescarModeloGrande() } }
        do {
            print("Descargando/cargando Qwen3 8B…")
            try await modeloGrande.preload()
            await modeloGrande.evict() // descargado; no lo dejamos ocupando memoria hasta que haga falta
            print("Qwen3 8B listo")
        } catch {
            print("No se pudo preparar el modelo grande: \(error)")
        }
    }

    func responder(_ pregunta: String) async throws -> (texto: String, motor: Motor) {
        if Date().timeIntervalSince(ultimaVez) > olvidoTras {
            sesionApple = nil
            sesionGrande = nil
        }
        ultimaVez = Date()
        Turno.empezar()
        if !modeloGrandeListo { await refrescarModeloGrande() }

        // Preguntas fijas que el modelo pequeño falla (dice "lo compruebo" sin llamar a nada):
        // se contestan directamente, sin modelo.
        if Self.preguntaQueSuena(pregunta) {
            return (await Musica.controlar(.queSuena, consulta: nil, en: nil, tipo: .cancion), .apple)
        }

        let usarGrande = modeloGrandeListo && (!appleDisponible || Self.esCompleja(pregunta))
        if !usarGrande {
            do {
                return (try await preguntarApple(pregunta), .apple)
            } catch where Turno.cortado {
                print("Cortado un bucle de herramientas")
                sesionApple = nil // el historial con el bucle solo empeoraría lo siguiente
                return (Turno.algoHecho ? "Hecho." : "Lo siento, me he liado. ¿Me lo repites?", .apple)
            } catch {
                print("Apple no pudo (\(error)); paso al modelo grande")
                sesionApple = nil
                guard modeloGrandeListo else { throw error }
            }
        }
        do {
            return (try await preguntarGrande(pregunta), .mlx)
        } catch where Turno.cortado {
            print("Cortado un bucle de herramientas (MLX)")
            return (Turno.algoHecho ? "Hecho." : "Lo siento, me he liado. ¿Me lo repites?", .mlx)
        }
    }

    private func preguntarApple(_ pregunta: String) async throws -> String {
        let sesion = sesionApple ?? nuevaSesion(modelo: SystemLanguageModel.default, extenso: false)
        sesionApple = sesion
        return try await sesion.respond(to: pregunta, options: GenerationOptions(maximumResponseTokens: 200)).content
    }

    private func preguntarGrande(_ pregunta: String) async throws -> String {
        liberarMemoria?.cancel()
        defer { programarLiberacion() }
        let sesion = sesionGrande ?? nuevaSesion(modelo: modeloGrande, extenso: true)
        sesionGrande = sesion
        do {
            return try await sesion.respond(to: pregunta, options: GenerationOptions(maximumResponseTokens: 700)).content
        } catch {
            sesionGrande = nil
            throw error
        }
    }

    private func programarLiberacion() {
        liberarMemoria = Task { [modeloGrande, liberarTras] in
            try? await Task.sleep(for: liberarTras)
            guard !Task.isCancelled else { return }
            await modeloGrande.evict()
            print("Qwen3 8B fuera de memoria por inactividad")
        }
    }

    private func nuevaSesion(modelo: some FoundationModels.LanguageModel, extenso: Bool) -> LanguageModelSession {
        let sesion = LanguageModelSession(model: modelo, tools: Herramientas.todas,
                                          instructions: Self.instrucciones(extenso: extenso))
        sesion.prewarm()
        return sesion
    }

    /// Ojo al redactarlas: con "usa la herramienta adecuada y confirma lo que has hecho" el modelo
    /// de Apple contestaba "hecho" sin llamar a nada (0 de 3 en pruebas); con "llama SIEMPRE primero" acierta.
    private static func instrucciones(extenso: Bool) -> String {
        let ahora = Date().formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()
            .locale(Locale(identifier: "es_ES")))
        let iso = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        return """
        Eres el asistente de voz de este Mac. Hablas en castellano de España, de tú, con naturalidad.
        Si te piden una acción en el Mac (abrir apps, música, volumen, recordatorios, calendario, atajos, temporizadores, mensajes de WhatsApp o iMessage), llama SIEMPRE primero a la herramienta correspondiente, y no digas que lo has hecho sin haberla llamado.
        Si te hacen una pregunta de cultura general o te piden información, contesta tú directamente con lo que sabes, sin herramientas. Pero lo que dependa de este Mac (qué está sonando, qué hay en la agenda) consúltalo siempre con la herramienta.
        No termines preguntando si necesito algo más.
        Tu respuesta se leerá en voz alta: \(extenso
            ? "si la pregunta lo pide, explica con detalle pero en prosa hablada y sin rodeos"
            : "responde en una o dos frases"), sin markdown, listas, emojis ni enlaces.
        Ahora es \(ahora) (hoy es \(iso)). Calcula tú las fechas relativas como "mañana" o "el viernes".
        """
    }

    static func preguntaQueSuena(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta)
        return ["que esta sonando", "que suena", "que cancion es", "que cancion esta", "que musica es", "quien canta"]
            .contains { t.contains($0) }
    }

    /// Preguntas que merecen el modelo grande: largas o que piden razonar o redactar.
    static func esCompleja(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta)
        let pistas = ["piensa", "a fondo", "explica", "por que", "redacta", "escribe un", "escribeme",
                      "resume", "resumen", "traduce", "compara", "diferencia", "calcula", "codigo",
                      "programa", "receta", "ventajas", "en detalle", "detalladamente", "modo experto"]
        return t.split(separator: " ").count > 25 || pistas.contains { t.contains($0) }
    }
}
