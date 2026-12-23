//
//  Lectura.swift
//  Asistente
//
//  Prepara el texto para la voz neuronal. El modelo solo conoce letras y unos pocos signos: lo demás
//  (comillas, paréntesis, rayas, &…) lo pronuncia como sílabas inventadas ("«So Payaso»" sonaba
//  "vaso payaso, pepé"). Aquí se pasa a palabras lo que se lee y se quita lo que no.
//

import Foundation

nonisolated enum Lectura {
    static func preparar(_ texto: String) -> String {
        var t = texto.precomposedStringWithCanonicalMapping
        func cambiar(_ patron: String, _ opciones: NSRegularExpression.Options = [], _ cambio: ([String]) -> String) {
            let regex = try! NSRegularExpression(pattern: patron, options: opciones)
            let ns = t as NSString
            var salida = "", desde = 0
            for m in regex.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                salida += ns.substring(with: NSRange(location: desde, length: m.range.location - desde))
                salida += cambio((0 ..< m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) })
                desde = m.range.location + m.range.length
            }
            t = salida + ns.substring(from: desde)
        }
        func poner(_ patron: String, _ por: String, _ opciones: NSRegularExpression.Options = []) { cambiar(patron, opciones) { _ in por } }

        poner("[\u{200B}-\u{200D}\u{2060}\u{FEFF}]", "")
        poner("[\u{00A0}\u{202F}\u{2009}]", " ")

        // Abreviaturas.
        poner(#"\ba\. ?C\.(?=\s+\p{Ll}|,)|\ba\. ?C\b(?!\.)"#, "antes de Cristo")
        poner(#"\ba\. ?C\."#, "antes de Cristo.")
        poner(#"\bd\. ?C\.(?=\s+\p{Ll}|,)|\bd\. ?C\b(?!\.)"#, "después de Cristo")
        poner(#"\bd\. ?C\."#, "después de Cristo.")
        poner(#"\bEE\. ?UU\.?"#, "Estados Unidos")
        for (corta, larga) in [("Sr", "señor"), ("Sra", "señora"), ("Dr", "doctor"), ("Dra", "doctora"), ("Avda", "avenida"),
                               ("aprox", "aproximadamente"), ("núm", "número"), ("pág", "página"), ("tel", "teléfono")] {
            poner("\\b\(corta)\\.(?=\\s)", larga)
        }
        poner(#"\betc\.\s*$|\betc\.(?=\s+\p{Lu})"#, "etcétera.")
        poner(#"\betc\b\.?"#, "etcétera")
        poner(#"\bF\. ?C\.|\bFC\b"#, "Fútbol Club")
        poner(#"\bC\. ?F\.|\bCF\b"#, "Club de Fútbol")

        // Siglos y reyes: "siglo XX", "Felipe VI", "Alfonso XIII".
        cambiar(#"\b([Ss]iglos?) ([IVX]+)\b"#) { "\($0[1]) \(romano($0[2]).map(letras) ?? $0[2])" }
        cambiar(#"\b(siglos? [\p{Ll} ]+ (?:y|al|a|o)) ([IVX]+)\b"#, .caseInsensitive) { "\($0[1]) \(romano($0[2]).map(letras) ?? $0[2])" }
        cambiar(#"\b(\p{Lu}\p{Ll}+) ([IVX]+)\b"#) { g in
            guard let n = romano(g[2]) else { return g[0] }
            let ordinales = ["primero", "segundo", "tercero", "cuarto", "quinto", "sexto", "séptimo", "octavo", "noveno", "décimo"]
            guard n <= 10 else { return "\(g[1]) \(letras(n))" }
            let femenino = g[1].hasSuffix("a") || g[1] == "Isabel"
            return "\(g[1]) \(femenino ? String(ordinales[n - 1].dropLast()) + "a" : ordinales[n - 1])"
        }

        // Fechas, horas y marcadores.
        let meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
        cambiar(#"\b(\d{1,2})/(\d{1,2})/(\d{4})\b"#) { g in
            guard let m = Int(g[2]), (1...12).contains(m) else { return g[0] }
            return "\(g[1]) de \(meses[m - 1]) de \(g[3])"
        }
        cambiar(#"\b(\d{1,2}):(\d{2})\b(?: ?h\b)?"#) { $0[2] == "00" ? "\(letras($0[1])) en punto" : "\(letras($0[1])) y \(letras($0[2]))" }
        cambiar(#"\b(\d{4})[-–/](\d{2})\b(?![-–/]?\d)"#) { "\(letras($0[1])) \(letras($0[2]))" }     // temporada 2025-26
        cambiar(#"\b(\d+) ?[-–] ?(\d+)\b"#) { "\(letras($0[1])) a \(letras($0[2]))" }                 // 2-1, 1936-1939
        cambiar(#"(?<![\p{L}\p{N}])[-−](\d)"#) { "menos \($0[1])" }

        // Cifras con sus unidades.
        cambiar(#"\b\d{1,3}(?:[. ]\d{3})+(?!\d)"#) { $0[0].filter(\.isNumber) }                      // 1.500, 42 163
        cambiar(#"\b(\d+),(\d{2}) ?€"#) { $0[2] == "00" ? "\($0[1]) euros" : "\($0[1]) euros con \(letras($0[2]))" }
        for (signo, palabra) in [("%", "por ciento"), ("°C|ºC|° ?C|º ?C|°", "grados"), ("€", "euros"), (#"\$"#, "dólares"),
                                 (#"km/h\b"#, "kilómetros por hora"), (#"km²|km2\b"#, "kilómetros cuadrados"), (#"m²|m2\b"#, "metros cuadrados"),
                                 (#"km\b"#, "kilómetros"), (#"cm\b"#, "centímetros"), (#"mm\b"#, "milímetros"), (#"m\b"#, "metros"),
                                 (#"kg\b"#, "kilos"), (#"g\b"#, "gramos"), (#"min\b"#, "minutos"), (#"h\b"#, "horas"),
                                 (#"GB\b"#, "gigas"), (#"MB\b"#, "megas"), (#"TB\b"#, "teras")] {
            cambiar("(\\d) ?(?:\(signo))") { "\($0[1]) \(palabra)" }
        }
        cambiar(#"\b(\d+)\.?º"#) { ["1": "primero", "2": "segundo", "3": "tercero", "4": "cuarto", "5": "quinto"][$0[1]] ?? letras($0[1]) }
        cambiar(#"\b(\d+)\.?ª"#) { ["1": "primera", "2": "segunda", "3": "tercera", "4": "cuarta", "5": "quinta"][$0[1]] ?? letras($0[1]) }
        cambiar(#"\b(\d+)[.,](0*)(\d+)\b"#) { g in
            "\(letras(g[1])) coma \(String(repeating: "cero ", count: g[2].count))\(letras(g[3]))"
        }
        cambiar(#"\d+"#) { " \(letras($0[0])) " }
        // "veintiún grados", "un euro", "la una".
        let masculinos = "(grados?|euros?|dólares|kilómetros?|metros?|centímetros?|milímetros?|kilos?|gramos?|gigas?|megas?|teras?|minutos?|segundos?|días?|años?|meses|mes|puntos?|goles?|habitantes|correos?|eventos?|mil)\\b"
        poner("veintiuno(?=\\s+\(masculinos))", "veintiún")
        poner("\\buno(?=\\s+\(masculinos))", "un")
        cambiar(#"(?<!y )\bun\s+(grado|euro|kilómetro|metro|centímetro|milímetro|kilo|gramo|giga|mega|tera|minuto)s\b"#) { "un \($0[1])" }
        poner(#"\b(la|las)\s+uno\b"#, "la una")
        poner(#"\blas\s+veintiuno\b"#, "las veintiuna")

        // Signos: los que son palabra, los que son pausa y los que sobran.
        poner(#"\s*&\s*"#, " y ")
        poner(#"\s*\+\s*"#, " más ")
        poner(#"\s*=\s*"#, " igual a ")
        poner(#"\s*@\s*"#, " arroba ")
        poner(#"(?<=\p{L})\s*/\s*(?=\p{L})"#, ", ")
        poner(#"…|\.{2,}"#, ", ")
        poner(#"\s+[-–—―]+\s*|[–—―]+"#, ", ")
        poner(#"\s*[(\[{]\s*"#, ", ")
        poner(#"\s*[)\]}]\s*"#, ", ")
        poner("[’‘]", "'")

        // Red de seguridad: ni un signo que el modelo no conozca, y las letras de fuera, sin su tilde.
        t = String(t.flatMap { c -> [Character] in
            if "áéíóúüñÁÉÍÓÚÜÑ .,;:?!'-".contains(c) || c.isASCII && c.isLetter { return [c] }
            if c.isWhitespace { return ["\n" == c ? "\n" : " "] }
            if c.isLetter { return String(c).folding(options: .diacriticInsensitive, locale: nil).filter { $0.isASCII && $0.isLetter }.map { $0 } }
            return []
        })

        // Lo que haya quedado mal junto: ", ." → "."
        poner(#"[ \t]+"#, " ")
        cambiar(#" +([.,;:?!])"#) { $0[1] }
        cambiar(#"([.,;:?!])(?: ?,)+"#) { $0[1] }
        cambiar(#", ?([.;:?!])"#) { $0[1] }
        poner(#"^[ ,;:.]+"#, "")
        poner(#"[ ,;:]+$"#, "")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func letras(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.numberStyle = .spellOut
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    private static func letras(_ s: String) -> String { Int(s).map(letras) ?? s }

    private static func romano(_ s: String) -> Int? {
        let valores: [Character: Int] = ["I": 1, "V": 5, "X": 10]
        let v = s.compactMap { valores[$0] }
        guard v.count == s.count, !v.isEmpty else { return nil }
        let n = v.indices.reduce(0) { $0 + ($1 + 1 < v.count && v[$1] < v[$1 + 1] ? -v[$1] : v[$1]) }
        return (1...39).contains(n) ? n : nil
    }
}
