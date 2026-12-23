//
//  Spotify.swift
//  Asistente
//
//  Spotify no deja buscar por AppleScript, solo reproducir una URI (spotify:track:…).
//  Para pasar de "pon algo de AC/DC" a una URI, lo normal es SpotifyVentana (sin claves).
//  Si el usuario pone las suyas en el menú, se usa la API web de Spotify con
//  credenciales de cliente (Client ID + Client Secret de una app de developer.spotify.com).
//  Las credenciales se guardan en el Llavero del Mac; nunca en el código ni en el repo.
//

import AppKit
import Security

enum Spotify {
    enum Tipo: String { case cancion = "track", artista = "artist", album = "album", lista = "playlist" }

    enum Fallo: Error {
        case sinCredenciales
        case credencialesMalas
        case red(String)
    }

    // MARK: Buscar y reproducir

    /// Devuelve una frase para el modelo.
    static func buscarYReproducir(_ consulta: String, tipo: Tipo) async -> String {
        do {
            guard let (uri, descripcion) = try await buscar(consulta, tipo: tipo) else {
                return "No encuentro \(consulta) en Spotify."
            }
            if !Reproductor.spotify.abierto {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Spotify.app"))
                for _ in 0..<50 where !Reproductor.spotify.abierto {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .seconds(2)) // que termine de arrancar
            }
            guard AppleScript.ejecutar("tell application \"Spotify\" to play track \(AppleScript.texto(uri))") != nil else {
                return "He encontrado \(descripcion), pero Spotify no me deja reproducirlo."
            }
            return "Reproduciendo \(descripcion) en Spotify."
        } catch Fallo.sinCredenciales {
            return await reproducirPorVentana(consulta, tipo: tipo)
        } catch Fallo.credencialesMalas {
            return "Spotify ha rechazado las credenciales. Revísalas en el menú del asistente, en Configurar Spotify."
        } catch {
            print("Spotify falló: \(error)")
            return "No he podido conectar con Spotify."
        }
    }

    /// Sin claves de la API (lo normal): busca la propia app de Spotify.
    private static func reproducirPorVentana(_ consulta: String, tipo: Tipo) async -> String {
        guard SpotifyVentana.instalado else { return "No tienes instalada la app de Spotify." }
        let antes = NSWorkspace.shared.frontmostApplication
        do {
            let r = try await SpotifyVentana.buscar(consulta, tipo: tipo)
            print("🎵 \(consulta) → \(r.titulo) (\(r.uri))")
            let anterior = pistaActual()
            guard AppleScript.ejecutar("tell application \"Spotify\" to play track \(AppleScript.texto(r.uri))") != nil else {
                return "He encontrado \(r.titulo), pero no tengo permiso para controlar Spotify. Está en Ajustes del Sistema, Privacidad y seguridad, Automatización."
            }
            // De vuelta a lo que estuvieras haciendo.
            // (Con openApplication: activate() no hace caso si la app que lo pide no está delante.)
            if let antes, antes.bundleIdentifier != Reproductor.spotify.bundleID, let app = antes.bundleURL {
                let conf = NSWorkspace.OpenConfiguration()
                conf.addsToRecentItems = false
                _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: conf)
            }
            // Que suene de verdad antes de decirlo.
            for i in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                // Si ya sonaba algo, hay que esperar a que cambie (o a que sea la misma: 1,5 s).
                guard Reproductor.spotify.sonando, pistaActual() != anterior || i >= 9 else { continue }
                return switch tipo {
                case .cancion: "Suena \(sonandoAhora() ?? r.titulo)."
                case .artista: "Suena \(r.titulo)."
                case .album: "Suena el disco \(r.titulo)."
                case .lista: "Suena la lista \(r.titulo)."
                }
            }
            return "He encontrado \(r.titulo), pero Spotify no ha empezado a reproducirlo."
        } catch SpotifyVentana.Fallo.sinPermiso {
            return "Te he abierto la búsqueda. Para darle yo al play necesito el permiso de Accesibilidad, en Ajustes del Sistema, Privacidad y seguridad."
        } catch {
            print("Sin resultados en la ventana de Spotify: \(error)")
            return "No he podido leer los resultados de Spotify. Te he dejado la búsqueda abierta."
        }
    }

    private static func pistaActual() -> String? {
        guard Reproductor.spotify.abierto else { return nil }
        return AppleScript.ejecutar("tell application \"Spotify\" to return id of current track")
    }

    private static func sonandoAhora() -> String? {
        AppleScript.ejecutar("tell application \"Spotify\" to return (name of current track) & \", de \" & (artist of current track)")
    }

    private static func buscar(_ consulta: String, tipo: Tipo) async throws -> (uri: String, descripcion: String)? {
        var c = URLComponents(string: "https://api.spotify.com/v1/search")!
        c.queryItems = [.init(name: "q", value: consulta), .init(name: "type", value: tipo.rawValue),
                        .init(name: "limit", value: "1"), .init(name: "market", value: "ES")]
        var peticion = URLRequest(url: c.url!)
        peticion.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        if (respuesta as? HTTPURLResponse)?.statusCode == 401 {
            tokenActual = nil
            throw Fallo.credencialesMalas
        }
        guard let json = try JSONSerialization.jsonObject(with: datos) as? [String: Any],
              let grupo = json[tipo.rawValue + "s"] as? [String: Any],
              let primero = (grupo["items"] as? [Any])?.compactMap({ $0 as? [String: Any] }).first,
              let uri = primero["uri"] as? String
        else { return nil }

        let nombre = primero["name"] as? String ?? consulta
        let artistas = (primero["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        let descripcion = switch tipo {
        case .cancion, .album: [nombre, artistas?.first].compactMap { $0 }.joined(separator: " de ")
        case .artista: nombre
        case .lista: "la lista \(nombre)"
        }
        return (uri, descripcion)
    }

    // MARK: Token (credenciales de cliente)

    private static var tokenActual: (valor: String, caduca: Date)?

    private static func token() async throws -> String {
        if let t = tokenActual, t.caduca > Date() { return t.valor }
        guard let id = Llavero.leer("clientID"), let secreto = Llavero.leer("clientSecret") else {
            throw Fallo.sinCredenciales
        }
        var peticion = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        peticion.httpMethod = "POST"
        peticion.setValue("Basic " + Data("\(id):\(secreto)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        peticion.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = Data("grant_type=client_credentials".utf8)
        let (datos, respuesta) = try await URLSession.shared.data(for: peticion)
        let codigo = (respuesta as? HTTPURLResponse)?.statusCode ?? 0
        if codigo == 400 || codigo == 401 { throw Fallo.credencialesMalas }
        guard codigo == 200,
              let json = try JSONSerialization.jsonObject(with: datos) as? [String: Any],
              let valor = json["access_token"] as? String
        else { throw Fallo.red("token: HTTP \(codigo)") }
        let segundos = json["expires_in"] as? Double ?? 3600
        tokenActual = (valor, Date().addingTimeInterval(segundos - 60))
        return valor
    }

    // MARK: Configuración (desde el menú)

    static var configurado: Bool { Llavero.leer("clientID") != nil && Llavero.leer("clientSecret") != nil }

    /// Ventanita para pegar el Client ID y el Client Secret.
    static func pedirCredenciales() {
        let aviso = NSAlert()
        aviso.messageText = "Configurar Spotify"
        aviso.informativeText = "Pega el Client ID y el Client Secret de tu app de developer.spotify.com. Se guardan en el Llavero de este Mac."
        let id = NSTextField(frame: NSRect(x: 0, y: 30, width: 320, height: 24))
        id.placeholderString = "Client ID"
        id.stringValue = Llavero.leer("clientID") ?? ""
        let secreto = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        secreto.placeholderString = "Client Secret"
        let campos = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 54))
        campos.addSubview(id)
        campos.addSubview(secreto)
        aviso.accessoryView = campos
        aviso.addButton(withTitle: "Guardar")
        aviso.addButton(withTitle: "Cancelar")
        NSApp.activate()
        aviso.window.initialFirstResponder = id
        guard aviso.runModal() == .alertFirstButtonReturn else { return }

        let nuevoID = id.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let nuevoSecreto = secreto.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !nuevoID.isEmpty else { return }
        Llavero.guardar("clientID", nuevoID)
        if !nuevoSecreto.isEmpty { Llavero.guardar("clientSecret", nuevoSecreto) }
        tokenActual = nil

        Task {
            let confirmacion = NSAlert()
            do {
                _ = try await token()
                confirmacion.messageText = "Spotify configurado"
                confirmacion.informativeText = "Ya puedes pedirle que ponga música en Spotify."
            } catch {
                confirmacion.messageText = "Spotify no acepta las credenciales"
                confirmacion.informativeText = "Revisa el Client ID y el Client Secret."
            }
            NSApp.activate()
            confirmacion.runModal()
        }
    }
}

/// Contraseñas genéricas en el Llavero, bajo el servicio de la app.
enum Llavero {
    private static let servicio = "Asistente.Spotify"

    static func leer(_ cuenta: String) -> String? {
        let consulta: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: servicio,
                                       kSecAttrAccount as String: cuenta,
                                       kSecReturnData as String: true]
        var resultado: AnyObject?
        guard SecItemCopyMatching(consulta as CFDictionary, &resultado) == errSecSuccess,
              let datos = resultado as? Data else { return nil }
        return String(data: datos, encoding: .utf8)
    }

    static func guardar(_ cuenta: String, _ valor: String) {
        let clave: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: servicio,
                                    kSecAttrAccount as String: cuenta]
        SecItemDelete(clave as CFDictionary)
        var nuevo = clave
        nuevo[kSecValueData as String] = Data(valor.utf8)
        let estado = SecItemAdd(nuevo as CFDictionary, nil)
        if estado != errSecSuccess { print("No pude guardar \(cuenta) en el Llavero (\(estado))") }
    }
}
