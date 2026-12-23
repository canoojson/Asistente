//
//  SpotifyVentana.swift
//  Asistente
//
//  Poner cualquier cosa en Spotify sin claves de su API, para que sirva a cualquiera:
//  la búsqueda la hace la propia app de Spotify (spotify:search:…), leemos por Accesibilidad
//  los enlaces de los resultados, que llevan el identificador exacto, y se lo damos a `play track`.
//  Si Spotify cambia su ventana y no se encuentran, queda la búsqueda abierta.
//

import AppKit
import ApplicationServices

enum SpotifyVentana {
    struct Resultado { let uri: String; let titulo: String }

    enum Fallo: Error { case sinPermiso, sinResultados }

    static var instalado: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Reproductor.spotify.bundleID) != nil
    }

    static func buscar(_ consulta: String, tipo: Spotify.Tipo) async throws -> Resultado {
        let filtro = switch tipo {
        case .cancion: "tracks"
        case .artista: "artists"
        case .album: "albums"
        case .lista: "playlists"
        }
        guard let q = consulta.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "spotify:search:\(q):\(filtro)") else { throw Fallo.sinResultados }
        // Con aviso de macOS la primera vez; mientras no lo acepte, al menos ve la búsqueda.
        let opciones = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(opciones) else {
            NSWorkspace.shared.open(url)
            throw Fallo.sinPermiso
        }

        let estabaAbierto = Reproductor.spotify.abierto
        let anteriores = estabaAbierto ? enlaces(tipo).map(\.uri) : []
        NSWorkspace.shared.open(url)

        let inicio = Date()
        var ultimos: [String] = []
        var reintentado = estabaAbierto
        while Date().timeIntervalSince(inicio) < (estabaAbierto ? 6 : 15) {
            try await Task.sleep(for: .milliseconds(150))
            let pasado = Date().timeIntervalSince(inicio)
            // Recién abierta, a veces se traga la búsqueda: se repite una vez.
            if !reintentado && pasado > 6 { reintentado = true; NSWorkspace.shared.open(url) }
            let ahora = enlaces(tipo)
            let uris = ahora.map(\.uri)
            defer { ultimos = uris }
            // Buenos cuando ya no son los de antes y no cambian entre dos lecturas.
            // (Si se repite la misma búsqueda no cambian nunca: a los 2,5 s se dan por buenos.)
            guard !uris.isEmpty, uris == ultimos, uris != anteriores || pasado > 2.5 else { continue }
            return elegir(ahora, consulta: consulta)
        }
        throw Fallo.sinResultados
    }

    /// El que más palabras de la petición tiene; a igualdad, el que Spotify pone antes.
    /// Si ninguno coincide (el dictado escribe mal un nombre), el primero: Spotify ya corrige erratas.
    nonisolated static func elegir(_ lista: [(uri: String, titulo: String, detalle: String)], consulta: String) -> Resultado {
        func palabras(_ s: String) -> Set<String> {
            Set(Apps.normalizar(s).split { !$0.isLetter && !$0.isNumber }.map(String.init))
                .subtracting(["de", "del", "la", "el", "los", "las", "y", "en", "a", "the", "of"])
        }
        let pedidas = palabras(consulta)
        var mejor = 0, puntos = -1
        for (i, r) in lista.prefix(8).enumerated() {
            let p = pedidas.intersection(palabras(r.titulo + " " + r.detalle)).count
            if p > puntos { mejor = i; puntos = p }
        }
        return Resultado(uri: lista[mejor].uri, titulo: lista[mejor].titulo)
    }

    // MARK: Tus me gusta y tus listas

    /// "pon mis me gusta", "pon mi lista de rock": no salen en la búsqueda, hay que pulsar su play.
    static func intentar(_ t: String) async -> String? {
        let gusta = Ordenes.es(t, #"^(pon|ponme|reproduce) (mis |las |los |mi lista de )?(me gusta|canciones que me gustan|favoritas|canciones favoritas|favoritos)( en spotify| de spotify)?$"#)
        let lista = Ordenes.captura(#"^(?:pon|ponme|reproduce) mi (?:lista|playlist)(?: de)? (.+?)(?: en spotify)?$"#, en: t)
        guard gusta || lista != nil, instalado else { return nil }
        guard Mac.permisoAccesibilidad() else { return Mac.sinAccesibilidad }
        let antes = NSWorkspace.shared.frontmostApplication
        let anterior = zona().flatMap(titular)
        NSWorkspace.shared.open(URL(string: "spotify:collection:tracks")!)
        if let lista {
            // Está en la barra lateral de la biblioteca: "Rock Lista • Fulanito".
            var boton: AXUIElement?
            for _ in 0..<20 where boton == nil {
                try? await Task.sleep(for: .milliseconds(200))
                boton = ventana().flatMap { v in primero(v) { atributo($0, "AXRole") as? String == "AXButton"
                    && Apps.normalizar(atributo($0, "AXTitle") as? String ?? "").hasPrefix(lista) } }
            }
            guard let boton else { return "No veo una lista tuya que se llame \(lista)." }
            AXUIElementPerformAction(boton, kAXPressAction as CFString)
        }
        for i in 0..<25 {
            try? await Task.sleep(for: .milliseconds(200))
            // El play de la cabecera es el botón que nombra el título de la página, sea cual sea el idioma.
            guard let z = zona(), let titulo = titular(z), titulo != anterior || i > 6,
                  lista.map({ Apps.normalizar(titulo).hasPrefix($0) }) ?? true,
                  let play = primero(z, { atributo($0, "AXRole") as? String == "AXButton" && (atributo($0, "AXTitle") as? String ?? "").contains(titulo) })
            else { continue }
            AXUIElementPerformAction(play, kAXPressAction as CFString)
            Musica.tocadaEnEsteTurno = true
            try? await Task.sleep(for: .milliseconds(500))
            if !Reproductor.spotify.sonando { Reproductor.spotify.ordenar("play") } // si ya estaba puesta, el botón la pausa
            if let app = antes?.bundleURL, antes?.bundleIdentifier != Reproductor.spotify.bundleID {
                _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())
            }
            return "Suena \(titulo)."
        }
        return "Te he abierto Spotify, pero no he encontrado el botón de reproducir."
    }

    private static func ventana() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Reproductor.spotify.bundleID).first else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1)
        return (atributo(ax, "AXWindows") as? [AXUIElement])?.first { zonaPrincipal($0) != nil }
    }
    private static func zona() -> AXUIElement? { ventana().flatMap(zonaPrincipal) }
    private static func titular(_ z: AXUIElement) -> String? {
        primero(z) { atributo($0, "AXRole") as? String == "AXHeading" }.flatMap { atributo($0, "AXTitle") as? String }
    }
    private static func primero(_ e: AXUIElement, _ vale: (AXUIElement) -> Bool) -> AXUIElement? {
        if vale(e) { return e }
        for h in atributo(e, "AXChildren") as? [AXUIElement] ?? [] { if let r = primero(h, vale) { return r } }
        return nil
    }

    // MARK: Leer la ventana

    private static func enlaces(_ tipo: Spotify.Tipo) -> [(uri: String, titulo: String, detalle: String)] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Reproductor.spotify.bundleID).first
        else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1)
        // Solo la zona principal: fuera quedan tu biblioteca y lo que está sonando.
        guard let principal = (atributo(ax, "AXWindows") as? [AXUIElement] ?? []).lazy.compactMap({ zonaPrincipal($0) }).first
        else { return [] }
        var todos: [(titulo: String, ruta: String)] = []
        recoger(principal, en: &todos)

        var salida: [(uri: String, titulo: String, detalle: String)] = []
        for (i, e) in todos.enumerated() {
            // …/intl-es/album/7a6ORY3ZEzWgFJcUtPolYA
            let partes = e.ruta.split(separator: "/")
            guard partes.count >= 2, partes[partes.count - 2] == tipo.rawValue, !e.titulo.isEmpty else { continue }
            let uri = "spotify:\(tipo.rawValue):\(partes[partes.count - 1])"
            guard !salida.contains(where: { $0.uri == uri }) else { continue }
            // Detrás del título va el enlace de quien la canta.
            let siguiente = todos.indices.contains(i + 1) && todos[i + 1].ruta.contains("/artist/") ? todos[i + 1].titulo : ""
            salida.append((uri, e.titulo, siguiente))
        }
        return salida
    }

    private static func atributo(_ e: AXUIElement, _ nombre: String) -> AnyObject? {
        var valor: AnyObject?
        return AXUIElementCopyAttributeValue(e, nombre as CFString, &valor) == .success ? valor : nil
    }

    private static func zonaPrincipal(_ e: AXUIElement) -> AXUIElement? {
        if atributo(e, "AXSubrole") as? String == "AXLandmarkMain" { return e }
        for h in atributo(e, "AXChildren") as? [AXUIElement] ?? [] {
            if let z = zonaPrincipal(h) { return z }
        }
        return nil
    }

    private static func recoger(_ e: AXUIElement, en lista: inout [(titulo: String, ruta: String)]) {
        if atributo(e, "AXRole") as? String == "AXLink", let url = atributo(e, "AXURL") as? URL {
            let titulo = (atributo(e, "AXTitle") as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? atributo(e, "AXDescription") as? String ?? ""
            lista.append((titulo, url.path))
        }
        for h in atributo(e, "AXChildren") as? [AXUIElement] ?? [] { recoger(h, en: &lista) }
    }
}
