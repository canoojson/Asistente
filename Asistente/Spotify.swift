//
//  Spotify.swift
//  Asistente
//
//  Spotify no deja buscar por AppleScript, solo reproducir una URI (spotify:track:…).
//  Para pasar de "pon algo de AC/DC" a una URI usamos la API web de Spotify con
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
            // Sin API no podemos saber qué reproducir: abrimos la búsqueda y lo decimos claro.
            let q = consulta.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? consulta
            if let url = URL(string: "spotify:search:\(q)") { NSWorkspace.shared.open(url) }
            return "En Spotify solo puedo abrirte la búsqueda de \(consulta); dale tú al play."
        } catch Fallo.credencialesMalas {
            return "Spotify ha rechazado las credenciales. Revísalas en el menú del asistente, en Configurar Spotify."
        } catch {
            print("Spotify falló: \(error)")
            return "No he podido conectar con Spotify."
        }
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
