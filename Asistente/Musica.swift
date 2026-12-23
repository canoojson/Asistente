//
//  Musica.swift
//  Asistente
//
//  Controla Música y Spotify con AppleScript. También pausa lo que suena
//  mientras hablas con el asistente y lo reanuda cuando termina de contestar.
//

import AppKit

enum AppleScript {
    /// Ejecuta un AppleScript y devuelve su resultado como texto (nil si falla).
    /// La primera vez macOS pide permiso para controlar cada app (Música, Spotify).
    @discardableResult
    static func ejecutar(_ codigo: String) -> String? {
        var error: NSDictionary?
        let resultado = NSAppleScript(source: codigo)?.executeAndReturnError(&error)
        if let error {
            print("AppleScript falló: \(error)")
            return nil
        }
        return resultado?.stringValue ?? ""
    }

    /// Escapa un texto para meterlo entre comillas dentro de un AppleScript.
    static func texto(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

enum Reproductor: String, CaseIterable {
    case musica = "Music"
    case spotify = "Spotify"

    var bundleID: String {
        switch self {
        case .musica: "com.apple.Music"
        case .spotify: "com.spotify.client"
        }
    }

    var nombre: String { self == .musica ? "Música" : "Spotify" }

    /// Abierta ahora mismo (no queremos lanzar la app solo por preguntarle algo).
    var abierto: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    var sonando: Bool {
        guard abierto else { return false }
        return AppleScript.ejecutar("""
            tell application "\(rawValue)" to return (player state is playing) as text
            """) == "true"
    }

    func ordenar(_ orden: String) {
        AppleScript.ejecutar("tell application \"\(rawValue)\" to \(orden)")
    }
}

enum Musica {
    /// Lo que pausamos al empezar a escuchar, para reanudarlo después.
    private static var pausadoPorMi: Reproductor?
    /// Si en este turno el usuario ha pedido algo de música, no la reanudamos por nuestra cuenta.
    static var tocadaEnEsteTurno = false

    static func pausarParaEscuchar() {
        tocadaEnEsteTurno = false
        guard pausadoPorMi == nil, let r = Reproductor.allCases.first(where: \.sonando) else { return }
        r.ordenar("pause")
        pausadoPorMi = r
    }

    static func reanudarSiProcede() {
        defer { pausadoPorMi = nil }
        guard let r = pausadoPorMi, !tocadaEnEsteTurno else { return }
        r.ordenar("play")
    }

    enum Accion: String { case reproducir, pausar, siguiente, anterior, queSuena, buscar }

    /// Lo que usa la herramienta del modelo. Devuelve una frase para el modelo.
    /// `pedido`: el reproductor que ha nombrado el usuario ("en Spotify"), si lo ha nombrado.
    static func controlar(_ accion: Accion, consulta: String?, en pedido: Reproductor?,
                          tipo: Spotify.Tipo) async -> String {
        tocadaEnEsteTurno = true
        // El que pidió; si no, el que estaba sonando; si no, el que esté abierto; si no, Música.
        // Para buscar algo concreto, Spotify si lo tiene y no está usando Música (busca en todo su catálogo).
        let preferido: Reproductor? = accion == .buscar
            && (Spotify.configurado || (SpotifyVentana.instalado && (Reproductor.spotify.abierto || !Reproductor.musica.abierto)))
            ? .spotify : nil
        let r = pedido
            ?? preferido
            ?? pausadoPorMi
            ?? Reproductor.allCases.first(where: \.sonando)
            ?? Reproductor.allCases.first(where: \.abierto)
            ?? .musica
        pausadoPorMi = nil

        switch accion {
        case .reproducir:
            r.ordenar("play")
            return "Reproduciendo en \(r.nombre)."
        case .pausar:
            r.ordenar("pause")
            return "Música en pausa."
        case .siguiente:
            r.ordenar("next track")
            return "Siguiente canción."
        case .anterior:
            r.ordenar("previous track")
            return "Canción anterior."
        case .queSuena:
            guard r.abierto, let info = AppleScript.ejecutar("""
                tell application "\(r.rawValue)" to return (name of current track) & " — " & (artist of current track)
                """), !info.isEmpty else { return "No está sonando nada." }
            return "Suena: \(info)."
        case .buscar:
            guard let consulta, !consulta.isEmpty else { return "Falta qué buscar." }
            if r == .spotify {
                return await Spotify.buscarYReproducir(consulta, tipo: tipo)
            }
            return buscarEnMusica(consulta)
        }
    }

    /// "una canción de ACDC en Spotify" → "ACDC".
    nonisolated static func limpiarConsulta(_ consulta: String) -> String {
        var t = consulta.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefijos = ["una cancion de ", "una canción de ", "canción de ", "cancion de ", "algo de ",
                        "música de ", "musica de ", "el disco ", "el álbum ", "el album ", "la lista ", "la playlist "]
        for p in prefijos where t.lowercased().hasPrefix(p) {
            t = String(t.dropFirst(p.count))
            break
        }
        for s in [" en spotify", " en música", " en musica"] where t.lowercased().hasSuffix(s) {
            t = String(t.dropLast(s.count))
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func buscarEnMusica(_ consulta: String) -> String {
        let q = AppleScript.texto(consulta)
        let resultado = AppleScript.ejecutar("""
            tell application "Music"
                set encontradas to (every track of library playlist 1 whose name contains \(q) or artist contains \(q) or album contains \(q))
                if encontradas is {} then return ""
                set t to item 1 of encontradas
                play t
                return (name of t) & " — " & (artist of t)
            end tell
            """)
        guard let resultado, !resultado.isEmpty else {
            return "No encuentro \(consulta) en la biblioteca de Música."
            + (Reproductor.spotify.abierto || Spotify.configurado ? " Prueba a pedírmelo en Spotify." : "")
        }
        return "Reproduciendo \(resultado)."
    }
}
