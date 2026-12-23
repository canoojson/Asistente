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
