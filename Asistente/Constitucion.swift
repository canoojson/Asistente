//
//  Constitucion.swift
//  Asistente
//
//  El texto literal de la Constitución española (Wikisource), por artículos: «¿qué artículo habla
//  de la vivienda digna?» no se puede dejar a lo que un modelo recuerde ni a un resumen.
//

import Foundation

nonisolated enum Constitucion {
    @MainActor private static var guardados: [Int: String] = [:]

    static func laNombra(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta)
        return Ordenes.es(t, #"\bconstitucion\b"#)
            && !Ordenes.es(t, #"\b(1[89]\d\d|cadiz|republica|american\w*|estados unidos|frances\w*|francia|italian\w*|aleman\w*|mexic\w*|argentin\w*|portugues\w*|chilen\w*|colombian\w*|peruan\w*|europea|venezolan\w*|cuban\w*)\b"#
                .replacingOccurrences(of: #"1[89]\d\d"#, with: #"1[89](?!78)\d\d"#))
    }

    /// Los artículos que vienen al caso, tal cual; vacío si no se pregunta por ella.
    static func articulos(_ pregunta: String) async -> [String] {
        guard laNombra(pregunta) else { return [] }
        let t = Apps.normalizar(pregunta)
        guard Ordenes.es(t, #"\barticulos?\b|\b(dice|habla|recoge|garantiza|derechos?|reconoce|establece)\b"#) else { return [] }
        let todos = await cargar()
        if Ordenes.es(t, "cuantos articulos") {
            // Solo si están todos, del primero al último.
            guard let ultimo = todos.keys.max(), ultimo == todos.count, todos.count > 100 else { return [] }
            return ["La Constitución española de 1978 tiene \(ultimo) artículos, contados en su texto oficial, sin las disposiciones."]
        }
        if let n = Ordenes.captura(#"art[ií]culo (\d+)"#, en: pregunta).flatMap({ Int($0) }) {
            return todos[n].map { ["Constitución española, artículo \(n): \($0.prefix(1500))"] } ?? []
        }
        return buscar(pregunta, en: todos)
    }

    static func buscar(_ pregunta: String, en todos: [Int: String]) -> [String] {
        let fuera = #"^(artic|const|españ|espan|habla|recog|dice|trata|cual|que|estab|garan|recon|menci|derec|numer|sobre|refie|ante$)"#
        let raices = Set(Texto.palabras(Saber.consulta(pregunta)).map { String($0.prefix(5)) }).filter { !Ordenes.es($0, fuera) }
        guard !raices.isEmpty else { return [] }
        let planos = todos.mapValues { Apps.normalizar($0) }
        // Cuanto más rara la palabra, más pesa: "digna" dice más que "públicos".
        let pesos = raices.map { r in (r, log(Double(planos.count + 1) / Double(planos.values.filter { $0.contains(r) }.count + 1))) }
        return planos.map { n, texto -> (Int, Double) in
            // El que trata de ello lo dice al empezar ("Todos tienen el derecho a la educación") y lo repite.
            let principio = texto.prefix(130)
            let puntos = pesos.reduce(0.0) { suma, p in
                let veces = texto.components(separatedBy: p.0).count - 1
                return suma + (veces == 0 ? 0 : p.1 * (1 + 0.15 * Double(min(veces, 4)) + (principio.contains(p.0) ? 0.8 : 0)))
            }
            return (n, puntos - Double(texto.count) / 20_000)
        }
        .filter { $0.1 > 0.5 }.sorted { $0.1 > $1.1 }.prefix(3)
        .map { "Constitución española, artículo \($0.0): \(todos[$0.0]!.prefix(700))" }
    }

    static func partir(_ texto: String) -> [Int: String] {
        var r: [Int: String] = [:]
        let marcas = texto.matches(of: /(?m)^\s*Artículo (\d+)\.?/)
        for (i, m) in marcas.enumerated() {
            guard let n = Int(m.1) else { continue }
            let fin = i + 1 < marcas.count ? marcas[i + 1].range.lowerBound : texto.endIndex
            r[n] = texto[m.range.upperBound ..< fin].replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        return r
    }

    private static func cargar() async -> [Int: String] {
        let ya = await guardados
        if !ya.isEmpty { return ya }
        let partes = await withTaskGroup(of: [Int: String]?.self) { grupo in
            for i in 2 ... 12 { grupo.addTask {
                let pagina = "Constitución española de 1978/\(String(format: "%02d", i))"
                if let t = await Buscador.wikisource(pagina) { return partir(t) }
                try? await Task.sleep(for: .milliseconds(500))
                return await Buscador.wikisource(pagina).map(partir)
            } }
            return await grupo.reduce(into: [[Int: String]?]()) { $0.append($1) }
        }
        let todos = partes.compactMap { $0 }.reduce(into: [:]) { $0.merge($1) { a, _ in a } }
        print("📜 Constitución: \(todos.count) artículos")
        if !partes.contains(where: { $0 == nil }) { await MainActor.run { guardados = todos } }
        return todos
    }
}
