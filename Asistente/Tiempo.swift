//
//  Tiempo.swift
//  Asistente
//
//  El tiempo que hace y hará, con Open-Meteo (gratis y sin clave).
//  Solo se le manda el nombre de la ciudad y sus coordenadas.
//

import AppKit
import FoundationModels

nonisolated struct ConsultarTiempo: Tool {
    let name = "consultarTiempo"
    let description = "Dice el tiempo que hace ahora y la previsión de un día: temperatura, lluvia, nubes, viento. Úsala para cualquier pregunta sobre el tiempo, el frío, el calor o si va a llover."

    @Generable nonisolated struct Arguments {
        @Guide(description: "Ciudad, solo si el usuario la ha dicho. Vacío si no la ha dicho")
        let ciudad: String?
        @Guide(description: "Qué día, con las palabras del usuario: hoy, mañana, pasado mañana, viernes, 28 de diciembre. No lo conviertas a fecha")
        let cuando: String
    }

    @concurrent func call(arguments a: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(a)") { return alto }
        // Como en los viajes: el modelo se inventa ciudades, solo vale la que se haya dicho.
        let dicha = a.ciudad.flatMap { c in
            let limpia = Apps.normalizar(c)
            return !limpia.isEmpty && Viajes.loDicho.contains { Apps.normalizar($0).contains(limpia) } ? c : nil
        }
        let dia = Fechas.entender(a.cuando) ?? Date()
        // Sin ciudad dicha, donde esté el Mac; si no se sabe, la habitual del menú.
        if dicha == nil, let aqui = await Ubicacion.actual {
            do {
                return try await Tiempo.prevision(en: aqui, dia: dia)
            } catch {
                print("Open-Meteo falló: \(error)")
                return "Ahora mismo no puedo consultar el tiempo. Díselo así, sin inventar datos."
            }
        }
        guard let ciudad = await Tiempo.elegir(dicha) else {
            return "No sé la ciudad. Pregúntale al usuario en una frase de qué ciudad quiere saber el tiempo."
        }
        do {
            return try await Tiempo.prevision(ciudad, dia: dia)
        } catch {
            print("Open-Meteo falló: \(error)")
            return "Ahora mismo no puedo consultar el tiempo. Díselo así, sin inventar datos."
        }
    }
}

nonisolated enum Tiempo {
    private static let claveCiudad = "ciudadDelTiempo"

    @MainActor static var ciudadHabitual: String? {
        get { UserDefaults.standard.string(forKey: claveCiudad) }
        set { UserDefaults.standard.set(newValue, forKey: claveCiudad) }
    }
    /// Acabamos de preguntar "¿de qué ciudad?": lo que conteste se queda como habitual.
    @MainActor private static var preguntada = false

    /// A veces el modelo pregunta la ciudad por su cuenta, sin pasar por la herramienta.
    @MainActor static func apuntarSiPregunta(_ respuesta: String) {
        if respuesta.contains("?"), Apps.normalizar(respuesta).contains("ciudad") { preguntada = true }
    }

    @MainActor static func elegir(_ dicha: String?) -> String? {
        if let dicha {
            if preguntada && ciudadHabitual == nil { ciudadHabitual = dicha }
            preguntada = false
            return dicha
        }
        preguntada = ciudadHabitual == nil
        return ciudadHabitual
    }

    // MARK: Open-Meteo

    private struct Lugares: Decodable {
        struct Lugar: Decodable {
            let name: String, latitude: Double, longitude: Double
            let country_code: String?, population: Int?
        }
        let results: [Lugar]?
    }

    private struct Prevision: Decodable {
        struct Ahora: Decodable { let temperature_2m: Double, weather_code: Int }
        struct Dias: Decodable {
            let time: [String], weather_code: [Int?]
            let temperature_2m_max: [Double?], temperature_2m_min: [Double?]
            let precipitation_probability_max: [Double?], wind_speed_10m_max: [Double?]
        }
        struct Horas: Decodable { let time: [String], precipitation_probability: [Double?] }
        let timezone: String, current: Ahora, daily: Dias, hourly: Horas
    }

    static func prevision(_ ciudad: String, dia: Date) async throws -> String {
        let lugares: Lugares = try await pedir("https://geocoding-api.open-meteo.com/v1/search", [
            "name": ciudad, "count": "5", "language": "es",
        ])
        // "Santiago" o "Cartagena": antes la española, si no es una aldea.
        guard let lugar = lugares.results?.first(where: { $0.country_code == "ES" && ($0.population ?? 0) > 10_000 })
                ?? lugares.results?.first
        else { return "No encuentro ninguna ciudad llamada \(ciudad)." }
        return try await prevision(en: Lugar(ciudad: lugar.name, latitud: lugar.latitude, longitud: lugar.longitude), dia: dia)
    }

    static func prevision(en lugar: Lugar, dia: Date) async throws -> String {
        let p: Prevision = try await pedir("https://api.open-meteo.com/v1/forecast", [
            // Dos decimales (≈1 km): sobra para el tiempo y no se manda la posición exacta.
            "latitude": String(format: "%.2f", lugar.latitud), "longitude": String(format: "%.2f", lugar.longitud),
            "current": "temperature_2m,weather_code",
            "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,wind_speed_10m_max",
            "hourly": "precipitation_probability", "timezone": "auto", "forecast_days": "16",
        ])
        let c = Calendar.current.dateComponents([.year, .month, .day], from: dia)
        let clave = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        guard let i = p.daily.time.firstIndex(of: clave),
              let maxima = p.daily.temperature_2m_max[i], let minima = p.daily.temperature_2m_min[i]
        else { return "Solo hay previsión para los próximos quince días." }

        let cuando = switch i {
        case 0: "Hoy"
        case 1: "Mañana"
        case 2: "Pasado mañana"
        default: "El " + Fechas.decir(dia, hora: false).replacingOccurrences(of: ",", with: "")
        }
        var frases = ["\(cuando) en \(lugar.ciudad) habrá \(cielo(p.daily.weather_code[i])), con "
            + "máxima de \(grados(maxima)) y mínima de \(grados(minima))"]
        let lluvia = p.daily.precipitation_probability_max[i] ?? 0
        // A veces el cielo del día es "lluvia" con probabilidad mínima: entonces se dice el porcentaje.
        let mojado = (51...99).contains(p.daily.weather_code[i] ?? 0)
        if lluvia < 15 && !mojado {
            frases.append("No se espera lluvia")
        } else {
            let horas = zip(p.hourly.time, p.hourly.precipitation_probability).filter { $0.0.hasPrefix(clave) }
            let peor = horas.max { ($0.1 ?? 0) < ($1.1 ?? 0) }?.0.suffix(5).prefix(2)
            frases.append("Probabilidad de lluvia del \(Int(lluvia)) %"
                + (peor.flatMap { Int($0) }.map { ", sobre todo hacia las \($0) horas" } ?? ""))
        }
        if let viento = p.daily.wind_speed_10m_max[i], viento >= 35 {
            frases.append("Viento de hasta \(Int(viento.rounded())) kilómetros por hora")
        }
        if i == 0 { frases.append("Ahora mismo hay \(grados(p.current.temperature_2m)) y \(cielo(p.current.weather_code))") }
        return frases.joined(separator: ". ") + "."
    }

    private static func pedir<T: Decodable>(_ base: String, _ parametros: [String: String]) async throws -> T {
        var c = URLComponents(string: base)!
        c.queryItems = parametros.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (datos, respuesta) = try await URLSession.shared.data(for: URLRequest(url: c.url!, timeoutInterval: 8))
        guard (respuesta as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: datos)
    }

    private static func grados(_ t: Double) -> String {
        let n = Int(t.rounded())
        return n < 0 ? "\(-n) bajo cero" : "\(n) \(n == 1 ? "grado" : "grados")"
    }

    /// Códigos WMO.
    private static func cielo(_ codigo: Int?) -> String {
        switch codigo ?? -1 {
        case 0: "cielo despejado"
        case 1: "cielo casi despejado"
        case 2: "nubes y claros"
        case 3: "cielo nublado"
        case 45, 48: "niebla"
        case 51...57: "llovizna"
        case 61...67: "lluvia"
        case 71...77, 85, 86: "nieve"
        case 80...82: "chubascos"
        case 95...99: "tormenta"
        default: "cielo variable"
        }
    }

    // MARK: Contestar sin modelo

    /// Lo último que se preguntó del tiempo, para entender "¿y mañana?" o "¿y en Madrid?".
    @MainActor private static var ultima: (hora: Date, cuando: String, ciudad: String?)?
    /// Hemos preguntado la ciudad: lo siguiente que diga lo es. Guarda el día que quería.
    @MainActor private static var faltaCiudad: String?

    /// Respuesta a una pregunta sobre el tiempo; nil si no lo es (y contesta el modelo).
    /// Va sin modelo porque el de Apple, teniendo día y ciudad, a veces volvía a preguntar la ciudad en bucle.
    @MainActor static func contestar(_ pregunta: String) async -> String? {
        let t = Apps.normalizar(pregunta)
        var cuando = pregunta
        var ciudad = ciudadDicha(pregunta)

        if let pendiente = faltaCiudad {
            faltaCiudad = nil
            if !esDelTiempo(t), t.split(separator: " ").count <= 5 {
                ciudad = ciudad ?? pregunta.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                    .replacing(/^(?:[Ee]n|[Dd]e)\s+/, with: "")
                let respuesta = await redactar(cuando: pendiente, ciudad: ciudad, pregunta: t)
                // Solo se recuerda si existe (y no por un fallo de conexión).
                if ciudadHabitual == nil, respuesta.contains("grado") { ciudadHabitual = ciudad }
                return respuesta
            }
        }
        if !esDelTiempo(t) {
            guard let anterior = ultima, Date().timeIntervalSince(anterior.hora) < 120,
                  t.hasPrefix("y "), t.split(separator: " ").count <= 7, !pideOtraCosa(t),
                  ciudad != nil || Fechas.entender(pregunta) != nil
            else { ultima = nil; return nil }
            if Fechas.entender(pregunta) == nil { cuando = anterior.cuando }
            ciudad = ciudad ?? anterior.ciudad
        }
        return await redactar(cuando: cuando, ciudad: ciudad, pregunta: t)
    }

    @MainActor private static func redactar(cuando: String, ciudad: String?, pregunta t: String) async -> String {
        let dia = Fechas.entender(cuando) ?? Date()
        let c = Apps.normalizar(cuando)
        var dias = [dia]
        if c.contains("fin de semana") || c.contains("finde"),
           let domingo = Calendar.current.date(byAdding: .day, value: 1, to: dia) { dias.append(domingo) }
        ultima = (Date(), cuando, ciudad)
        do {
            var partes: [String] = []
            for d in dias {
                if let ciudad {
                    partes.append(try await prevision(ciudad, dia: d))
                } else if let aqui = Ubicacion.actual {
                    partes.append(try await prevision(en: aqui, dia: d))
                } else if let habitual = ciudadHabitual {
                    partes.append(try await prevision(habitual, dia: d))
                } else {
                    faltaCiudad = cuando
                    return "No sé dónde estás. ¿De qué ciudad quieres saber el tiempo?"
                }
            }
            let texto = partes.joined(separator: " ")
            // "¿Va a llover?" se contesta primero con sí o no.
            guard dias.count == 1, ["llov", "lluev", "lluvia", "paraguas"].contains(where: { t.contains($0) }) else { return texto }
            if texto.contains("No se espera lluvia") {
                return "No. " + texto
            }
            let regex = /lluvia del (\d+) %/
            guard let n = texto.firstMatch(of: regex).flatMap({ Int($0.1) }) else { return texto }
            return (n >= 50 ? "Sí, es probable. " : "Puede que algo. ") + texto
        } catch {
            print("Open-Meteo falló: \(error)")
            return "Ahora mismo no puedo consultar el tiempo."
        }
    }

    /// Encargos que mencionan el tiempo sin preguntar por él ("recuérdame coger el paraguas").
    private static func pideOtraCosa(_ t: String) -> Bool {
        ["recuerda", "recordatorio", "mensaje", "whatsapp", "dile", "envia", "manda", "evento", "apunta",
         "abre", "brave", "explica", "por que", "cancion", "musica", "temporizador", "agenda", "calendario",
         "restaurante", "cerca", "busca"].contains { t.contains($0) }
    }

    static func esDelTiempo(_ t: String) -> Bool {
        guard !pideOtraCosa(t) else { return false }
        let patrones = [
            #"\bque tiempo (va|van|hace|hara|hay|habra|tenemos|tendremos|tendre|nos|dan)\b"#,
            #"\b(como|cual) (esta|estara|va a estar|es|sera) el (tiempo|clima)\b"#,
            #"^(dime |sabes )?(el tiempo|la prevision|el pronostico)\b(?! (que|libre|falta|perdido))"#,
            #"^(y )?que (hace|hara|va a hacer) (hoy|manana|pasado manana|esta (tarde|noche)|este (finde|fin de semana)|el (lunes|martes|miercoles|jueves|viernes|sabado|domingo))$"#,
            #"\b(llover|llovera|llueve|lloviendo|nevar|nevara|nieva)\b"#,
            #"\b(hay|habra) (lluvia|tormenta|niebla|nieve)\b"#,
            #"\b(que temperatura|cuantos grados) (hace|hara|hay|habra|va a|van a|tenemos)\b"#,
            #"\b(hace|hara|va a hacer) (mucho |mucha |algo de )?(frio|calor|viento|sol|buen tiempo|mal tiempo)\b"#,
            #"\b(necesito|necesitare|hace falta|cojo|llevo|me llevo|llevar|llevarme|coger) (el |un |la |una )?(paraguas|abrigo|chaqueta)\b"#,
        ]
        return patrones.contains { t.range(of: $0, options: .regularExpression) != nil }
    }

    /// La ciudad de "en Londres" o "de Las Palmas": el transcriptor pone mayúscula a los nombres propios.
    static func ciudadDicha(_ pregunta: String) -> String? {
        let regex = /\b(?:[Ee]n|[Dd]e|[Pp]or|[Pp]ara)\s+((?:(?:El|La|Los|Las|San|Santa)\s+)?\p{Lu}[\p{L}'’\-]+(?:\s+(?:(?:de|del|la|las|los|el)\s+)*\p{Lu}[\p{L}'’\-]+)*)/
        let noSon = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre",
                     "noviembre", "diciembre", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo",
                     "navidad", "nochebuena", "nochevieja", "reyes"]
        return pregunta.matches(of: regex).map { String($0.1) }.first { !noSon.contains(Apps.normalizar($0)) }
    }

    // MARK: Menú

    @MainActor static func pedirCiudad() {
        let aviso = NSAlert()
        aviso.messageText = "Ciudad para el tiempo"
        aviso.informativeText = "La que se usa si no puedo saber dónde estás."
        let campo = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        campo.stringValue = ciudadHabitual ?? ""
        aviso.accessoryView = campo
        aviso.addButton(withTitle: "Guardar")
        aviso.addButton(withTitle: "Cancelar")
        NSApp.activate()
        aviso.window.initialFirstResponder = campo
        guard aviso.runModal() == .alertFirstButtonReturn else { return }
        let ciudad = campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        ciudadHabitual = ciudad.isEmpty ? nil : ciudad
    }
}
