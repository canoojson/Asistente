//
//  Resumen.swift
//  Asistente
//
//  Resumen del día, noticias, rutas, notas y correo.
//

import AppKit
import MapKit

enum Resumen {
    static func intentar(_ pregunta: String, _ t: String) async -> String? {
        if Ordenes.es(t, #"^(hazme |dame |dime )?(el |un )?resumen (del dia|de la manana|de hoy)$"#, #"^como tengo el dia$"#, #"^que me espera hoy$"#, #"^buenos dias$"#) {
            return await delDia()
        }
        if Ordenes.es(t, #"\b(noticias|titulares)\b"#), !Ordenes.es(t, "abre|navegador|brave|canal|app") {
            let tema = Ordenes.captura(#"(?:noticias|titulares)\s+(?:de|del|sobre|en)\s+(?:la |el |los |las )?(.+)$"#, en: pregunta)
            let general = tema.map { ["hoy", "ultima hora", "dia", "ahora"].contains(Apps.normalizar($0)) } ?? true
            return await Noticias.decir(general ? nil : tema)
        }
        if let nota = Ordenes.captura(#"^(?:apunta|apúntame|anota|anótame|toma nota de|toma nota|crea una nota(?: con| que diga)?|nota:?)\s*(?:que |:)?\s*(.+)$"#, en: pregunta) {
            let html = nota.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            return AppleScript.ejecutar("tell application \"Notes\" to make new note with properties {body:\(AppleScript.texto(html))}") == nil
                ? "No he podido crear la nota. Mira si tengo permiso para controlar Notas." : "Apuntado en Notas."
        }
        if Ordenes.es(t, #"\b(correo|correos|email|emails|mails?)\b.*\b(nuevos?|sin leer|pendientes?)\b"#, #"^(lee|leeme|mira|revisa)( el| mi| los| mis)? (correo|correos|emails?)$"#, #"^tengo (algun )?(correo|email)s?$"#) {
            return correo()
        }
        if let destino = Ordenes.captura(#"(?:cuánto|cuanto) (?:tiempo )?(?:tardo|se tarda|hay|queda|tardaría|tardaria)(?: en llegar| en ir)?\s+(?:hasta|a|al)\s+(.+)$"#, en: pregunta) {
            return await Rutas.cuanto(hasta: destino, generico: Ordenes.es(t, #"\b(al|a la|a los|a las|hasta el|hasta la) "#))
        }
        return nil
    }

    private static func delDia() async -> String {
        var partes: [String] = []
        let hora = Calendar.current.component(.hour, from: Date())
        partes.append(hora < 14 && hora >= 5 ? "¡Buenos días!" : hora < 21 && hora >= 14 ? "¡Buenas tardes!" : "¡Buenas noches!")
        if let aqui = Ubicacion.actual, let tiempo = try? await Tiempo.prevision(en: aqui, dia: Date()) { partes.append(tiempo) }
        partes.append(await Agenda.eventos(del: Date()))
        let hoy = await Agenda.recordatorios().filter { $0.fecha.map { $0 < Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400) } ?? false }
        if !hoy.isEmpty { partes.append("Recordatorios para hoy: " + hoy.prefix(5).map(\.titulo).joined(separator: "; ") + ".") }
        return partes.joined(separator: " ")
    }

    private static func correo() -> String {
        // Solo si Mail ya está abierto: abrirlo a quien no lo usa saca su asistente de configuración.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty else {
            return "Solo puedo mirar el correo de la app Mail, y no está abierta."
        }
        guard let r = AppleScript.ejecutar("""
            tell application "Mail"
                set n to unread count of inbox
                set salida to (n as text)
                if n > 0 then
                    repeat with m in (messages 1 thru (my minimo(3, n)) of inbox whose read status is false)
                        set salida to salida & linefeed & (extract name from (sender of m)) & ": " & (subject of m)
                    end repeat
                end if
                return salida
            end tell
            on minimo(a, b)
                if a < b then return a
                return b
            end minimo
            """) else { return "No he podido leer el correo. Mira si tengo permiso para controlar Mail." }
        let lineas = r.split(separator: "\n").map(String.init)
        guard let n = lineas.first.flatMap({ Int($0) }), n > 0 else { return "No tienes correo sin leer." }
        return "Tienes \(n) \(n == 1 ? "correo" : "correos") sin leer. " + resumen(Array(lineas.dropFirst()))
    }

    /// "Tienda <no-reply@tienda.com>: RE: Pedido" se oye fatal: "de Tienda: Pedido".
    static func resumen(_ lineas: [String]) -> String {
        let dichos = lineas.compactMap { l -> String? in
            guard let r = l.range(of: ": ") else { return nil }
            var quien = String(l[..<r.lowerBound])
            if let arroba = quien.lastIndex(of: "@") {
                let partes = quien[quien.index(after: arroba)...].split(separator: ".")
                quien = partes.dropLast().last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? quien
            }
            let asunto = l[r.upperBound...].replacingOccurrences(of: #"^((re|rv|fw|fwd)\s*:\s*)+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
            return "de \(quien), \(asunto.isEmpty ? "sin asunto" : asunto)"
        }
        guard !dichos.isEmpty else { return "" }
        return (dichos.count == 1 ? "El último: " : "Los últimos: ") + dichos.joined(separator: "; ") + "."
    }
}

// MARK: - Noticias

/// Titulares por RSS, sin claves: RTVE para la portada y Google Noticias para un tema.
nonisolated enum Noticias {
    static func titulares(_ tema: String?, maximo: Int = 5) async -> [String] {
        var url = URL(string: "https://api2.rtve.es/rss/temas_noticias.xml")!
        if let tema {
            var c = URLComponents(string: "https://news.google.com/rss/search")!
            c.queryItems = [.init(name: "q", value: tema + " when:3d"), .init(name: "hl", value: "es"), .init(name: "gl", value: "ES"), .init(name: "ceid", value: "ES:es")]
            url = c.url!
        }
        guard let (datos, r) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              (r as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        let lector = Lector()
        let xml = XMLParser(data: datos)
        xml.delegate = lector
        xml.parse()
        return Array(lector.titulos.prefix(maximo))
    }

    static func decir(_ tema: String?) async -> String {
        let t = await titulares(tema, maximo: 4)
        guard !t.isEmpty else { return tema.map { "No encuentro noticias recientes sobre \($0)." } ?? "Ahora mismo no puedo leer las noticias." }
        return (tema.map { "Sobre \($0): " } ?? "Titulares de RTVE: ") + t.joined(separator: ". ") + "."
    }

    private final class Lector: NSObject, XMLParserDelegate {
        var titulos: [String] = []
        private var enItem = false, enTitulo = false, actual = ""
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if e == "item" { enItem = true }
            if e == "title", enItem { enTitulo = true; actual = "" }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if enTitulo { actual += s } }
        func parser(_ p: XMLParser, foundCDATA d: Data) { if enTitulo { actual += String(decoding: d, as: UTF8.self) } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "title", enTitulo {
                enTitulo = false
                let limpio = actual.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
                if !limpio.isEmpty { titulos.append(limpio) }
            }
            if e == "item" { enItem = false }
        }
    }
}

// MARK: - Rutas

enum Rutas {
    static func cuanto(hasta dicho: String, generico: Bool) async -> String? {
        let t = Apps.normalizar(dicho)
        let modo: (MKDirectionsTransportType, String) = Ordenes.es(t, "andando|a pie|caminando") ? (.walking, "andando")
            : Ordenes.es(t, "transporte|metro|autobus|tren") ? (.transit, "en transporte público") : (.automobile, "en coche")
        let destino = dicho.replacing(/(?i)\s*(andando|a pie|caminando|en coche|en transporte( público)?|en metro|en autobús|en tren)\s*/, with: "")
        // "¿Cuánto hay hasta el viernes?" no es una ruta.
        guard !destino.isEmpty, Fechas.entender(destino) == nil else { return nil }
        guard let aqui = Ubicacion.actual else { return "No sé dónde estás: dame permiso de Localización en Ajustes del Sistema." }
        let centro = CLLocationCoordinate2D(latitude: aqui.latitud, longitude: aqui.longitud)
        let b = MKLocalSearch.Request()
        b.naturalLanguageQuery = destino
        b.region = MKCoordinateRegion(center: centro, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        // "a la catedral", "al aeropuerto": el de aquí. "a Barcelona": donde esté.
        if generico { b.regionPriority = .required }
        guard let sitio = try? await MKLocalSearch(request: b).start().mapItems.first else { return "No encuentro \(destino) en el mapa." }
        let r = MKDirections.Request()
        r.source = MKMapItem(location: CLLocation(latitude: aqui.latitud, longitude: aqui.longitud), address: nil)
        r.destination = sitio
        r.transportType = modo.0
        do {
            let eta = try await MKDirections(request: r).calculateETA()
            let km = (eta.distance / 1000).formatted(.number.precision(.fractionLength(0...(eta.distance < 10_000 ? 1 : 0))).locale(.init(identifier: "es_ES")))
            return "Hasta \(sitio.name ?? destino) tardas más o menos \(Temporizadores.decir(Int((eta.expectedTravelTime / 60).rounded(.up)) * 60)) \(modo.1)"
                + (eta.distance > 0 ? ", son \(km) kilómetros." : ".")
        } catch {
            print("Rutas falló: \(error)")
            return "No he podido calcular la ruta \(modo.1) hasta \(sitio.name ?? destino)."
        }
    }
}
