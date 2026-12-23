//
//  Calculos.swift
//  Asistente
//
//  Lo que tiene una única respuesta exacta no se le pregunta a un modelo: cuentas, cambios de
//  unidades, la hora en otra ciudad y los días que faltan para una fecha.
//

import Foundation

nonisolated enum Calculos {
    static func intentar(_ pregunta: String, hoy: Date = Date()) -> String? {
        let t = pregunta.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ¿?¡!.,;:"))
        return horaEn(t, dicho: pregunta, ahora: hoy) ?? diasPara(t, hoy: hoy) ?? unidades(t) ?? cuenta(t)
    }

    // MARK: Cuentas

    static func cuenta(_ t: String) -> String? {
        guard var e = Ordenes.captura(#"^(?:y )?(?:cuanto (?:es|son|da|hace|vale|seria)|calcula(?:me)?|dime cuanto (?:es|son))\s+(.+)$"#, en: t) else { return nil }
        if e.hasPrefix("el ") { e.removeFirst(3) }
        func cambia(_ patron: String, _ por: String) { e = e.replacingOccurrences(of: patron, with: por, options: .regularExpression) }
        for (n, palabra) in ["cero", "uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once", "doce", "trece",
                             "catorce", "quince", "dieciseis", "diecisiete", "dieciocho", "diecinueve", "veinte"].enumerated() { cambia("\\b\(palabra)\\b", "\(n)") }
        for (palabra, n) in ["treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90, "cien": 100, "mil": 1000] { cambia("\\b\(palabra)\\b", "\(n)") }
        cambia(#"(\d)\.(?=\d{3}\b)"#, "$1")
        cambia(#"(\d),(?=\d)"#, "$1.")
        cambia(#"(\d+(?:\.\d+)?)\s*(?:%|por ciento) de"#, "$1 / 100 *")
        cambia(#"(?:la )?raiz cuadrada de (\d+(?:\.\d+)?)"#, "$1 ^ 0.5")
        for (palabra, signo) in [("multiplicado por|por|x|×", "*"), ("dividido (?:entre|por)|entre|÷", "/"), ("mas", "+"), ("menos|−", "-"),
                                 ("elevado a(?: la)?", "^"), ("al cuadrado", "^ 2"), ("al cubo", "^ 3")] {
            // "dividido por" antes que "por".
            if signo == "*" { cambia(#"(?<=\s)dividido por(?=\s)"#, "/") }
            cambia("(?<=[\\s\\d)])(?:\(palabra))(?=[\\s\\d(]|$)", " \(signo) ")
        }
        guard Ordenes.es(e, #"^[\d\s.+\-*/^()]+$"#), Ordenes.es(e, #"\d\s*[+\-*/^]"#) else { return nil }
        var lector = Lector(e.filter { !$0.isWhitespace })
        guard let r = lector.suma(), lector.acabado else { return nil }
        guard r.isFinite else { return "No se puede dividir entre cero." }
        return (exacto(r) ? "Son " : "Son aproximadamente ") + decir(r) + "."
    }

    private struct Lector {
        let c: [Character]
        var i = 0
        init(_ s: String) { c = Array(s) }
        var acabado: Bool { i == c.count }
        mutating func come(_ x: Character) -> Bool { if i < c.count, c[i] == x { i += 1; return true }; return false }
        mutating func suma() -> Double? {
            guard var a = producto() else { return nil }
            while true {
                if come("+") { guard let b = producto() else { return nil }; a += b }
                else if come("-") { guard let b = producto() else { return nil }; a -= b }
                else { return a }
            }
        }
        mutating func producto() -> Double? {
            guard var a = potencia() else { return nil }
            while true {
                if come("*") { guard let b = potencia() else { return nil }; a *= b }
                else if come("/") { guard let b = potencia() else { return nil }; a /= b }
                else { return a }
            }
        }
        mutating func potencia() -> Double? {
            guard let a = numero() else { return nil }
            guard come("^") else { return a }
            return potencia().map { pow(a, $0) }
        }
        mutating func numero() -> Double? {
            if come("-") { return numero().map { -$0 } }
            if come("(") { guard let r = suma(), come(")") else { return nil }; return r }
            let desde = i
            while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
            return Double(String(c[desde ..< i]))
        }
    }

    private static func exacto(_ n: Double) -> Bool { abs(n * 100 - (n * 100).rounded()) < 1e-6 }
    private static func decir(_ n: Double) -> String {
        n.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "es_ES")))
    }

    // MARK: Unidades

    private static let medidas: [(patron: String, nombre: String, unidad: Dimension)] = [
        ("kilometros?|km", "kilómetros", UnitLength.kilometers), ("metros?|m", "metros", UnitLength.meters), ("centimetros?|cm", "centímetros", UnitLength.centimeters),
        ("milimetros?|mm", "milímetros", UnitLength.millimeters), ("millas?", "millas", UnitLength.miles), ("pies|pie", "pies", UnitLength.feet),
        ("pulgadas?", "pulgadas", UnitLength.inches), ("yardas?", "yardas", UnitLength.yards),
        ("kilos?|kilogramos?|kg", "kilos", UnitMass.kilograms), ("gramos?|g", "gramos", UnitMass.grams), ("libras?", "libras", UnitMass.pounds),
        ("onzas?", "onzas", UnitMass.ounces), ("toneladas?", "toneladas", UnitMass.metricTons),
        ("litros?|l", "litros", UnitVolume.liters), ("mililitros?|ml", "mililitros", UnitVolume.milliliters), ("galones|galon", "galones", UnitVolume.gallons),
        ("(?:grados )?(?:centigrados|celsius)", "grados", UnitTemperature.celsius), ("(?:grados )?fahrenheit", "grados Fahrenheit", UnitTemperature.fahrenheit),
        ("horas?", "horas", UnitDuration.hours), ("minutos?", "minutos", UnitDuration.minutes), ("segundos?", "segundos", UnitDuration.seconds),
    ]

    static func unidades(_ t: String) -> String? {
        let u = "(" + medidas.map { "(?:\($0.patron))" }.joined(separator: "|") + ")", n = #"(\d+(?:[.,]\d+)*|un|una)"#
        func grupos(_ patron: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: patron), let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
            return (1 ..< m.numberOfRanges).compactMap { Range(m.range(at: $0), in: t).map { String(t[$0]) } }
        }
        var numero = "", de = "", a = ""
        if let g = grupos("^(?:y )?(?:cuantos|cuantas) \(u) (?:son|es|hay en|tienen?|equivalen? a) \(n) \(u)$") { (a, numero, de) = (g[0], g[1], g[2]) }
        else if let g = grupos("^(?:y )?(?:cuanto (?:es|son)|pasa|convierte|cambia)?\\s*\(n) \(u) (?:en|a) \(u)$") { (numero, de, a) = (g[0], g[1], g[2]) }
        else { return nil }
        func medida(_ s: String) -> (patron: String, nombre: String, unidad: Dimension)? { medidas.first { Ordenes.es(s, "^(?:\($0.patron))$") } }
        guard let x = medida(de), let y = medida(a), type(of: x.unidad) == type(of: y.unidad) else { return nil }
        let limpio = numero.replacingOccurrences(of: #"\.(?=\d{3}\b)"#, with: "", options: .regularExpression).replacingOccurrences(of: ",", with: ".")
        guard let v = numero.hasPrefix("un") ? 1 : Double(limpio) else { return nil }
        let r = Measurement(value: v, unit: x.unidad).converted(to: y.unidad).value
        return "\(v == 1 ? "Es" : "Son") \(exacto(r) ? "" : "unos ")\(decir(r)) \(y.nombre)."
    }

    // MARK: La hora en otro sitio

    static func horaEn(_ t: String, dicho: String, ahora: Date) -> String? {
        guard var sitio = Ordenes.captura(#"^(?:y )?(?:dime )?(?:que hora (?:es|sera|tienen)|la hora)(?: ahora)?(?: mismo)? en (.+)$"#, en: t) else { return nil }
        sitio = sitio.replacingOccurrences(of: " (ahora|ahora mismo)$", with: "", options: .regularExpression)
        func plano(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        // Las que no coinciden con la ciudad de su zona horaria.
        let otras = ["estados unidos": "America/New_York", "washington": "America/New_York", "miami": "America/New_York", "boston": "America/New_York",
                     "california": "America/Los_Angeles", "san francisco": "America/Los_Angeles", "las vegas": "America/Los_Angeles", "texas": "America/Chicago",
                     "china": "Asia/Shanghai", "pekin": "Asia/Shanghai", "inglaterra": "Europe/London", "mexico": "America/Mexico_City", "argentina": "America/Argentina/Buenos_Aires",
                     "chile": "America/Santiago", "brasil": "America/Sao_Paulo", "rio de janeiro": "America/Sao_Paulo", "rusia": "Europe/Moscow", "australia": "Australia/Sydney",
                     "india": "Asia/Kolkata", "nueva delhi": "Asia/Kolkata", "bombay": "Asia/Kolkata", "barcelona": "Europe/Madrid", "valencia": "Europe/Madrid", "espana": "Europe/Madrid"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        var zona = otras[sitio].flatMap { TimeZone(identifier: $0) }
        if zona == nil {
            for formato in ["VVV", "VVVV"] where zona == nil { // la ciudad; si no, el país
                f.dateFormat = formato
                zona = TimeZone.knownTimeZoneIdentifiers.lazy.compactMap { TimeZone(identifier: $0) }.first {
                    f.timeZone = $0
                    return plano(f.string(from: ahora)).replacingOccurrences(of: "hora de ", with: "") == sitio
                }
            }
        }
        guard let zona else { return nil }
        f.timeZone = zona
        f.dateFormat = "H:mm"
        let hora = f.string(from: ahora)
        f.dateFormat = "EEEE"
        let suDia = f.string(from: ahora)
        f.timeZone = .current
        let otroDia = suDia == f.string(from: ahora) ? "" : " del \(suDia)"
        // Con las tildes de como lo ha dicho.
        let conTildes = Ordenes.captura(#"\ben (.+?)(?: ahora| ahora mismo)?[?.! ]*$"#, en: dicho) ?? sitio
        let nombre = conTildes.split(separator: " ").map { ["de", "del", "la", "los"].contains($0) ? String($0) : $0.capitalized }.joined(separator: " ")
        return "En \(nombre) \(hora.hasPrefix("1:") ? "es la" : "son las") \(hora)\(otroDia)."
    }

    // MARK: Días que faltan

    static func diasPara(_ t: String, hoy: Date) -> String? {
        guard let que = Ordenes.captura(#"^(?:y )?(?:cuantos dias|cuanto(?: tiempo)?) (?:faltan?|quedan?) (?:para|hasta) (.+)$"#, en: t) else { return nil }
        let fiestas: [(String, Int, Int, String)] = [("nochebuena", 24, 12, "Nochebuena"), ("navidad(es)?", 25, 12, "Navidad"), ("nochevieja|fin de ano", 31, 12, "Nochevieja"),
                                                     ("ano nuevo", 1, 1, "Año Nuevo"), ("(los )?reyes( magos)?", 6, 1, "Reyes"), ("san valentin", 14, 2, "San Valentín"),
                                                     ("halloween", 31, 10, "Halloween"), ("(las )?fallas", 15, 3, "las Fallas"), ("(el )?verano", 21, 6, "el verano")]
        let cal = Calendar.current, inicio = cal.startOfDay(for: hoy)
        var fecha: Date?, nombre = ""
        if let f = fiestas.first(where: { Ordenes.es(que, "^(?:\($0.0))$") }) {
            fecha = cal.nextDate(after: inicio.addingTimeInterval(-1), matching: DateComponents(month: f.2, day: f.1), matchingPolicy: .nextTime)
            nombre = f.3
        } else if Ordenes.es(que, #"^(el )?(\d{1,2} de [a-z]+|(proximo )?(lunes|martes|miercoles|jueves|viernes|sabado|domingo))$"#), let d = Fechas.entender(que, hoy: hoy) {
            fecha = d
            nombre = "el \(Fechas.decir(d, hora: false))"
        }
        guard let fecha else { return nil }
        let n = cal.dateComponents([.day], from: inicio, to: fecha).day ?? 0
        return n == 0 ? "¡Es hoy!" : n == 1 ? "Falta un día: es mañana." : "Faltan \(n) días para \(nombre)."
    }
}
