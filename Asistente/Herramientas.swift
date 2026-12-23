//
//  Herramientas.swift
//  Asistente
//
//  Las "manos" del asistente: herramientas (Tool) que el modelo puede llamar.
//  Sirven igual para el modelo de Apple que para el de MLX, porque los dos
//  se usan a través de LanguageModelSession.
//
//  Los Tool son `nonisolated` (se llaman desde fuera del hilo principal);
//  cuando tocan AppKit, EventKit o AppleScript saltan al MainActor.
//

import AppKit
import EventKit
import FoundationModels

enum Herramientas {
    static var todas: [any Tool] {
        [AbrirApp(), PonerMusica(), ControlarMusica(), CambiarVolumen(), CrearRecordatorio(),
         CrearEvento(), ConsultarAgenda(), EjecutarAtajo(), PonerTemporizador(), EnviarMensaje(),
         ConsultarTiempo(), BuscarSitiosCerca(), BuscarEnInternet(), AbrirWeb(), BuscarViaje()]
    }

    /// Para que el temporizador pueda hablar cuando acaba (lo rellena AppState).
    static var avisar: (String) -> Void = { print($0) }
}

/// Freno contra bucles: el modelo pequeño a veces encadena llamadas sin fin
/// (abre Safari, y Notas, y Calendario…) hasta llenar su contexto.
/// En cada petición: no repite la misma llamada y hace como mucho `maximo`.
/// Si aun así insiste, se aborta la respuesta (lanzando `Turno.Bucle`) y Cerebro contesta "Hecho".
enum Turno {
    struct Bucle: Error {}

    private static var hechas: [String] = []
    private static var rechazos = 0
    private static let maximo = 3

    /// Si una herramienta sabe exactamente qué ha pasado, su frase se dice tal cual,
    /// sin que el modelo la adorne ("está disponible en Spotify" cuando no lo había puesto).
    static var respuestaExacta: String?

    static var algoHecho: Bool { !hechas.isEmpty }
    /// Si esta petición se ha abortado por bucle.
    private(set) static var cortado = false

    static var pusoMusica: Bool { hechas.contains { $0.hasPrefix("ponerMusica") } }
    /// El modelo pequeño oye el nombre de un grupo y lo pone: aquí se decide si de verdad se ha pedido.
    static var musicaVetada = false
    static let ensayo = CommandLine.arguments.contains("--bateria")
    static var ensayadas: [String] = []
    static var dicho = ""

    static func empezar() {
        hechas = []
        musicaVetada = false
        respuestaExacta = nil
        rechazos = 0
        cortado = false
    }

    /// nil si se puede ejecutar; si no, el texto que recibe el modelo en lugar del resultado.
    static func permitir(_ llamada: String) throws -> String? {
        // En la batería no se toca nada: se apunta lo que habría hecho.
        if ensayo, !llamada.hasPrefix("buscarEnInternet"), !llamada.hasPrefix("consultar") {
            ensayadas.append(llamada)
            return "Hecho."
        }
        print("🔧 \(llamada)")
        if hechas.contains(llamada) || hechas.count >= maximo {
            rechazos += 1
            if rechazos > 1 {
                cortado = true
                throw Bucle()
            }
            return "Esto ya está hecho. No llames a más herramientas: contesta al usuario en una frase."
        }
        hechas.append(llamada)
        return nil
    }
}

// MARK: - Abrir apps

nonisolated struct AbrirApp: Tool {
    let name = "abrirApp"
    let description = "Abre una aplicación del Mac por su nombre."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Nombre de la aplicación, por ejemplo Safari, Calendario, Notas o Ajustes del Sistema")
        let nombre: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        guard let url = Apps.buscar(arguments.nombre) else {
            return "No encuentro ninguna app llamada \(arguments.nombre)."
        }
        let nombre = Apps.nombreEnEspanol(url) ?? url.deletingPathExtension().lastPathComponent
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return "Hecho: \(nombre) abierta."
        } catch {
            print("No se pudo abrir \(nombre): \(error)")
            return "No he podido abrir \(nombre)."
        }
    }
}

nonisolated enum Apps {
    private static let carpetas = [
        "/Applications", "/Applications/Utilities",
        "/System/Applications", "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
    ]

    /// Busca por nombre visible (en castellano: "Calendario", "Música"…) o por nombre de fichero.
    static func buscar(_ nombre: String) -> URL? {
        let buscado = normalizar(nombre)
        var candidatas: [(url: URL, nombres: [String])] = []
        for carpeta in carpetas {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: carpeta), includingPropertiesForKeys: nil)) ?? []
            for url in urls where url.pathExtension == "app" {
                let fichero = url.deletingPathExtension().lastPathComponent
                var nombres = [normalizar(fichero)]
                if let espanol = nombreEnEspanol(url) { nombres.append(normalizar(espanol)) }
                candidatas.append((url, nombres))
            }
        }
        return candidatas.first { $0.nombres.contains(buscado) }?.url
            ?? candidatas.first { $0.nombres.contains { $0.hasPrefix(buscado) } }?.url
            ?? candidatas.first { $0.nombres.contains { $0.contains(buscado) } }?.url
    }

    /// Nombre de la app en castellano ("Calculator" → "Calculadora").
    /// No sirve FileManager.displayName: devuelve el idioma de *nuestra* app, que no está localizada.
    static func nombreEnEspanol(_ app: URL) -> String? {
        let recursos = app.appendingPathComponent("Contents/Resources")
        // Apps de Apple: un .loctable con todos los idiomas.
        if let tabla = NSDictionary(contentsOf: recursos.appendingPathComponent("InfoPlist.loctable")),
           let es = (tabla["es"] ?? tabla["es_ES"]) as? [String: Any],
           let nombre = (es["CFBundleDisplayName"] ?? es["CFBundleName"]) as? String {
            return nombre
        }
        // Resto: es.lproj/InfoPlist.strings.
        for carpeta in ["es.lproj", "es_ES.lproj", "Spanish.lproj"] {
            if let tabla = NSDictionary(contentsOf: recursos.appendingPathComponent("\(carpeta)/InfoPlist.strings")),
               let nombre = (tabla["CFBundleDisplayName"] ?? tabla["CFBundleName"]) as? String {
                return nombre
            }
        }
        return nil
    }

    static func normalizar(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .init(identifier: "es_ES"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }
}

// MARK: - Música y volumen

nonisolated struct ControlarMusica: Tool {
    let name = "controlarMusica"
    let description = "Controla lo que ya suena (app Música o Spotify): reanudar, pausar, siguiente o anterior canción, o decir qué está sonando. Para poner algo concreto usa ponerMusica."

    @Generable nonisolated enum Accion {
        case reanudar, pausar, siguiente, anterior, queSuena
    }

    @Generable nonisolated struct Arguments {
        let accion: Accion
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let accion: Musica.Accion = switch arguments.accion {
        case .reanudar: .reproducir
        case .pausar: .pausar
        case .siguiente: .siguiente
        case .anterior: .anterior
        case .queSuena: .queSuena
        }
        return await Musica.controlar(accion, consulta: nil, en: nil, tipo: .cancion)
    }
}

nonisolated struct PonerMusica: Tool {
    let name = "ponerMusica"
    let description = "Busca y pone una canción, artista, álbum o lista concretos. Si el usuario no dice en qué app, no le preguntes: llama igualmente sin app."

    @Generable nonisolated enum App {
        case musica, spotify
    }

    @Generable nonisolated enum Tipo {
        case cancion, artista, album, lista
    }

    @Generable nonisolated struct Arguments {
        @Guide(description: "Qué poner: nombre de la canción, del artista o grupo, del álbum o de la lista")
        let consulta: String
        @Guide(description: "cancion si nombra una canción o pide 'una canción de X'; artista si solo nombra al grupo o cantante; album; lista")
        let tipo: Tipo
        @Guide(description: "Solo si el usuario nombra la app: spotify o musica")
        let app: App?
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        let dicho = await Turno.dicho
        if await Turno.musicaVetada || !Saber.pideMusica(dicho, consulta: arguments.consulta) {
            print("🚫 ponerMusica sin que lo haya pedido: \(arguments.consulta)")
            return "El usuario NO ha pedido música: está hablando de ella. No pongas nada; contesta a lo que ha dicho en una frase."
        }
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let pedido: Reproductor? = switch arguments.app {
        case .spotify: .spotify
        case .musica: .musica
        case nil: nil
        }
        let tipo: Spotify.Tipo = switch arguments.tipo {
        case .cancion: .cancion
        case .artista: .artista
        case .album: .album
        case .lista: .lista
        }
        let consulta = Musica.limpiarConsulta(arguments.consulta)
        guard !consulta.isEmpty else { return "No he entendido qué quieres poner." }
        let resultado = await Musica.controlar(.buscar, consulta: consulta, en: pedido, tipo: tipo)
        await MainActor.run { Turno.respuestaExacta = resultado }
        return resultado
    }
}

nonisolated struct CambiarVolumen: Tool {
    let name = "cambiarVolumen"
    let description = "Cambia el volumen de salida del Mac."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Volumen de 0 a 100", .range(0...100))
        let nivel: Int
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let nivel = arguments.nivel
        await MainActor.run { _ = AppleScript.ejecutar("set volume output volume \(nivel)") }
        return "Volumen al \(nivel) %."
    }
}

// MARK: - Calendario y recordatorios

nonisolated enum Fechas {
    /// Acepta "2026-12-09 17:30", "2026-12-09T17:30", ISO 8601 completo o solo "2026-12-09".
    static func leer(_ texto: String) -> Date? {
        let t = texto.trimmingCharacters(in: .whitespaces)
        for formato in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = .current
            f.dateFormat = formato
            if let fecha = f.date(from: t) { return fecha }
        }
        return try? Date(t, strategy: .iso8601)
    }

    /// "mañana", "el viernes", "28 de diciembre", "el 28" o una fecha escrita → ese día.
    /// Lo calcula el código porque el modelo pequeño se equivoca (para "mañana" daba el día 1).
    static func entender(_ texto: String, hoy: Date = Date()) -> Date? {
        if let fecha = leer(texto) { return fecha }
        // La hora fuera: en "el viernes a las 5", el 5 no es el día.
        let t = Apps.normalizar(texto).replacingOccurrences(of: patronHora, with: " ", options: .regularExpression)
        let cal = Calendar.current
        let inicio = cal.startOfDay(for: hoy)
        func dentroDe(_ n: Int) -> Date? { cal.date(byAdding: .day, value: n, to: inicio) }

        if t.contains("pasado manana") { return dentroDe(2) }
        // "esta mañana" y "hoy por la mañana" son hoy.
        if t.contains("hoy") || t.contains("ahora") || t.contains("esta ") { return inicio }
        if t.contains("manana") && !t.contains("por la manana") || t.contains("manana por") { return dentroDe(1) }

        let palabras = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
                     "septiembre", "octubre", "noviembre", "diciembre"]
        if let numero = palabras.compactMap({ Int($0) }).first, (1...31).contains(numero) {
            var c = DateComponents(day: numero)
            if let mes = meses.firstIndex(where: palabras.contains) { c.month = mes + 1 }
            // Un segundo antes, para que hoy mismo también valga.
            return cal.nextDate(after: inicio.addingTimeInterval(-1), matching: c, matchingPolicy: .nextTime)
        }
        let dias = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado"]
        if t.contains("fin de semana") || t.contains("finde") {
            return cal.nextDate(after: inicio.addingTimeInterval(-1), matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)
        }
        if let dia = dias.firstIndex(where: palabras.contains) {
            return cal.nextDate(after: inicio.addingTimeInterval(-1), matching: DateComponents(weekday: dia + 1), matchingPolicy: .nextTime)
        }
        return nil
    }

    /// Los próximos días ya calculados, para las instrucciones del modelo.
    static func calendario(dias: Int = 8, desde hoy: Date = Date()) -> String {
        (0..<dias).compactMap { n in
            guard let d = Calendar.current.date(byAdding: .day, value: n, to: hoy) else { return nil }
            let nombre = d.formatted(.dateTime.weekday(.wide).locale(.init(identifier: "es_ES")))
            let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
            let pista = ["hoy, ", "mañana, ", "pasado mañana, "]
            return (n < 3 ? pista[n] : n == 7 ? "el próximo " : "") + nombre
                + String(format: " = %04d-%02d-%02d", c.year!, c.month!, c.day!)
        }.joined(separator: "; ")
    }

    static func decir(_ fecha: Date, hora: Bool = true) -> String {
        fecha.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.init(identifier: "es_ES")))
            + (hora ? " a las " + fecha.formatted(.dateTime.hour().minute().locale(.init(identifier: "es_ES"))) : "")
    }
}

@MainActor
enum Agenda {
    static let almacen = EKEventStore()

    static func crearRecordatorio(_ titulo: String, cuando: Date?) async -> String {
        guard (try? await almacen.requestFullAccessToReminders()) == true else {
            return "No tengo permiso para Recordatorios. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Recordatorios."
        }
        let r = EKReminder(eventStore: almacen)
        r.title = titulo
        r.calendar = almacen.defaultCalendarForNewReminders()
        if let cuando {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: cuando)
            r.addAlarm(EKAlarm(absoluteDate: cuando))
        }
        do {
            try almacen.save(r, commit: true)
            return "Recordatorio creado: \(titulo)" + (cuando.map { ", para el \(Fechas.decir($0))" } ?? "") + "."
        } catch {
            return "No pude guardar el recordatorio: \(error.localizedDescription)"
        }
    }

    static func crearEvento(_ titulo: String, inicio: Date, minutos: Int) async -> String {
        guard (try? await almacen.requestFullAccessToEvents()) == true else {
            return "No tengo permiso para Calendario. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Calendarios."
        }
        let e = EKEvent(eventStore: almacen)
        e.title = titulo
        e.startDate = inicio
        e.endDate = inicio.addingTimeInterval(TimeInterval(max(minutos, 5) * 60))
        e.calendar = almacen.defaultCalendarForNewEvents
        do {
            try almacen.save(e, span: .thisEvent, commit: true)
            return "Evento creado: \(titulo), el \(Fechas.decir(inicio))."
        } catch {
            return "No pude guardar el evento: \(error.localizedDescription)"
        }
    }

    static func eventos(del dia: Date) async -> String {
        guard (try? await almacen.requestFullAccessToEvents()) == true else {
            return "No tengo permiso para Calendario."
        }
        let inicio = Calendar.current.startOfDay(for: dia)
        let fin = Calendar.current.date(byAdding: .day, value: 1, to: inicio)!
        let eventos = almacen.events(matching: almacen.predicateForEvents(withStart: inicio, end: fin, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        let dia = Fechas.decir(inicio, hora: false)
        guard !eventos.isEmpty else { return "No hay nada en el calendario el \(dia)." }
        let lista = eventos.map { e in
            e.isAllDay ? "\(e.title ?? "Sin título") (todo el día)"
                : "\(e.startDate.formatted(.dateTime.hour().minute().locale(.init(identifier: "es_ES")))) \(e.title ?? "Sin título")"
        }
        return "El \(dia): " + lista.joined(separator: "; ") + "."
    }
}

nonisolated struct CrearRecordatorio: Tool {
    let name = "crearRecordatorio"
    let description = "Crea un recordatorio en la app Recordatorios, opcionalmente con fecha y hora de aviso."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Qué hay que recordar, corto")
        let titulo: String
        @Guide(description: "Cuándo avisar, con formato yyyy-MM-dd HH:mm. Si dijo el día pero no la hora, a las 09:00. Vacío si no se dijo cuándo")
        let cuando: String?
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let cuando = arguments.cuando.flatMap(Fechas.leer)
        return await Agenda.crearRecordatorio(arguments.titulo, cuando: cuando)
    }
}

nonisolated struct CrearEvento: Tool {
    let name = "crearEvento"
    let description = "Crea un evento o cita en el Calendario."

    @Generable nonisolated struct Arguments {
        let titulo: String
        @Guide(description: "Inicio, con formato yyyy-MM-dd HH:mm")
        let inicio: String
        @Guide(description: "Duración en minutos; 60 si no se dijo")
        let minutos: Int
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        guard let inicio = Fechas.leer(arguments.inicio) else {
            return "No entiendo la fecha \(arguments.inicio)."
        }
        return await Agenda.crearEvento(arguments.titulo, inicio: inicio, minutos: arguments.minutos)
    }
}

nonisolated struct ConsultarAgenda: Tool {
    let name = "consultarAgenda"
    let description = "Dice qué eventos hay en el Calendario un día concreto."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Día, con formato yyyy-MM-dd")
        let dia: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        guard let dia = Fechas.leer(arguments.dia) else { return "No entiendo la fecha \(arguments.dia)." }
        return await Agenda.eventos(del: dia)
    }
}

// MARK: - Atajos

nonisolated struct EjecutarAtajo: Tool {
    let name = "ejecutarAtajo"
    let description = "Ejecuta un atajo de la app Atajos (Shortcuts) por su nombre."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Nombre del atajo")
        let nombre: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let atajos = (try? Self.shortcuts(["list"]))?.split(separator: "\n").map(String.init) ?? []
        let buscado = Apps.normalizar(arguments.nombre)
        guard let atajo = atajos.first(where: { Apps.normalizar($0) == buscado })
                ?? atajos.first(where: { Apps.normalizar($0).contains(buscado) }) else {
            return "No tengo ningún atajo llamado \(arguments.nombre)."
        }
        let salida = (try? Self.shortcuts(["run", atajo]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return salida.isEmpty ? "Atajo \(atajo) ejecutado." : "Atajo \(atajo) ejecutado. Resultado: \(salida)"
    }

    private static func shortcuts(_ argumentos: [String]) throws -> String {
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        proceso.arguments = argumentos
        let tuberia = Pipe()
        proceso.standardOutput = tuberia
        try proceso.run()
        let datos = tuberia.fileHandleForReading.readDataToEndOfFile()
        proceso.waitUntilExit()
        return String(decoding: datos, as: UTF8.self)
    }
}

// MARK: - Temporizador

nonisolated struct PonerTemporizador: Tool {
    let name = "ponerTemporizador"
    let description = "Pone un temporizador que avisa en voz alta cuando termina."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Duración total en segundos")
        let segundos: Int
        @Guide(description: "Para qué es, si se dijo (por ejemplo: la pasta)")
        let motivo: String?
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let segundos = max(arguments.segundos, 1)
        let motivo = arguments.motivo
        await Temporizadores.poner(segundos: segundos, motivo: motivo)
        let duracion = await Temporizadores.decir(segundos)
        return "Temporizador de \(duracion) en marcha."
    }
}
