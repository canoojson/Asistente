//
//  Saber.swift
//  Asistente
//
//  Reconoce las preguntas de saber ("¿cuándo se aprobó…?"), las quejas ("te equivocas") y los
//  "búscalo". El modelo pequeño se cree lo primero que lee: estas las contesta el grande con
//  varias fuentes delante (ver Cerebro.contestarSaber).
//

import Foundation

nonisolated enum Saber {
    /// Pregunta sobre el mundo, no sobre este Mac ni sobre el usuario.
    static func esPregunta(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta).trimmingCharacters(in: CharacterSet(charactersIn: "¿?¡!., "))
        guard Ordenes.es(t, #"^(y |pero |entonces |oye |a ver )?(sabes |dime |me dices |me puedes decir )?(a |de |en |por |para |con |desde |hasta )?(quien|quienes|que|cuando|donde|cuanto|cuanta|cuantos|cuantas|cual|cuales|como)\b"#)
        else { return false }
        return !Ordenes.es(t, #"\b(agenda|calendario|recordatorios?|eventos?|citas?|reunion(es)?|tengo|sonando|suena|volumen|temporizador|cerca|atajos?|spotify|mi|mis|me|te|eres|puedes|sabes hacer|estas|tal|tiempo (hace|hara|va)|llueve|llover|temperatura|pantalla|wifi|mac)\b"#)
            || Ordenes.es(t, #"^(sabes|dime|me dices|me puedes decir) "#) && !Ordenes.es(t, #"\b(agenda|calendario|tengo|mi|mis|sonando|suena|cerca|eres|puedes|tiempo)\b"#)
    }

    static func esQueja(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"\b(te (has |estas |estabas |estaras )?(equivoca\w*|confund\w*|inventa\w*)|estas? (mal|equivocad\w)|eso no es (asi|verdad|cierto|correcto)|no es (verdad|cierto|correcto)|es (falso|mentira|incorrecto)|(estas |seguro que |de verdad )?segur[oa]\??$|te he preguntado|no te he preguntado|me referia|me estaba refiriendo)"#)
    }

    /// Duda ("¿seguro?"), pero no dice que esté mal.
    static func soloDuda(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta)
        return Ordenes.es(t, #"\bsegur[oa]\b"#) && !Ordenes.es(t, #"equivoc|\bmal\b|\bno (es|era|fue)\b|falso|mentira|incorrecto|invent"#)
    }

    /// "¿Quién escribió…?" se contesta con una frase: lo que el modelo añade detrás es donde se equivoca.
    static func soloElDato(_ respuesta: String, a pregunta: String) -> String {
        guard Ordenes.es(Apps.normalizar(pregunta), #"\bquien(es)? (escribio|pinto|gano|invento|compuso|descubrio|fundo|dirigio|creo|construyo|diseno)\b"#), !niega(respuesta) else { return respuesta }
        var primera = ""
        respuesta.enumerateSubstrings(in: respuesta.startIndex..., options: .bySentences) { f, _, _, parar in
            primera = f?.trimmingCharacters(in: .whitespaces) ?? ""
            parar = true
        }
        return primera.count > 25 && !primera.contains("?") ? primera : respuesta
    }

    /// Asegura que algo no existe o que no lo sabe. Suele querer decir que no lo ha leído.
    static func niega(_ respuesta: String) -> Bool {
        Ordenes.es(Apps.normalizar(respuesta), #"\bno (se )?(ha )?(encontr\w+|establece|existe|incluye|menciona|recoge|contempla|especifica|codifica|regula|detalla|sabe|conoce|lo se)\b|\bno hay (ningun|un |una |constancia|datos)|\bno (esta|aparece|figura|consta)\b|\bningun articulo\b|no lo he encontrado"#)
    }

    /// Te está corrigiendo aunque no diga "te equivocas": "no es Extrechinato, fue Extremoduro".
    static func esCorreccion(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"\bno (es|era|fue|son|eran|fueron)\b.+\b(es|era|fue|son|eran|fueron|sino)\b|^no,? (es|era|fue|son|eran|fueron)\b|^(es|era|fue|fueron) |en realidad|en lo cierto|(tienes|llevas) razon a medias"#)
    }

    /// Lo dice de forma expresa, así que vale aunque entre medias se haya hecho otra cosa.
    static func hablaDeAntes(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"\b(corrigiendo|corregia|corregirte|corregido|la pregunta (que te (hice|he hecho) )?(de )?antes|lo que te (pregunte|habia preguntado)( antes)?)\b"#)
    }

    /// Con un verbo ("pon", "quiero oír") o diciendo solo el título. Sin eso, lo que el modelo
    /// quiera poner es cosa suya: con "comiéndome una película" ponía una canción llamada «Películas».
    static func pideMusica(_ dicho: String, consulta: String) -> Bool {
        let t = Apps.normalizar(dicho)
        if t.isEmpty || Ordenes.es(t, #"\b(pon\w*|reprodu\w*|escuch\w*|oir|toca\w*|suene|suena|music\w*|cancion(es)?|spotify|play|dale|album|disco|playlist|lista|temazos?|tema)\b"#) { return true }
        let suyas = Texto.palabras(t), pedidas = Texto.palabras(consulta)
        return !suyas.isEmpty && suyas.isSubset(of: pedidas)
    }

    /// Pregunta por lo que él acaba de decir: "¿a qué te refieres con inmensa?", "¿y de qué va?".
    static func aclara(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"\b(a que te refieres|que (quieres|has querido|querias) decir|que significa (eso|lo de)|no (te )?(he )?(entiendo|entendido)|explicate|explicamelo( mejor)?|por que (lo dices|dices eso)|como que|de que (va|trata|iba)|quien(es)? (sale|salen|actua|actuan|la (hizo|dirige|dirigio|protagoniza)|lo escribio)|(cuentame|dime|sabes) (algo )?mas( (de|sobre) (eso|esa|ese|ella|el))?$)"#)
    }

    /// ¿Se habla de una canción sin pedir que suene?
    static func noPideMusica(_ pregunta: String) -> Bool {
        let t = Apps.normalizar(pregunta)
        if Ordenes.es(t, #"\bno (te he (pedido|dicho)|quiero|queria|pongas)\b"#) || esCorreccion(t) || hablaDeAntes(t) { return true }
        return t.split(separator: " ").count > 7
            && !Ordenes.es(t, #"\b(pon|ponme|ponnos|poner|ponerme|pongas|ponga|reproduce\w*|reproducir|escuchar|oir|toca|tocame|suene|musica|spotify|play|dale|quiero)\b"#)
    }

    /// "cuéntame más", "¿y la anterior?": sigue con lo que se estaba hablando.
    static func sigue(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"^[¿¡ ]*(y (el|la|los|las|en|de|si|antes|despues|entonces)\b|pero\b|entonces\b|cuentame mas|dime mas|sigue\b|explicamelo|explicame (mas|eso)|por que\b|si[.! ]*$|no,? )"#)
    }

    /// "búscalo", "búscalo por internet porque creo que…": lo que se preguntó antes.
    static func esBuscalo(_ pregunta: String) -> Bool {
        Ordenes.es(Apps.normalizar(pregunta), #"^[¿¡ ]*(pues |vale,? |no,? )?(buscalo|buscamelo|busca eso|miralo|compruebalo)( (en|por) (brave|internet|la web|google|el navegador)\b.*)?[.! ]*$"#)
    }

    /// Lo que se escribiría en un buscador: sin "¿sabes cuándo…?".
    static func consulta(_ pregunta: String) -> String {
        let fuera: Set<String> = ["quien", "quienes", "que", "cuando", "donde", "cuanto", "cuanta", "cuantos", "cuantas", "cual", "cuales", "como", "sabes",
            "dime", "oye", "entonces", "pero", "y", "a", "es", "son", "fue", "era", "se", "ha", "hay", "me", "puedes", "decir", "el", "la", "los", "las", "un", "una", "en", "de", "del", "al", "por", "para", "con"]
        let palabras = pregunta.split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "+" && $0 != "#" }.map(String.init)
        let utiles = palabras.filter { !fuera.contains(Apps.normalizar($0)) }
        return (utiles.isEmpty ? palabras : utiles).joined(separator: " ")
    }

    /// Los nombres propios de una respuesta: "Emmanuel Macron", para buscar lo que sigue.
    static func nombres(_ respuesta: String) -> String {
        let r = /[^.¿¡]\s(\p{Lu}[\p{L}]+(?:\s(?:de\s|del\s|la\s)*\p{Lu}[\p{L}]+)+)/
        return respuesta.firstMatch(of: r).map { String($0.1) } ?? ""
    }

    /// Lo que aporta una queja: "te has equivocado, me refería a la vigente" → "vigente".
    static func sinQueja(_ consulta: String) -> String {
        consulta.split(separator: " ").map(String.init).filter {
            !Ordenes.es(Apps.normalizar($0), #"^(equivoc\w*|confund\w*|invent\w*|refer\w*|refir\w*|pregunt\w*|segur[oa]|creo|verdad|cierto|correcto|falso|mentira|incorrecto|mal|has|he|estas?|estabas?|estoy|estaba|te|yo|tu|no|si|eso|asi|porque|cuando|diciendo|dicho)$"#)
        }.joined(separator: " ")
    }

    private static let grupos = ["\\bgan(o|a|ado|ador|aron)\\b|campeon(a|es)?\\b|vencedor|se impuso|se proclam", "murio|fallec|muerte|asesin|\\bmato", "nacio|nacid|nacimiento",
                      "habitantes|poblacion", "escri(bio|to|tor)|autor|novela de", "pint(o|or|ado)|obra de|cuadro de", "mide|altura|altitud|longitud|metros"]

    /// De un artículo largo, la primera frase y las que más hablan de lo que se pregunta, en su orden.
    static func loQueToca(_ texto: String, consulta: String, maximo: Int) -> String {
        guard texto.count > maximo else { return texto }
        var frases: [String] = []
        texto.enumerateSubstrings(in: texto.startIndex..., options: .bySentences) { f, _, _, _ in
            if let f { frases.append(f.count > 420 ? f.prefix(420) + "… " : f) } // recortada, pero dentro
        }
        // Por la raíz: "aprobó" y "aprobada" son lo mismo.
        let raices = Texto.palabras(consulta).map { String($0.prefix(5)) }
        let actual = Ordenes.es(Apps.normalizar(consulta), "ultim|actual|vigente|ahora")
        // Lo mismo dicho de otra forma: se pregunta "quién ganó" y el artículo dice "la campeona fue".
        let q = Apps.normalizar(consulta)
        let equivalentes = grupos.filter { Ordenes.es(q, $0) }
        let puntos = frases.enumerated().map { i, f -> (Int, Double) in
            let t = Apps.normalizar(f)
            var p = Double(raices.filter { t.contains($0) }.count)
            p += Double(equivalentes.filter { Ordenes.es(t, $0) }.count) * 3
            if actual, Ordenes.es(t, "ultim|actual|vigente") { p += 1 }
            return (i, i == 0 ? 100 : p - Double(i) * 0.01)
        }.sorted { $0.1 > $1.1 }
        var elegidas: [Int] = [], largo = 0
        for (i, _) in puntos where largo + frases[i].count <= maximo || elegidas.isEmpty {
            elegidas.append(i)
            largo += frases[i].count
        }
        return String(elegidas.sorted().map { frases[$0].trimmingCharacters(in: .whitespaces) }.joined(separator: " ").prefix(maximo))
    }

    static let noEncontrado = "No lo he encontrado. Si quieres, di «búscalo por internet» y lo miro en Brave."

    /// Quita las menciones a "las fuentes", que a quien pregunta no le dicen nada. Si lo que cuenta es que
    /// no lo ha encontrado, se dice y ya: el modelo rellenaba con lo primero que tuviera delante.
    static func sinFuentes(_ respuesta: String) -> String {
        let fuentes = #"(las |mis )?(fuentes?|informaci[oó]n)( (proporcionad|disponible|facilitad|consultad)\w*)?"#
        var t = respuesta.replacingOccurrences(of: #",? (seg[uú]n|de acuerdo con|bas[aá]ndome en|aunque [^.,]* en) (la |las |mis )?"# + fuentes + #"(?=[.,])"#,
                                               with: "", options: [.regularExpression, .caseInsensitive])
        var frases: [String] = []
        t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { f, _, _, _ in if let f { frases.append(f) } }
        func habla(_ f: String) -> Bool {
            Ordenes.es(Apps.normalizar(f), #"\bfuentes\b|fuente proporcionada|informacion (proporcionada|disponible|facilitada)|no (tengo|dispongo de|hay|se ha encontrado|he encontrado) (suficiente )?informacion"#)
        }
        if let primera = frases.first, habla(primera), Ordenes.es(Apps.normalizar(primera), #"\bno\b|\bninguna?\b"#) { return noEncontrado }
        let utiles = frases.filter { !habla($0) }
        if !utiles.isEmpty, utiles.count < frases.count { t = utiles.joined().trimmingCharacters(in: .whitespaces) }
        return t
    }

    // MARK: Competiciones

    /// "la última Champions" → "Liga de Campeones de la UEFA 2025-26", el título exacto de su artículo.
    static func competicion(_ consulta: String, hoy: Date = Date()) -> String? {
        let t = Apps.normalizar(consulta)
        guard !Ordenes.es(t, "femenin|sub-?[0-9]|juvenil|baloncesto|balonmano|voleibol|rugby|hockey|motos|motogp|formula|anterior|penultim|caf|concacaf|libertadores"),
              Ordenes.es(t, #"\b(gan(o|a|aron|ador)|campeon(a|es)?|ultim[oa]|final|vencedor)\b"#) else { return nil }
        let cal = Calendar.current
        let ano = cal.component(.year, from: hoy), mes = cal.component(.month, from: hoy)
        let pedido = Ordenes.captura(#"\b((?:19|20)\d{2})\b"#, en: t).flatMap { Int($0) }
        // Las ligas acaban en mayo o junio; Mundial y Eurocopa, a mitad de julio.
        let fin = pedido ?? (mes >= 6 ? ano : ano - 1)
        let temporada = "\(fin - 1)-\(String(format: "%02d", fin % 100))"
        func cadaCuatro(_ resto: Int) -> Int {
            if let pedido { return pedido }
            var y = mes >= 8 ? ano : ano - 1
            while y % 4 != resto { y -= 1 }
            return y
        }
        if Ordenes.es(t, #"\bchampions\b|liga de campeones"#) { return "Liga de Campeones de la UEFA \(temporada)" }
        if Ordenes.es(t, "europa league|liga europa") { return "Liga Europa de la UEFA \(temporada)" }
        if t.contains("premier") { return "Premier League \(temporada)" }
        if t.contains("copa del rey") { return "Copa del Rey de fútbol \(temporada)" }
        if t.contains("eurocopa") { return "Eurocopa \(cadaCuatro(0))" }
        if t.contains("eurovision") { return "Festival de la Canción de Eurovisión \(fin)" }
        if Ordenes.es(t, #"\bmundial\b|copa del mundo"#) { return "Copa Mundial de Fútbol de \(cadaCuatro(2))" }
        if Ordenes.es(t, #"\b(la )?liga\b"#) { return "Primera División de España \(temporada)" }
        return nil
    }

    // MARK: Comprobar la respuesta

    /// De artículos enteros, solo las frases que hablan de lo preguntado: en uno largo sale cualquier cifra.
    static func frasesSobre(_ consulta: String, en textos: [String]) -> String {
        let q = Apps.normalizar(consulta)
        let pedidos = grupos.filter { Ordenes.es(q, $0) }
        let raices = Texto.palabras(consulta).filter { $0.count > 3 }.map { String($0.prefix(5)) }
        var salida: [String] = []
        for t in textos {
            t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { f, _, _, _ in
                guard let f else { return }
                let n = Apps.normalizar(f)
                // "¿Quién mató a César?": que salga César no basta, la frase tiene que ir de su muerte.
                let vale = pedidos.isEmpty ? raices.contains { n.contains($0) } : pedidos.contains { Ordenes.es(n, $0) }
                if vale { salida.append(f) }
            }
        }
        return salida.joined(separator: " ")
    }

    /// Nombres propios y cifras de la respuesta que no salen en lo que se le ha dado a leer.
    static func sinRespaldo(_ respuesta: String, en material: String) -> [String] {
        func plano(_ s: String) -> String {
            Apps.normalizar(s).replacingOccurrences(of: #"(?<=\d)[.,\s\u{00A0}\u{202F}](?=\d{3}\b)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #",(?!\d)|(?<!\d),"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"[^\p{L}\p{N},]+"#, with: " ", options: .regularExpression)
        }
        let base = " " + plano(material) + " "
        var faltan: [String] = []
        for m in plano(respuesta).matches(of: /\d+(?:,\d+)?/) where m.output.count > 1 {
            if base.range(of: "(?<!\\d)\(m.output)(?!\\d)", options: .regularExpression) == nil { faltan.append(String(m.output)) }
        }
        let nombre = /\p{Lu}[\p{L}'’\-]+(?:\s(?:(?:de|del|la|las|los|von|van)\s)*\p{Lu}[\p{L}'’\-]+)*/
        for m in respuesta.matches(of: nombre) {
            // "iPhone": la mayúscula va por dentro de la palabra.
            if m.range.lowerBound > respuesta.startIndex, respuesta[respuesta.index(before: m.range.lowerBound)].isLetter { continue }
            var palabras = m.output.split(separator: " ").map(String.init)
            // Al empezar frase, la mayúscula no quiere decir que sea un nombre.
            let previo = respuesta[..<m.range.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " «\"¿¡"))
            if previo.isEmpty || ".?!".contains(previo.last!) {
                if palabras.count == 1 { continue }
                if ["El", "La", "Los", "Las", "En", "Fue", "Sí", "No", "Un", "Una", "Según"].contains(palabras[0]) { palabras.removeFirst() }
            }
            let n = palabras.joined(separator: " ")
            // "Senado de Roma" vale si se habla del Senado y de Roma.
            let partes = plano(n).replacingOccurrences(of: " (de la|de los|de las|del|de) ", with: "|", options: .regularExpression).components(separatedBy: "|")
            if n.count > 2, !partes.allSatisfy({ base.contains(" " + $0.trimmingCharacters(in: .whitespaces) + " ") }), !faltan.contains(n) { faltan.append(n) }
        }
        return faltan
    }
}

// MARK: - Canciones

/// "¿Quién canta Destrozares?": el catálogo de música de Apple, abierto y sin clave.
nonisolated enum Canciones {
    static func titulo(_ pregunta: String) -> String? {
        let t = Ordenes.captura(#"\bqui[eé]n (?:canta|cantaba|cant[oó]|toca|es el cantante de)[\s,:]+(?:la canci[oó]n (?:de |que se llama )?|el tema (?:de )?|la de )?(.+)$"#, en: pregunta)
            ?? Ordenes.captura(#"\bde qui[eé]n es (?:la canci[oó]n|el tema)\s+(?:de |que se llama )?(.+)$"#, en: pregunta)
            ?? compuesta(pregunta)
        guard let t = t?.trimmingCharacters(in: CharacterSet(charactersIn: "«»\"“” ")), !t.isEmpty,
              !Ordenes.es(Apps.normalizar(t), "^(en|esto|esta|ahora|eso|mejor|con|el himno)\\b") else { return nil }
        return t
    }

    /// "¿Quién escribió la canción (de) So payaso?": se pregunta por el autor, no por quien la canta.
    static func compuesta(_ pregunta: String) -> String? {
        Ordenes.captura(#"\bqui[eé]n (?:escribi[oó]|compuso|hizo|cre[oó]|es el (?:autor|compositor) de)\s+(?:la (?:letra|m[uú]sica) de )?(?:la canci[oó]n|el tema)\s+(?:de |que se llama )?([^?]+)"#, en: pregunta)
    }

    /// "¿Quién escribió So payaso?", sin decir que es una canción: solo se prueba si no sale como otra cosa.
    static func quizaCompuesta(_ pregunta: String) -> String? {
        Ordenes.captura(#"\bqui[eé]n (?:escribi[oó]|compuso|hizo|cre[oó])\s+([^?]+)"#, en: pregunta)
    }

    /// La canción que nombra una corrección: "fue Extremoduro con la canción Ama, ama, ama…".
    static func nombrada(_ frase: String) -> String? {
        Ordenes.captura(#"\b(?:canci[oó]n|tema)\s+(?:de |que se llama )?([^.?!]{3,})"#, en: frase)
    }

    /// `pista`: lo que ha dicho el usuario; si nombra al artista, se busca la suya.
    static func quienCanta(_ titulo: String, pista: String = "") async -> String? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: titulo), .init(name: "country", value: "ES"), .init(name: "media", value: "music"),
                        .init(name: "entity", value: "song"), .init(name: "limit", value: "25")]
        guard let (datos, r) = try? await URLSession.shared.data(for: URLRequest(url: c.url!, timeoutInterval: 6)),
              (r as? HTTPURLResponse)?.statusCode == 200,
              let lista = (try? JSONSerialization.jsonObject(with: datos) as? [String: Any])?["results"] as? [[String: Any]] else { return nil }
        func limpio(_ s: String) -> String {
            Apps.normalizar(s.replacingOccurrences(of: #"\s*[\(\[].*$|\s+-\s+.*$"#, with: "", options: .regularExpression))
                .filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
        }
        // Mismo título; el catálogo las da de más a menos conocida. De voz llega "ama y ama y
        // ensancha el alma": si no hay ninguno igual, valen las mismas palabras.
        let buscadas = Texto.palabras(titulo), dicho = Texto.palabras(
            // "no es de Robe, es de Extremoduro": el que niega no cuenta como suyo.
            pista.replacingOccurrences(of: #"\bno (?:es|era|fue|son|la canta|la cant[oó]) .+?(?=,|\.| sino | es | era | fue |$)"#, with: "",
                                       options: [.regularExpression, .caseInsensitive]))
        func suyo(_ c: [String: Any]) -> Bool {
            let a = Texto.palabras(c["artistName"] as? String ?? "")
            return !a.isEmpty && a.isSubset(of: dicho)
        }
        let iguales = lista.filter { limpio($0["trackName"] as? String ?? "") == limpio(titulo) }
        let parecidas = buscadas.count < 2 ? [] : lista.filter { Texto.palabras(limpio($0["trackName"] as? String ?? "")) == buscadas }
        let validas = iguales + parecidas
        guard let cancion = validas.first(where: suyo) ?? validas.first,
              let nombre = cancion["trackName"] as? String, let artista = cancion["artistName"] as? String else { return nil }
        let corto = nombre.replacingOccurrences(of: #"\s*[\(\[].*$"#, with: "", options: .regularExpression)
        let ano = (cancion["releaseDate"] as? String).map { " Es de \($0.prefix(4))." } ?? ""
        return (pista.isEmpty ? "" : suyo(cancion) ? "Tienes razón: " : "En el catálogo de música, ") + "«\(corto)» es una canción de \(artista).\(ano)"
    }
}
