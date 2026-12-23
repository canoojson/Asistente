//
//  Web.swift
//  Asistente
//
//  Internet: buscar información para contestar en voz (buscarEnInternet)
//  y abrir páginas o búsquedas en Brave (abrirWeb).
//
//  La búsqueda usa la API oficial de Brave Search si hay clave en el Llavero
//  (se pide desde el menú; plan gratuito en api-dashboard.search.brave.com).
//  Sin clave, varios artículos de la Wikipedia en español y titulares que vengan al caso.
//

import AppKit
import FoundationModels

// MARK: - Buscar en internet

nonisolated struct BuscarEnInternet: Tool {
    let name = "buscarEnInternet"
    let description = "Busca en internet información actual o que no sabes: noticias, resultados, precios, horarios, datos recientes. Devuelve fragmentos con los que contestar."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Qué buscar, en pocas palabras, como se escribiría en un buscador")
        let consulta: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let consulta = arguments.consulta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !consulta.isEmpty else { return "No sé qué buscar." }
        // Billetes, vuelos, hoteles…: los precios de verdad solo salen en las webs de venta,
        // no en un buscador. Mejor ponérselo delante en Brave que contestar a medias.
        if Buscador.esCompra(consulta) {
            let abierto = await Navegador.abrir(consulta)
            return abierto.hasPrefix("Hecho")
                ? "Los precios solo salen en las webs de venta, así que he abierto la búsqueda en Brave. Díselo al usuario en una frase. (Para viajes usa mejor buscarViaje.)"
                : abierto
        }
        return await Buscador.buscar(consulta)
    }
}

nonisolated enum Buscador {
    /// El modelo de Apple tiene poco contexto (≈4000 tokens): resultados cortos.
    private static let maximoCaracteres = 1500
    private static let agente = "Asistente/1.0 (asistente de voz personal para macOS)"

    /// Búsquedas de cosas que se compran o reservan, con precios que cambian al momento.
    static func esCompra(_ consulta: String) -> Bool {
        let t = Apps.normalizar(consulta)
        return ["billete", "vuelo", "tren", "ave ", "renfe", "iryo", "ouigo", "autobus", "hotel", "alojamiento",
                "reserva", "entradas", "mas barato", "precio mas bajo", "comprar"].contains { t.contains($0) }
    }

    @MainActor static var claveBrave: String? { Llavero.leer("braveSearchKey") }

    static func buscar(_ consulta: String) async -> String {
        if let clave = await claveBrave {
            do {
                return try await brave(consulta, clave: clave)
            } catch {
                print("Brave Search falló (\(error)); pruebo sin clave")
            }
        }
        let encontrado = await fuentes(consulta, porArticulo: 420)
        return encontrado.isEmpty ? "No he encontrado nada fiable sobre \(consulta). Dilo así, sin inventar."
            : recortar("Comprueba cuál de estas fuentes responde de verdad a la pregunta; puede que ninguna:\n" + encontrado)
    }

    /// Sin clave: varios artículos de la Wikipedia y los titulares que vengan al caso.
    static func fuentes(_ consulta: String, porArticulo: Int = 700) async -> String {
        async let titulares = Noticias.titulares(consulta, maximo: 8)
        async let articulos = wikipedia(consulta, porArticulo: porArticulo)
        let buscadas = Texto.palabras(consulta)
        // Google Noticias siempre devuelve algo: solo valen los que compartan casi todas las palabras.
        let utiles = await titulares.filter { buscadas.intersection(Texto.palabras($0)).count >= max(2, buscadas.count - 1) }.prefix(3)
        var trozos: [String] = []
        do { trozos = try await articulos } catch { print("Wikipedia falló: \(error)") }
        if !utiles.isEmpty { trozos.append("Titulares de estos días: " + utiles.joined(separator: "; ")) }
        return trozos.map { "- " + $0 }.joined(separator: "\n")
    }

    // MARK: Brave Search API

    struct FalloHTTP: Error { let codigo: Int }

    private static func brave(_ consulta: String, clave: String) async throws -> String {
        var c = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
        c.queryItems = [.init(name: "q", value: consulta), .init(name: "count", value: "5"),
                        .init(name: "country", value: "ES"), .init(name: "search_lang", value: "es"),
                        .init(name: "extra_snippets", value: "true")]
        var peticion = URLRequest(url: c.url!, timeoutInterval: 8)
        peticion.setValue(clave, forHTTPHeaderField: "X-Subscription-Token")
        peticion.setValue("application/json", forHTTPHeaderField: "Accept")
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        let codigo = (respuesta as? HTTPURLResponse)?.statusCode ?? 0
        guard codigo == 200 else { throw FalloHTTP(codigo: codigo) }

        guard let json = try JSONSerialization.jsonObject(with: datos) as? [String: Any] else { return "Sin resultados." }
        var trozos: [String] = []
        // Respuestas directas (el tiempo, conversiones…) si las hay.
        if let infobox = (json["infobox"] as? [String: Any])?["results"] as? [[String: Any]],
           let primero = infobox.first, let texto = primero["long_desc"] as? String ?? primero["description"] as? String {
            trozos.append(limpiar(texto))
        }
        let resultados = ((json["web"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        for r in resultados {
            let titulo = limpiar(r["title"] as? String ?? "")
            var texto = limpiar(r["description"] as? String ?? "")
            if let extra = (r["extra_snippets"] as? [String])?.first { texto += " " + limpiar(extra) }
            let edad = (r["age"] as? String).map { " (\($0))" } ?? ""
            trozos.append("\(titulo)\(edad): \(texto)")
        }
        guard !trozos.isEmpty else { return "No he encontrado nada sobre \(consulta)." }
        return recortar("Resultados de internet para \"\(consulta)\":\n" + trozos.joined(separator: "\n"))
    }

    // MARK: Wikipedia (sin clave)

    private static func wikipedia(_ consulta: String, porArticulo: Int) async throws -> [String] {
        var c = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"),
                        .init(name: "generator", value: "search"), .init(name: "gsrsearch", value: consulta), .init(name: "gsrlimit", value: "5"),
                        .init(name: "prop", value: "extracts"), .init(name: "exintro", value: "1"), .init(name: "explaintext", value: "1"),
                        .init(name: "exlimit", value: "5")]
        let json = try await pedirJSON(c.url!)
        let paginas = ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.map { $0 } ?? []
        return paginas.sorted { ($0["index"] as? Int ?? 9) < ($1["index"] as? Int ?? 9) }.enumerated().compactMap { i, p in
            guard let titulo = p["title"] as? String, let texto = p["extract"] as? String, !texto.isEmpty else { return nil }
            let limpio = alisar(texto)
            // Los primeros suelen ser los buenos: más sitio para ellos.
            return "\(titulo): " + Saber.loQueToca(limpio, consulta: consulta, maximo: i < 2 ? porArticulo * 2 : porArticulo / 3)
        }
    }

    /// El principio de un artículo por su título exacto; nil si no existe.
    static func articulo(_ titulo: String) async -> String? {
        var c = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "prop", value: "extracts"),
                        .init(name: "exintro", value: "1"), .init(name: "explaintext", value: "1"), .init(name: "redirects", value: "1"),
                        .init(name: "titles", value: titulo)]
        guard let json = try? await pedirJSON(c.url!),
              let p = ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first,
              let texto = p["extract"] as? String, !texto.isEmpty else { return nil }
        return "\(titulo): " + Saber.loQueToca(alisar(texto), consulta: "quien gano campeon", maximo: 1500)
    }

    /// El trozo de cada artículo donde sale lo buscado: a menudo está lejos de la introducción.
    static func fragmentos(_ consulta: String) async -> [String] {
        var c = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "list", value: "search"),
                        .init(name: "srsearch", value: consulta), .init(name: "srlimit", value: "8"), .init(name: "srprop", value: "snippet")]
        guard let json = try? await pedirJSON(c.url!),
              let lista = (json["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return [] }
        return lista.compactMap { r in
            guard let titulo = r["title"] as? String, let s = r["snippet"] as? String, !s.isEmpty else { return nil }
            return "\(titulo) (fragmento): …\(alisar(limpiar(s)))…"
        }
    }

    static func wikisource(_ titulo: String) async -> String? {
        var c = URLComponents(string: "https://es.wikisource.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "prop", value: "extracts"),
                        .init(name: "explaintext", value: "1"), .init(name: "titles", value: titulo)]
        guard let json = try? await pedirJSON(c.url!) else { return nil }
        return ((json["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first?["extract"] as? String
    }

    /// Artículos enteros, no solo el principio: para comprobar un dato suelto.
    static func completos(_ consulta: String, maximo: Int) async -> [String] {
        var c = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "list", value: "search"),
                        .init(name: "srsearch", value: consulta), .init(name: "srlimit", value: String(maximo))]
        guard let json = try? await pedirJSON(c.url!),
              let lista = (json["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return [] }
        var textos: [String] = []
        for titulo in lista.compactMap({ $0["title"] as? String }) {
            var u = URLComponents(string: "https://es.wikipedia.org/w/api.php")!
            u.queryItems = [.init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "prop", value: "extracts"),
                            .init(name: "explaintext", value: "1"), .init(name: "titles", value: titulo)]
            guard let j = try? await pedirJSON(u.url!),
                  let t = ((j["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first?["extract"] as? String else { continue }
            textos.append("\(titulo): \(alisar(t))")
        }
        return textos
    }

    /// En una línea, y sin puntos de siglas, que parten las frases ("F. C.").
    private static func alisar(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: #"\bF\. ?C\."#, with: "FC", options: .regularExpression)
            .replacingOccurrences(of: #"\bC\. ?F\."#, with: "CF", options: .regularExpression)
            .replacingOccurrences(of: #"\b([ad])\. ?C\."#, with: "$1.C.", options: .regularExpression)
    }

    private static func pedirJSON(_ url: URL) async throws -> [String: Any] {
        var peticion = URLRequest(url: url, timeoutInterval: 8)
        peticion.setValue(agente, forHTTPHeaderField: "User-Agent")
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        let codigo = (respuesta as? HTTPURLResponse)?.statusCode ?? 0
        guard codigo == 200 else { throw FalloHTTP(codigo: codigo) }
        return (try JSONSerialization.jsonObject(with: datos) as? [String: Any]) ?? [:]
    }

    // MARK: Texto

    /// Quita etiquetas HTML (<strong>…) y entidades sencillas.
    private static func limpiar(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func recortar(_ s: String) -> String {
        s.count <= maximoCaracteres ? s : String(s.prefix(maximoCaracteres)) + "…"
    }
}

// MARK: - Abrir en Brave

nonisolated struct AbrirWeb: Tool {
    let name = "abrirWeb"
    let description = "Abre el navegador Brave: una página web concreta, una búsqueda para que el usuario la vea en pantalla, o Brave sin más."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Dirección web (por ejemplo youtube.com) o texto a buscar. Vacío para abrir Brave sin más")
        let destino: String?
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        // El modelo a veces deja dentro "en Brave" o "en el navegador": fuera.
        let destino = (arguments.destino ?? "")
            .replacingOccurrences(of: #"(?i)\s*(en|con)\s+(brave|el navegador|internet|google)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return await Navegador.abrir(destino)
    }
}

@MainActor
enum Navegador {
    private static let idBrave = "com.brave.Browser"

    static func abrir(_ destino: String) async -> String {
        let brave = NSWorkspace.shared.urlForApplication(withBundleIdentifier: idBrave)
        let conf = NSWorkspace.OpenConfiguration()
        conf.activates = true

        // Sin destino (o si el modelo pasa "Brave" como destino): solo abrir el navegador.
        let normalizado = Apps.normalizar(destino)
        if normalizado.isEmpty || normalizado == "brave" || normalizado == "brave browser" {
            guard let brave else { return "No tengo Brave instalado." }
            _ = try? await NSWorkspace.shared.openApplication(at: brave, configuration: conf)
            return "Hecho: Brave abierto."
        }

        let (url, descripcion) = destinoURL(destino)
        do {
            if let brave {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: brave, configuration: conf)
            } else {
                NSWorkspace.shared.open(url) // sin Brave, el navegador por defecto
            }
            return "Hecho: \(descripcion) abierto en Brave. Dile solo que ya lo tiene en pantalla, sin inventar contenido."
        } catch {
            print("No se pudo abrir \(url): \(error)")
            return "No he podido abrir \(descripcion)."
        }
    }

    /// nil si va bien; si no, la frase de error para el modelo.
    static func abrirURL(_ url: URL) async -> String? {
        let conf = NSWorkspace.OpenConfiguration()
        conf.activates = true
        do {
            if let brave = NSWorkspace.shared.urlForApplication(withBundleIdentifier: idBrave) {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: brave, configuration: conf)
            } else {
                NSWorkspace.shared.open(url)
            }
            return nil
        } catch {
            print("No se pudo abrir \(url): \(error)")
            return "No he podido abrir el navegador."
        }
    }

    /// "youtube.com" o "https://…" → esa web; cualquier otra cosa → búsqueda en Brave Search.
    private static func destinoURL(_ destino: String) -> (URL, String) {
        let sinEspacios = !destino.contains(" ")
        if sinEspacios, destino.hasPrefix("http"), let url = URL(string: destino) {
            return (url, url.host() ?? destino)
        }
        if sinEspacios, destino.range(of: #"^[\w-]+(\.[\w-]+)+(/\S*)?$"#, options: .regularExpression) != nil,
           let url = URL(string: "https://" + destino.lowercased()) {
            return (url, destino.lowercased())
        }
        var c = URLComponents(string: "https://search.brave.com/search")!
        c.queryItems = [.init(name: "q", value: destino)]
        return (c.url!, "la búsqueda de \(destino)")
    }
}

// MARK: - Configuración (desde el menú)

enum ConfigBusqueda {
    static var configurado: Bool { Buscador.claveBrave != nil }

    static func pedirClave() {
        let aviso = NSAlert()
        aviso.messageText = "Configurar Brave Search"
        aviso.informativeText = "Pega la clave de la API de Brave Search (api-dashboard.search.brave.com, plan gratuito). Se guarda en el Llavero de este Mac. Sin clave, el asistente solo busca en la Wikipedia."
        let campo = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        campo.placeholderString = "Clave de la API"
        aviso.accessoryView = campo
        aviso.addButton(withTitle: "Guardar")
        aviso.addButton(withTitle: "Cancelar")
        NSApp.activate()
        aviso.window.initialFirstResponder = campo
        guard aviso.runModal() == .alertFirstButtonReturn else { return }
        let clave = campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clave.isEmpty else { return }
        Llavero.guardar("braveSearchKey", clave)
    }
}

// MARK: - Viajes

/// Billetes y alojamiento: los precios solo salen en las webs de venta, así que se abre
/// la búsqueda ya rellenada en Brave. Si falta un dato, se le pide al modelo que lo pregunte.
nonisolated struct BuscarViaje: Tool {
    let name = "buscarViaje"
    let description = "Busca billetes de tren, avión o autobús, u hotel, y abre los resultados con precios en Brave. Llámala con los datos que tengas, aunque falten: si falta algo imprescindible, ella te dirá qué preguntar. No inventes los que falten."

    @Generable nonisolated enum Tipo {
        case tren, avion, autobus, hotel
    }

    @Generable nonisolated struct Arguments {
        let tipo: Tipo
        @Guide(description: "Ciudad de salida, solo si el usuario la ha dicho. Vacío si no (en hoteles, vacío)")
        let origen: String?
        @Guide(description: "Ciudad de destino (o del hotel)")
        let destino: String
        @Guide(description: "Primer día: fecha de ida o de entrada al hotel, con formato yyyy-MM-dd. Vacío si no la ha dicho")
        let fecha: String?
        @Guide(description: "Último día, yyyy-MM-dd: vuelta del viaje o salida del hotel. En 'del 3 al 6 de enero' es el 6. Vacío si no lo ha dicho")
        let hasta: String?
    }

    @concurrent func call(arguments a: Arguments) async throws -> String {
        print("🧳 \(a)")
        // Los modelos a veces se inventan el origen (p. ej. "Madrid"): solo vale si el usuario lo ha dicho.
        // Si no lo ha dicho, sale de donde está (salvo que sea justo el destino).
        let aqui = await Ubicacion.actual?.ciudad.nilSiVacio.flatMap { Apps.normalizar($0) == Apps.normalizar(a.destino) ? nil : $0 }
        let origen = a.origen?.trimmingCharacters(in: .whitespaces).nilSiVacio.flatMap { o in
            Viajes.loDicho.contains { Apps.normalizar($0).contains(Apps.normalizar(o)) } ? o : nil
        } ?? aqui
        let fecha = a.fecha.flatMap(Fechas.leer)
        // Antes de gastar el turno: si falta algo, que lo pregunte.
        if a.tipo != .hotel && origen == nil {
            return "Falta la ciudad de salida. No busques todavía: pregúntale al usuario desde dónde sale, en una frase."
        }
        if fecha == nil {
            return a.tipo == .hotel
                ? "Faltan las fechas. No busques todavía: pregúntale qué días quiere el hotel."
                : "Falta la fecha. No busques todavía: pregúntale qué día quiere viajar."
        }
        let hasta = a.hasta.flatMap(Fechas.leer).flatMap { $0 > fecha! ? $0 : nil }
        if a.tipo == .hotel && hasta == nil {
            return "Falta hasta qué día quiere el hotel. No busques todavía: pregúntale cuántas noches o qué día se va."
        }
        if let alto = try await Turno.permitir("\(name): \(a)") { return alto }
        let url = Viajes.url(a, origen: origen, fecha: fecha!, vuelta: hasta)
        let resultado = await Navegador.abrirURL(url)
        return resultado ?? "He abierto en Brave la búsqueda con los precios\(a.tipo == .hotel ? "" : ", saliendo de \(origen ?? "")"). Díselo al usuario en una frase, sin inventar precios ni horarios."
    }
}

nonisolated enum Viajes {
    /// Lo que ha dicho el usuario en la conversación actual (lo rellena Cerebro).
    nonisolated(unsafe) static var loDicho: [String] = []

    static func url(_ a: BuscarViaje.Arguments, origen: String?, fecha: Date, vuelta: Date?) -> URL {
        let iso = { (d: Date) in d.formatted(.iso8601.year().month().day().dateSeparator(.dash)) }
        let legible = { (d: Date) in d.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "es_ES"))) }
        switch a.tipo {
        case .hotel:
            let salida = vuelta ?? Calendar.current.date(byAdding: .day, value: 1, to: fecha)!
            var c = URLComponents(string: "https://www.booking.com/searchresults.es.html")!
            c.queryItems = [.init(name: "ss", value: a.destino), .init(name: "checkin", value: iso(fecha)),
                            .init(name: "checkout", value: iso(salida)), .init(name: "group_adults", value: "1"),
                            .init(name: "no_rooms", value: "1"), .init(name: "order", value: "price")]
            return c.url!
        case .avion:
            var q = "Vuelos de \(origen ?? "") a \(a.destino) el \(iso(fecha))"
            if let vuelta { q += " vuelta el \(iso(vuelta))" }
            var c = URLComponents(string: "https://www.google.com/travel/flights")!
            c.queryItems = [.init(name: "q", value: q), .init(name: "hl", value: "es"), .init(name: "curr", value: "EUR")]
            return c.url!
        case .tren, .autobus:
            var q = "billetes \(a.tipo == .tren ? "tren" : "autobús") \(origen ?? "") \(a.destino) \(legible(fecha))"
            if let vuelta { q += " vuelta \(legible(vuelta))" }
            q += " más baratos"
            var c = URLComponents(string: "https://search.brave.com/search")!
            c.queryItems = [.init(name: "q", value: q)]
            return c.url!
        }
    }
}

extension String {
    nonisolated var nilSiVacio: String? { isEmpty ? nil : self }
}
