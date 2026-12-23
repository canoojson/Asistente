//
//  Nombre.swift
//  Asistente
//
//  El nombre que le pone cada uno. "Oye, asistente" vale siempre; el nombre, además. El transcriptor
//  no conoce los nombres raros ("Delamain" llega como "de la Maine" o "de la MN"), así que se compara
//  por parecido y, si no basta, se aprende cómo lo oye dicho por su dueño (Ajustes).
//

import Foundation

nonisolated enum Nombre {
    static let deFabrica = "Asistente"

    static var actual: String {
        get { UserDefaults.standard.string(forKey: "nombre") ?? deFabrica }
        set {
            let limpio = String(newValue.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).prefix(30))
            guard limpio != actual else { return }
            UserDefaults.standard.set(limpio.isEmpty ? nil : limpio, forKey: "nombre")
            aprendidos = [] // eran de cómo sonaba el otro
        }
    }
    static var esPropio: Bool { Apps.normalizar(actual) != "asistente" }
    /// Frases enteras ("oye de la maine") tal como le llegan.
    static var aprendidos: [String] {
        get { UserDefaults.standard.stringArray(forKey: "nombreAprendido") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "nombreAprendido") }
    }

    private static let llamadas: Set<String> = ["oye", "oyes", "hey", "ey", "eh", "hola"]
    /// Así se oye a veces "oye", pero también empiezan muchas frases: con estas, más parecido.
    private static let dudosas: Set<String> = ["hoy", "voy", "doy", "ay"]

    /// Lo que va detrás de "oye, <nombre>"; nil si no se ha dicho.
    static func tras(_ texto: String, nombre: String = actual, aprendidos: [String] = aprendidos) -> String? {
        let palabras = texto.matches(of: /[\p{L}\p{N}]+/).map { (sonido(String($0.output)), $0.range) }
        let buscado = sonido(nombre)
        guard buscado.count >= 3 else { return nil }
        let frases = aprendidos.map { $0.split(separator: " ").map { sonido(String($0)) } }
        for i in palabras.indices.reversed() {
            for f in frases where !f.isEmpty && i + f.count <= palabras.count && zip(f, palabras[i...]).allSatisfy({ $0 == $1.0 }) {
                return resto(texto, desde: palabras[i + f.count - 1].1.upperBound)
            }
            let dudosa = dudosas.contains(palabras[i].0)
            guard dudosa || llamadas.contains(palabras[i].0) else { continue }
            var mejor: (parecido: Double, fin: Int)?
            var junto = ""
            for j in (i + 1) ..< min(i + 6, max(palabras.count, i + 1)) {
                junto += palabras[j].0
                // Medio nombre ("de la ma…") puede acabar siendo otra cosa.
                if buscado.hasPrefix(junto), buscado.count - junto.count >= 2 { continue }
                let d = Double(distancia(junto, buscado)) / Double(buscado.count)
                if d <= (dudosa ? 0.13 : 0.25), d < mejor?.parecido ?? 1 { mejor = (d, j) }
            }
            if let mejor { return resto(texto, desde: palabras[mejor.fin].1.upperBound) }
        }
        return nil
    }

    private static func resto(_ texto: String, desde: String.Index) -> String {
        String(texto[desde...]).replacingOccurrences(of: #"^[\s,.:;!?]+"#, with: "", options: .regularExpression)
    }

    /// La frase para guardar, o nil si es tan corriente ("hoy de la") que saltaría a todas horas.
    static func aprendible(_ oido: String) -> String? {
        let p = oido.matches(of: /[\p{L}\p{N}]+/).map { Apps.normalizar(String($0.output)) }
        guard let primera = p.first.map(sonido), llamadas.contains(primera) || dudosas.contains(primera), (2 ... 6).contains(p.count),
              p.dropFirst().joined().count >= 6 else { return nil }
        return p.joined(separator: " ")
    }

    /// Sin tildes ni diferencias que no se oyen.
    private static func sonido(_ s: String) -> String {
        var t = Apps.normalizar(s)
        if t == "oye" || t == "oyes" || t == "hoy" || t == "voy" || t == "doy" || t == "ay" || t == "hey" || t == "ey" || t == "hola" { return t }
        for (a, b) in [("ñ", "n"), ("qu", "c"), ("k", "c"), ("ph", "f"), ("h", ""), ("v", "b"), ("y", "i"), ("z", "s"), ("ee", "i"), (" ", "")] { t = t.replacingOccurrences(of: a, with: b) }
        return t.filter { $0.isLetter || $0.isNumber }
    }

    static func distancia(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var fila = Array(0 ... b.count)
        for i in a.indices {
            var diagonal = fila[0]
            fila[0] = i + 1
            for j in b.indices {
                let arriba = fila[j + 1]
                fila[j + 1] = min(arriba + 1, fila[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = arriba
            }
        }
        return fila[b.count]
    }

    // MARK: Por voz

    private static let conocidos = ["Delamain", "Jarvis", "Alfred", "Friday", "Cortana", "Samantha", "Hal", "Glados"]

    @MainActor static func intentar(_ pregunta: String, _ t: String) -> String? {
        if Ordenes.es(t, #"^(y )?(tu )?(como te llamas|cual es tu nombre|dime tu nombre|que nombre tienes)( tu)?$"#) {
            return esPropio ? "Me llamo \(actual)." : "Todavía no tengo nombre propio. Si quieres ponerme uno, di «te vas a llamar» y el que te guste."
        }
        guard let bruto = Ordenes.captura(#"^(?:vale,? |pues |oye,? )?(?:(?:a partir de ahora|desde ahora|ahora),? )?(?:te (?:vas a llamar|llamar[aá]s|llamas)|ll[aá]mate|quiero que te llames|c[aá]mbiate el nombre (?:a|por)|tu (?:nuevo )?nombre (?:es|ser[aá]))\s+(.+?)(?:,? (?:a partir de ahora|desde ahora|vale))?[.!?]*$"#, en: pregunta) else { return nil }
        // De voz los nombres llegan rotos: si se parece a uno conocido, será ese.
        let junto = sonido(bruto)
        let nuevo = conocidos.first { Double(distancia(junto, sonido($0))) <= Double($0.count) * 0.25 }
            ?? bruto.prefix(1).uppercased() + bruto.dropFirst()
        guard sonido(nuevo).count >= 3, nuevo.count <= 30 else { return "Ese nombre no me sirve: que tenga entre tres y treinta letras." }
        return Confirmacion.pedir("He entendido \(nuevo). Si no es ese, escríbelo en Ajustes. ¿Me llamo \(nuevo)?") {
            actual = nuevo
            return esPropio ? "Hecho, me llamo \(nuevo)." : "Vale, vuelvo a ser el asistente."
        }
    }
}
