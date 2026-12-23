//
//  VozNeural.swift
//  Asistente
//
//  Voz neuronal local en castellano: Pocket TTS de Kyutai, modelo "spanish_24l"
//  (licencia CC BY 4.0), con una de sus voces prediseñadas (se elige en el menú). Corre en la GPU con MLX
//  a través de mlx-audio-swift y genera unas 3 veces más rápido que tiempo real.
//
//  mlx-audio-swift aún no soporta los modelos multilingües de Kyutai, así que:
//   - La primera vez se descargan los ficheros y se adaptan los pesos (ver `adaptarPesos`):
//     se quita lo que solo sirve para clonar voces, que es lo que no encaja.
//   - Las voces de estos modelos vienen como caché de atención ya calculada,
//     y la cargamos a mano en el estado del modelo (ver `estadoDeVoz`).
//

import Foundation
@preconcurrency import MLX
import MLXAudioCore
import MLXAudioTTS

actor VozNeural {
    /// Más alta, más entonación (y más riesgo de rarezas). El modelo trae 0,7, que suena apagado.
    private static let expresividad: Float = 0.85

    /// Las de hombre con más entonación, medida en semitonos sobre la misma frase
    /// (paul, la primera que usamos, 2,8: sonaba triste; las demás, entre 6,6 y 10).
    nonisolated static let voces: [(id: String, nombre: String)] = [
        ("peter_yearsley", "Peter (elegante y ágil)"),
        ("javert", "Javert (grave y pausada)"),
        ("juergen", "Jürgen (cálida)"),
        ("giovanni", "Giovanni (muy expresiva)"),
        ("bill_boerst", "Bill (serena)"),
        ("stuart_bell", "Stuart (aguda y viva)"),
        ("rafael", "Rafael (joven)"),
        ("paul", "Paul (la de antes)"),
    ]

    private static let claveVoz = "vozNeural"
    /// La elegida en el menú.
    static var elegida: String {
        get { UserDefaults.standard.string(forKey: claveVoz) ?? voces[0].id }
        set { UserDefaults.standard.set(newValue, forKey: claveVoz) }
    }

    /// Commit fijo del repo, para que siempre se descarguen los mismos ficheros.
    private static let revision = "0fc18535ef60b43603130f82832a2b6dbbe6b04b"
    private static let base = "https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/resolve/\(revision)/languages/spanish_24l/"

    static let carpeta = URL.applicationSupportDirectory.appending(path: "Asistente/voz-es", directoryHint: .isDirectory)
    private static func fichero(_ voz: String) -> URL { carpeta.appending(path: "embeddings/\(voz).safetensors") }

    private var modelo: PocketTTSModel?
    private var cacheVoz: [String: MLXArray] = [:]

    var lista: Bool { modelo != nil }
    var sampleRate: Int { modelo?.sampleRate ?? 24_000 }

    // MARK: Preparar

    func preparar() async {
        guard modelo == nil else { return }
        do {
            try await Self.descargarSiFalta()
            let m = try await PocketTTSModel.fromModelDirectory(Self.carpeta)
            m.temp = Self.expresividad
            let voz = Self.elegida
            try await Self.descargarVoz(voz)
            cacheVoz = try MLX.loadArrays(url: Self.fichero(voz))
            modelo = m
            _ = try generar("Hola.") // calienta la GPU para que la primera frase de verdad no tarde
            print("Voz neuronal lista (\(voz))")
        } catch {
            print("Voz neuronal no disponible, se usará la de Apple: \(error)")
        }
    }

    /// Cambia de voz (son unos 25 MB la primera vez). Si falla, se queda la que había.
    func cambiar(a voz: String) async throws {
        try await Self.descargarVoz(voz)
        cacheVoz = try MLX.loadArrays(url: Self.fichero(voz))
        Self.elegida = voz
        print("Voz cambiada a \(voz)")
    }

    private static func descargarVoz(_ voz: String) async throws {
        guard !FileManager.default.fileExists(atPath: fichero(voz).path) else { return }
        try await descargar("embeddings/\(voz).safetensors", a: fichero(voz))
    }

    /// Para comparar voces: la misma frase con cada .safetensors de una carpeta, en .wav.
    /// Asistente --probar-voces <carpeta de voces> <carpeta de salida>
    func muestras(de entrada: URL, en salida: URL) async throws {
        try await Self.descargarSiFalta()
        let m = try await PocketTTSModel.fromModelDirectory(Self.carpeta)
        modelo = m
        let frase = "¡Buenos días! Hoy en Barcelona tendremos nubes y claros. ¿Quieres que te ponga algo de música mientras desayunas?"
        let voces = try FileManager.default.contentsOfDirectory(at: entrada, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "safetensors" }.sorted { $0.path < $1.path }
        for voz in voces {
            let nombre = voz.deletingPathExtension().lastPathComponent
            cacheVoz = try MLX.loadArrays(url: voz)
            for temperatura in nombre == "paul" ? [0.7, Self.expresividad] : [Self.expresividad] {
                m.temp = temperatura
                var audio: [Float] = []
                for trozo in Self.frases(frase) { audio += try generar(trozo) }
                let destino = salida.appending(path: temperatura == 0.7 ? "\(nombre)-antes.wav" : "\(nombre).wav")
                try AudioUtils.writeWavFile(samples: audio, sampleRate: Double(sampleRate), fileURL: destino)
                print("🎙️ \(destino.lastPathComponent)")
            }
        }
    }

    private static func descargarSiFalta() async throws {
        let fm = FileManager.default
        let pesos = carpeta.appending(path: "model.safetensors")
        let listo = carpeta.appending(path: ".adaptado")
        try fm.createDirectory(at: carpeta.appending(path: "embeddings"), withIntermediateDirectories: true)

        let tokenizador = carpeta.appending(path: "tokenizer.model")
        if !fm.fileExists(atPath: tokenizador.path) { try await descargar("tokenizer.model", a: tokenizador) }
        if !fm.fileExists(atPath: listo.path) {
            print("Descargando la voz neuronal (~650 MB)…")
            try await descargar("model.safetensors", a: pesos)
            try adaptarPesos(pesos)
            try Data(config.utf8).write(to: carpeta.appending(path: "config.json"))
            fm.createFile(atPath: listo.path, contents: nil)
        }
    }

    private static func descargar(_ remoto: String, a destino: URL) async throws {
        let (temporal, respuesta) = try await URLSession.shared.download(from: URL(string: base + remoto)!)
        let codigo = (respuesta as? HTTPURLResponse)?.statusCode ?? 0
        guard codigo == 200 else { throw Fallo("descarga de \(remoto): HTTP \(codigo)") }
        try? FileManager.default.removeItem(at: destino)
        try FileManager.default.moveItem(at: temporal, to: destino)
    }

    struct Fallo: Error, CustomStringConvertible { let description: String; init(_ d: String) { description = d } }

    // MARK: Adaptar los pesos al código de mlx-audio-swift

    /// Reescribe el .safetensors:
    ///  - fuera el codificador de Mimi (`mimi.encoder*`, `mimi.downsample*`) y `bos_before_voice`:
    ///    solo se usan para clonar una voz a partir de audio, y su forma no encaja con el código Swift;
    ///  - `speaker_proj_weight` (también solo para clonar) se sustituye por ceros con la forma que espera.
    private static func adaptarPesos(_ url: URL) throws {
        let datos = try Data(contentsOf: url, options: .mappedIfSafe)
        let tamCabecera = Int(datos.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) })
        guard let cabecera = try JSONSerialization.jsonObject(with: datos.subdata(in: 8 ..< 8 + tamCabecera)) as? [String: Any]
        else { throw Fallo("cabecera de safetensors ilegible") }
        let inicio = 8 + tamCabecera

        var nueva: [String: Any] = [:]
        var trozos: [Data] = []
        var pos = 0
        for clave in cabecera.keys.sorted() {
            guard var info = cabecera[clave] as? [String: Any] else { nueva[clave] = cabecera[clave]; continue }
            if clave.hasPrefix("mimi.encoder") || clave.hasPrefix("mimi.downsample") || clave.hasSuffix("bos_before_voice") {
                continue
            }
            var trozo: Data
            if clave.hasSuffix("speaker_proj_weight") {
                let bytes = (info["dtype"] as? String) == "F32" ? 4 : 2
                info["shape"] = [1024, 512]
                trozo = Data(count: 1024 * 512 * bytes)
            } else {
                guard let rango = info["data_offsets"] as? [Int] else { throw Fallo("sin offsets: \(clave)") }
                trozo = datos.subdata(in: inicio + rango[0] ..< inicio + rango[1])
            }
            info["data_offsets"] = [pos, pos + trozo.count]
            nueva[clave] = info
            trozos.append(trozo)
            pos += trozo.count
        }

        var json = try JSONSerialization.data(withJSONObject: nueva)
        json.append(contentsOf: [UInt8](repeating: 0x20, count: (8 - json.count % 8) % 8))
        var tam = UInt64(json.count).littleEndian
        let temporal = url.appendingPathExtension("tmp")
        FileManager.default.createFile(atPath: temporal.path, contents: nil)
        let salida = try FileHandle(forWritingTo: temporal)
        try salida.write(contentsOf: Data(bytes: &tam, count: 8))
        try salida.write(contentsOf: json)
        for trozo in trozos { try salida.write(contentsOf: trozo) }
        try salida.close()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporal)
    }

    /// Configuración del modelo spanish_24l en el formato que lee mlx-audio-swift.
    private static let config = """
    {"model_type": "pocket_tts",
     "flow_lm": {"dtype": "float32", "flow": {"dim": 512, "depth": 6},
       "transformer": {"hidden_scale": 4, "max_period": 10000, "d_model": 1024, "num_heads": 16, "num_layers": 24},
       "lookup_table": {"dim": 1024, "n_bins": 4000, "tokenizer": "sentencepiece", "tokenizer_path": "tokenizer.model"},
       "weights_path": null},
     "mimi": {"dtype": "float32", "sample_rate": 24000, "channels": 1, "frame_rate": 12.5,
       "seanet": {"dimension": 512, "channels": 1, "n_filters": 64, "n_residual_layers": 1, "ratios": [6, 5, 4],
         "kernel_size": 7, "residual_kernel_size": 3, "last_kernel_size": 3, "dilation_base": 2,
         "pad_mode": "constant", "compress": 2},
       "transformer": {"d_model": 512, "input_dimension": 512, "output_dimensions": [512], "num_heads": 8,
         "num_layers": 2, "layer_scale": 0.01, "context": 250, "dim_feedforward": 2048, "max_period": 10000.0},
       "quantizer": {"dimension": 32, "output_dimension": 512},
       "weights_path": null},
     "weights_path": null, "model_path": null}
    """

    // MARK: Generar

    /// Audio (mono, Float32, `sampleRate`) de una frase. Lanza CancellationError si cancelan la tarea.
    func generar(_ frase: String) throws -> [Float] {
        guard let modelo else { throw Fallo("modelo sin cargar") }
        let audio = try modelo.generateAudio(state: try estadoDeVoz(modelo), text: frase,
                                             framesAfterEos: nil, maxFrames: nil)
        return audio.asArray(Float.self)
    }

    /// La voz es la caché de atención de cada capa tras "escuchar" a quien la grabó: [k/v, lote, tiempo, cabezas, dim].
    /// Se reconstruye en cada frase porque generar la va ampliando.
    private func estadoDeVoz(_ modelo: PocketTTSModel) throws -> PocketTTSState {
        let estado = modelo.initState()
        for (i, cache) in estado.flowCache.enumerated() {
            guard let kv = cacheVoz["transformer.layers.\(i).self_attn/cache"],
                  let offset = cacheVoz["transformer.layers.\(i).self_attn/offset"]
            else { throw Fallo("voz incompleta en la capa \(i)") }
            let n = Int(offset.asArray(Int64.self)[0])
            let claves = kv[0][0..., ..<n].transposed(0, 2, 1, 3).asType(.float32) // → [lote, cabezas, tiempo, dim]
            let valores = kv[1][0..., ..<n].transposed(0, 2, 1, 3).asType(.float32)
            cache.state = [claves, valores]
            cache.offset = n
        }
        return estado
    }

    // MARK: Texto

    /// El modelo lee mal las cifras: se pasan a palabras ("17:30" → "diecisiete y treinta").
    nonisolated static func paraVoz(_ texto: String) -> String {
        let letras = NumberFormatter()
        letras.locale = Locale(identifier: "es_ES")
        letras.numberStyle = .spellOut
        func enLetras(_ s: Substring) -> String {
            guard let n = Int(s) else { return String(s) }
            return letras.string(from: NSNumber(value: n)) ?? String(s)
        }
        var t = texto
        func reemplazar(_ patron: String, _ cambio: ([Substring]) -> String) {
            let regex = try! Regex(patron)
            t = t.replacing(regex) { m in
                cambio(m.output.compactMap { $0.substring })
            }
        }
        // Horas: 17:30 → diecisiete y treinta; 9:00 → nueve en punto.
        reemplazar(#"\b(\d{1,2}):(\d{2})\b"#) { g in
            g[2] == "00" ? "\(enLetras(g[1])) en punto" : "\(enLetras(g[1])) y \(enLetras(g[2]))"
        }
        reemplazar(#"\b(\d{1,3})(?:\.(\d{3}))+\b"#) { g in g[0].replacingOccurrences(of: ".", with: "") } // 1.500 → 1500
        reemplazar(#"\b(\d+)[.,](\d+)\b"#) { g in "\(enLetras(g[1])) coma \(enLetras(g[2]))" }
        reemplazar(#"(\d+)\s*%"#) { g in "\(enLetras(g[1])) por ciento" }
        reemplazar(#"(\d+)\s*(?:°C|ºC|°|º C)"#) { g in "\(enLetras(g[1])) grados" }
        reemplazar(#"(\d+)\s*€"#) { g in "\(enLetras(g[1])) euros" }
        reemplazar(#"\d+"#) { g in enLetras(g[0]) }
        return t
    }

    /// Trocea en frases para empezar a hablar en cuanto está la primera.
    /// Las frases largas se cortan también por las comas: el primer trozo, corto, sale en ~1 s.
    nonisolated static func frases(_ texto: String) -> [String] {
        var frases: [String] = []
        var actual = ""
        for caracter in texto {
            actual.append(caracter)
            let largo = actual.trimmingCharacters(in: .whitespaces).count
            if (".!?;:\n".contains(caracter) && largo > 25) || (caracter == "," && largo > 40) {
                frases.append(actual)
                actual = ""
            }
        }
        frases.append(actual)
        return frases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
