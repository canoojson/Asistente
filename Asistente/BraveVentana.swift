//
//  BraveVentana.swift
//  Asistente
//
//  "Búscame en Brave…" sin claves, para que sirva a cualquiera: la búsqueda se abre en Brave, a la
//  vista, y leemos por Accesibilidad lo que enseña (como en SpotifyVentana) para contarlo en voz.
//  Solo cuando el usuario lo pide: con búsquedas automáticas seguidas, Brave saca un captcha, y ese
//  lo resuelve la persona, no nosotros. Las demás pestañas no se leen.
//

import AppKit
import ApplicationServices

enum BraveVentana {
    static let bundleID = "com.brave.Browser"

    enum Fallo: Error { case noInstalado, sinPermiso, captcha, sinResultados }

    struct Pagina {
        var respuesta = "" // la que redacta Brave arriba, si la hay
        var resultados: [(titulo: String, texto: String)] = []
        var generando = false
    }

    /// "busca en Brave X", "búscame X en internet" → X. nil si no pide eso.
    nonisolated static func peticion(_ pregunta: String) -> String? {
        let sitio = "(?:brave|internet|la web|google|el navegador)", en = "(?:en|por)"
        let verbo = "^(?:oye,?\\s+)?(?:búscame|buscame|busca|buscar|puedes buscar|consulta)"
        return Ordenes.captura("\(verbo)\\s+\(en) \(sitio)[\\s,:]+(.+)$", en: pregunta)
            ?? Ordenes.captura("\(verbo)\\s+(.+?)\\s+\(en) \(sitio)[\\s.?!]*$", en: pregunta)
    }

    static func intentar(_ pregunta: String) async -> Contestacion? {
        // Billetes y compras: los precios están en las webs de venta; eso lo lleva el modelo.
        guard let consulta = peticion(pregunta), !Buscador.esCompra(consulta) else { return nil }
        do {
            let pagina = try await buscar(consulta)
            print("🌐 \(pagina.count) caracteres leídos de Brave")
            // Lo de una web es texto ajeno: lo resume un modelo sin herramientas.
            let (r, motor) = try await Seleccion.trabajar(
                "Contesta en una o dos frases, para leer en voz alta, a esta búsqueda: «\(consulta)». Usa solo lo que dice el texto; si no lo aclara, dilo", pagina)
            return Contestacion(texto: r, motor: motor)
        } catch Fallo.noInstalado { return nil }
        catch Fallo.sinPermiso { return Contestacion(texto: "Te lo he abierto en Brave. Para contártelo necesito el permiso de Accesibilidad.") }
        catch Fallo.captcha { return Contestacion(texto: "Brave quiere comprobar que eres una persona. Resuélvelo en la ventana y ya tendrás la búsqueda.") }
        catch {
            print("Brave: \(error)")
            return Contestacion(texto: "Te he abierto la búsqueda en Brave, pero no he podido leer los resultados.")
        }
    }

    static func buscar(_ consulta: String) async throws -> String {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil else { throw Fallo.noInstalado }
        var c = URLComponents(string: "https://search.brave.com/search")!
        c.queryItems = [.init(name: "q", value: consulta), .init(name: "source", value: "web")]
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") // si no, es un espacio
        if await Navegador.abrirURL(c.url!) != nil { throw Fallo.sinResultados }
        guard Mac.permisoAccesibilidad() else { throw Fallo.sinPermiso }

        let inicio = Date()
        var ultima = "", conResultados: Date?, mejor = Pagina()
        while Date().timeIntervalSince(inicio) < 12 {
            try await Task.sleep(for: .milliseconds(300))
            guard let web = pagina(de: consulta) else { continue }
            if (atributo(web, "AXTitle") as? String ?? "").localizedCaseInsensitiveContains("captcha") { throw Fallo.captcha }
            let p = leer(web)
            guard !p.resultados.isEmpty || !p.respuesta.isEmpty else { continue }
            mejor = p
            let desde = conResultados ?? Date()
            conResultados = desde
            let pasado = Date().timeIntervalSince(desde)
            // La respuesta de arriba se escribe poco a poco: se espera a que deje de crecer.
            if !p.respuesta.isEmpty, p.respuesta == ultima, !p.generando { break }
            if p.respuesta.isEmpty && !p.generando && pasado > 1.2 || pasado > 5 { break }
            ultima = p.respuesta
        }
        guard conResultados != nil else { throw Fallo.sinResultados }
        var trozos = mejor.respuesta.isEmpty ? [] : ["Respuesta: " + String(mejor.respuesta.prefix(700))]
        trozos += mejor.resultados.prefix(5).map { "\($0.titulo): \($0.texto)" }
        return trozos.joined(separator: "\n")
    }

    // MARK: Leer la página

    /// La página de esta búsqueda y ninguna otra.
    private static func pagina(de consulta: String) -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1)
        func buscar(_ e: AXUIElement, _ nivel: Int) -> AXUIElement? {
            if atributo(e, "AXRole") as? String == "AXWebArea" {
                guard let u = atributo(e, "AXURL") as? URL, u.host() == "search.brave.com",
                      URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?
                        .first(where: { $0.name == "q" })?.value == consulta
                else { return nil }
                return e
            }
            guard nivel < 25 else { return nil }
            for h in hijos(e) { if let r = buscar(h, nivel + 1) { return r } }
            return nil
        }
        for v in atributo(ax, "AXWindows") as? [AXUIElement] ?? [] { if let r = buscar(v, 0) { return r } }
        return nil
    }

    private static func leer(_ web: AXUIElement) -> Pagina {
        var p = Pagina(), titulo = ""
        func recorrer(_ e: AXUIElement) {
            let clases = Set(atributo(e, "AXDOMClassList") as? [String] ?? [])
            if clases.contains("llm-output") {
                p.respuesta = texto(e)
                return
            }
            if atributo(e, "AXDOMIdentifier") as? String == "llm-snippet" {
                hijos(e).forEach(recorrer)
                if p.respuesta.isEmpty { p.generando = true }
                return
            }
            // Cada título, con el texto que le sigue: así no depende de cómo agrupe la página.
            if clases.contains("search-snippet-title") {
                titulo = texto(e)
                return
            }
            if clases.contains("content"), !titulo.isEmpty {
                let cuerpo = texto(e)
                if !cuerpo.isEmpty { p.resultados.append((titulo, String(cuerpo.prefix(260)))) }
                titulo = ""
                return
            }
            hijos(e).forEach(recorrer)
        }
        recorrer(web)
        return p
    }

    private static func texto(_ e: AXUIElement) -> String {
        var s = ""
        func juntar(_ e: AXUIElement) {
            switch atributo(e, "AXRole") as? String {
            case "AXStaticText": s += atributo(e, "AXValue") as? String ?? ""
            case "AXListMarker": s += " "
            case "AXButton", "AXImage": break
            default: hijos(e).forEach(juntar)
            }
        }
        juntar(e)
        return s.replacingOccurrences(of: "\u{2060}", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func hijos(_ e: AXUIElement) -> [AXUIElement] { atributo(e, "AXChildren") as? [AXUIElement] ?? [] }

    private static func atributo(_ e: AXUIElement, _ nombre: String) -> AnyObject? {
        var valor: AnyObject?
        return AXUIElementCopyAttributeValue(e, nombre as CFString, &valor) == .success ? valor : nil
    }
}
