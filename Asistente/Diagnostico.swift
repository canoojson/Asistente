//
//  Diagnostico.swift
//  Asistente
//
//  Para arreglar un fallo hay que poder repetirlo. Tres piezas, y nada sale del Mac:
//   - Grabadora: el audio de cada petición, solo si se activa en Ajustes. Se borra a los siete días.
//   - Fallos: "Esto ha ido mal" guarda la última respuesta con sus fuentes, su registro y su audio.
//   - Bateria: --bateria Pruebas/bateria.json repasa todo lo que alguna vez ha fallado.
//

import AppKit
import AVFoundation
import Speech
import Synchronization

nonisolated enum Diagnostico {
    static let carpeta = URL.applicationSupportDirectory.appending(path: "Asistente/Diagnostico")

    static func crear(_ sub: String) -> URL {
        let url = carpeta.appending(path: sub)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }

    static func sello(_ fecha: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: fecha)
    }
}

// MARK: - Audio

nonisolated enum Grabadora {
    private struct Estado {
        var activa = UserDefaults.standard.bool(forKey: "guardarAudio")
        var muestras: [Float] = []
        var hercios = 16_000.0
    }
    private static let estado = Mutex(Estado())
    private static let maximo = 20.0, dias = 7.0

    static var activa: Bool {
        get { estado.withLock { $0.activa } }
        set {
            UserDefaults.standard.set(newValue, forKey: "guardarAudio")
            estado.withLock { $0.activa = newValue; $0.muestras = [] }
        }
    }

    /// Desde el hilo de audio, con lo mismo que recibe el transcriptor.
    static func recibir(_ b: AVAudioPCMBuffer) {
        estado.withLock { e in
            guard e.activa else { return }
            let n = Int(b.frameLength)
            e.hercios = b.format.sampleRate
            if let c = b.int16ChannelData { for i in 0 ..< n { e.muestras.append(Float(c[0][i * b.stride]) / 32768) } }
            else if let c = b.floatChannelData { for i in 0 ..< n { e.muestras.append(c[0][i * b.stride]) } }
            let tope = Int(maximo * e.hercios)
            if e.muestras.count > tope + Int(e.hercios * 5) { e.muestras.removeFirst(e.muestras.count - tope) }
        }
    }

    /// Micro nuevo: lo de antes no viene al caso. Con `dejando`, conserva solo los últimos segundos.
    static func vaciar(dejando segundos: Double = 0) {
        estado.withLock { $0.muestras = Array($0.muestras.suffix(Int(segundos * $0.hercios))) }
    }

    static func guardar(_ motivo: String) {
        let (muestras, hercios) = estado.withLock { e in (e.activa ? Array(e.muestras.suffix(Int(maximo * e.hercios))) : [], e.hercios) }
        guard muestras.count > Int(hercios / 5) else { return }
        let url = Diagnostico.crear("audio").appending(path: "\(Diagnostico.sello())-\(motivo).wav")
        Task.detached(priority: .utility) {
            do {
                try escribir(muestras, hercios: hercios, en: url)
                limpiar()
            } catch { print("No pude guardar el audio: \(error)") }
        }
    }

    private static func escribir(_ muestras: [Float], hercios: Double, en url: URL) throws {
        let ajustes: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: hercios, AVNumberOfChannelsKey: 1,
                                      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let f = try AVAudioFile(forWriting: url, settings: ajustes)
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(muestras.count)) else { return }
        b.frameLength = b.frameCapacity
        for i in muestras.indices { b.floatChannelData![0][i] = muestras[i] }
        try f.write(from: b)
        f.close()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func audios(desde: Date = .distantPast) -> [URL] {
        let todos = (try? FileManager.default.contentsOfDirectory(at: Diagnostico.crear("audio"), includingPropertiesForKeys: [.creationDateKey])) ?? []
        return todos.filter { $0.pathExtension == "wav" && ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) >= desde }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func limpiar() {
        let vigentes = Set(audios(desde: Date().addingTimeInterval(-dias * 86_400)).suffix(300))
        for a in audios() where !vigentes.contains(a) { try? FileManager.default.removeItem(at: a) }
    }

    static func borrarTodo() {
        vaciar()
        for a in audios() { try? FileManager.default.removeItem(at: a) }
    }

    /// Lo que entiende el mismo reconocedor que usa la conversación.
    static func transcribir(_ url: URL) async throws -> String {
        let modulo = SpeechTranscriber(locale: Locale(identifier: "es-ES"), transcriptionOptions: [],
                                       reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        let analizador = SpeechAnalyzer(modules: [modulo])
        let lectura = Task { () async throws -> String in
            var texto = ""
            for try await r in modulo.results where r.isFinal { texto += (texto.isEmpty ? "" : " ") + String(r.text.characters) }
            return texto
        }
        if let fin = try await analizador.analyzeSequence(from: AVAudioFile(forReading: url)) { try await analizador.finalizeAndFinish(through: fin) }
        else { await analizador.cancelAndFinishNow() }
        return try await lectura.value
    }
}

// MARK: - Fallos

enum Fallos {
    struct Caso: Codable {
        var fecha = Date()
        var via: String
        var pregunta: String
        /// Lo hablado justo antes: muchas preguntas no se entienden sin ello.
        var antes: [String] = []
        var respuesta = ""
        var motor = ""
        var segundos = 0.0
        var nota = ""
        var fuentes = ""
        var registro: [String] = []
        var audios: [String] = []
        var version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// La última petición, por si se dice que ha ido mal.
    private(set) static var ultimo: Caso?
    static var fuentes = ""

    static func empieza(_ pregunta: String, via: String) {
        var antes: [String] = []
        if let u = ultimo, Date().timeIntervalSince(u.fecha) < 300 { antes = Array(u.antes.suffix(4)) + ["Usuario: \(u.pregunta)", "Asistente: \(u.respuesta)"] }
        fuentes = ""
        ultimo = Caso(via: via, pregunta: pregunta, antes: antes)
    }

    static func contesta(_ respuesta: String, _ motor: String) {
        guard var u = ultimo else { return }
        (u.respuesta, u.motor, u.fuentes, u.segundos) = (respuesta, motor, fuentes, Date().timeIntervalSince(u.fecha))
        ultimo = u
    }

    /// "Eso ha estado mal", "marca eso como fallo": no es una pregunta para el modelo.
    nonisolated static func esMarca(_ dicho: String) -> Bool {
        Ordenes.es(Apps.normalizar(dicho), #"^[¿¡ ]*(no,? )?(eso|esto) (ha (estado|ido|salido|quedado)|estuvo|salio) (fatal|muy mal|mal|regular)\b|^[¿¡ ]*(marca|marcalo|apunta|apuntalo|anota|guarda) (eso |esto |la ultima( respuesta)? |ese |este )?(como )?(el |un )?(fallo|error)\b"#)
    }

    /// Lo que se añade detrás: "eso ha estado mal, era el 47" → "era el 47".
    nonisolated static func nota(_ dicho: String) -> String {
        Ordenes.captura(#"^[^,.:;]*?(?:mal|fatal|regular|fallo|error)\s*[,.:;]\s*(.+)$"#, en: dicho) ?? ""
    }

    @discardableResult
    static func guardar(nota: String) -> Bool {
        guard var c = ultimo else { return false }
        c.nota = nota
        c.registro = Registro.lineas(desde: c.fecha.addingTimeInterval(-2))
        let carpeta = Diagnostico.crear("fallos"), id = Diagnostico.sello(c.fecha)
        // Copia aparte: los audios sueltos se borran a los siete días.
        // El de "eso ha estado mal", que se está escribiendo ahora mismo, no hace falta.
        let ahora = Diagnostico.sello(Date().addingTimeInterval(-1))
        for a in Grabadora.audios(desde: c.fecha.addingTimeInterval(-3)).filter({ $0.lastPathComponent < ahora }).prefix(6) {
            let nombre = "\(id)-\(a.lastPathComponent)"
            if (try? FileManager.default.copyItem(at: a, to: carpeta.appending(path: nombre))) != nil { c.audios.append(nombre) }
        }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        let url = carpeta.appending(path: "\(id).json")
        do {
            try e.encode(c).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            print("🚩 Fallo apuntado: \(url.lastPathComponent)")
            return true
        } catch {
            print("No pude apuntar el fallo: \(error)")
            return false
        }
    }

    static func todos() -> [Caso] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let ficheros = (try? FileManager.default.contentsOfDirectory(at: Diagnostico.crear("fallos"), includingPropertiesForKeys: nil)) ?? []
        return ficheros.filter { $0.pathExtension == "json" }.compactMap { try? d.decode(Caso.self, from: Data(contentsOf: $0)) }.sorted { $0.fecha < $1.fecha }
    }

    /// Desde el menú, con sitio para decir qué se esperaba.
    static func preguntarYGuardar() {
        guard let u = ultimo else { return }
        let a = NSAlert()
        a.messageText = "¿Qué ha ido mal?"
        a.informativeText = "Tú: \(u.pregunta.prefix(120))\nRespuesta: \(u.respuesta.isEmpty ? "(ninguna)" : String(u.respuesta.prefix(200)))"
        let campo = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        campo.placeholderString = "Qué esperabas (opcional)"
        a.accessoryView = campo
        a.addButton(withTitle: "Apuntar")
        a.addButton(withTitle: "Cancelar")
        a.window.initialFirstResponder = campo
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { guardar(nota: campo.stringValue) }
    }
}

// MARK: - Batería

/// Formato en Pruebas/bateria.json. Las expresiones se comparan sin tildes ni mayúsculas.
struct Bateria: Decodable {
    struct Codigo: Decodable { var prueba, oye: String; var dice, nombre, espera: String? }
    struct Turno: Decodable { var di: String; var debe, nunca: [String]?; var herramienta: String? }
    struct Charla: Decodable { var nombre: String; var turnos: [Turno] }
    struct Audio: Decodable { var audio: String; var debe, nunca: [String]? }
    var codigo: [Codigo]?, charlas: [Charla]?, audios: [Audio]?

    /// Devuelve cuántas fallan.
    static func pasar(_ ficheros: [URL], rapida: Bool, solo: String?, con cerebro: Cerebro) async -> Int {
        var bien = 0, mal: [String] = [], preguntadas: Set<String> = []
        func apuntar(_ ok: Bool, _ nombre: String, _ detalle: @autoclosure () -> String) {
            if ok { bien += 1 } else { mal.append(nombre) }
            print(ok ? "ok   \(nombre)" : "MAL  \(nombre)\n       \(detalle())")
        }
        func cuadra(_ texto: String, _ debe: [String]?, _ nunca: [String]?) -> Bool {
            let t = Apps.normalizar(texto)
            return (debe ?? []).allSatisfy { Ordenes.es(t, $0) } && !(nunca ?? []).contains { Ordenes.es(t, $0) }
        }
        func toca(_ s: String) -> Bool { solo.map { Apps.normalizar(s).contains(Apps.normalizar($0)) } ?? true }

        for f in ficheros {
            let b: Bateria
            do { b = try JSONDecoder().decode(Bateria.self, from: Data(contentsOf: f)) }
            catch { apuntar(false, f.lastPathComponent, "no se puede leer: \(error)"); continue }
            for c in b.codigo ?? [] where toca(c.prueba + " " + c.oye) {
                let sale = codigo(c)
                apuntar(sale == c.espera, "\(c.prueba): \(c.oye)", "sale \(sale ?? "nada") y debía \(c.espera ?? "nada")")
            }
            for a in b.audios ?? [] where toca(a.audio) {
                let t = (try? await Grabadora.transcribir(f.deletingLastPathComponent().appending(path: a.audio))) ?? "(no se puede abrir)"
                apuntar(cuadra(t, a.debe, a.nunca), "audio: \(a.audio)", "entiende «\(t)»")
            }
            guard !rapida else { continue }
            for c in b.charlas ?? [] where toca(c.nombre) {
                cerebro.olvidar()
                for t in c.turnos {
                    preguntadas.insert(Apps.normalizar(t.di))
                    Asistente.Turno.ensayadas = []
                    let inicio = Date()
                    let r = (try? await cerebro.responder(t.di))?.texto ?? "(error)"
                    let usadas = Asistente.Turno.ensayadas.joined(separator: "; ")
                    let bienHerramienta = t.herramienta.map { $0.isEmpty ? usadas.isEmpty : Ordenes.es(Apps.normalizar(usadas), $0) } ?? true
                    apuntar(cuadra(r, t.debe, t.nunca) && bienHerramienta, "\(c.nombre) › \(t.di) (\(String(format: "%.1f", Date().timeIntervalSince(inicio))) s)",
                            "contesta «\(r)»\(usadas.isEmpty ? "" : " y usa \(usadas)")")
                }
            }
        }
        print("\n\(bien) bien, \(mal.count) mal")
        mal.forEach { print("  · \($0)") }
        if !rapida, solo == nil {
            let sueltos = Fallos.todos().filter { !preguntadas.contains(Apps.normalizar($0.pregunta)) }
            if !sueltos.isEmpty { print("\nFallos apuntados que aún no tienen prueba:\n" + sueltos.map { "  · «\($0.pregunta)» → «\($0.respuesta.prefix(80))» \($0.nota)" }.joined(separator: "\n")) }
        }
        return mal.count
    }

    /// Lo que decide el código, sin modelos ni micro.
    private static func codigo(_ c: Codigo) -> String? {
        switch c.prueba {
        case "corta":
            let w = Eco.palabras(c.oye)
            return Eco.interrumpe(Array(w.dropFirst(Eco.inicioUsuario(w, diciendo: Eco.palabras(c.dice ?? ""))))) ? "sí" : "no"
        case "ruido": return Eco.esRuido(Eco.palabras(c.oye)) ? "sí" : "no"
        case "despide": return Eco.despide(c.oye) ? "sí" : "no"
        case "llamada": return Activacion.trasLaPalabra(c.oye)
        case "nombre": return Nombre.tras(c.oye, nombre: c.nombre ?? "Delamain", aprendidos: [])
        case "pideMusica": return Saber.pideMusica(c.oye, consulta: c.dice ?? "") ? "sí" : "no"
        case "aclara": return Saber.aclara(c.oye) ? "sí" : "no"
        case "marca": return Fallos.esMarca(c.oye) ? "sí: \(Fallos.nota(c.oye))" : "no"
        case "leer": return Lectura.preparar(c.oye)
        default: return "prueba desconocida"
        }
    }
}
