//
//  Mensajes.swift
//  Asistente
//
//  Enviar mensajes por WhatsApp o iMessage a un contacto, con confirmación por voz:
//  la herramienta solo PREPARA el mensaje; AppState pregunta "¿Lo envío?" y lo
//  envía si contestas que sí (un error de transcripción no debe llegarle a nadie).
//
//  WhatsApp no tiene AppleScript: abrimos su enlace whatsapp://send con el texto
//  ya escrito y pulsamos Intro (necesita permiso de Accesibilidad).
//  iMessage sí se envía directamente con AppleScript desde la app Mensajes.
//

import AppKit
import ApplicationServices
import Contacts
import FoundationModels

struct MensajePendiente {
    enum Via: String { case whatsapp = "WhatsApp", imessage = "iMessage" }

    let via: Via
    let nombre: String
    let telefono: String  // solo dígitos, con prefijo de país
    let texto: String
    let creado = Date()

    var pregunta: String { "¿Envío a \(nombre) por \(via.rawValue): «\(texto)»?" }
}

enum Mensajes {
    /// Mensaje esperando tu "sí". Caduca al minuto.
    static var pendiente: MensajePendiente? {
        get {
            guard let p = _pendiente, Date().timeIntervalSince(p.creado) < 60 else { return nil }
            return p
        }
        set { _pendiente = newValue }
    }
    private static var _pendiente: MensajePendiente?

    // MARK: Confirmación

    enum Respuesta { case si, no, otraCosa }

    static func interpretar(_ texto: String) -> Respuesta {
        let t = Apps.normalizar(texto)
        let si = ["si", "vale", "envialo", "enviar", "mandalo", "adelante", "claro", "venga", "ok", "dale", "correcto"]
        let no = ["no", "cancela", "cancelar", "olvidalo", "dejalo", "para"]
        let palabras = Set(t.split(whereSeparator: { !$0.isLetter }).map(String.init))
        if !palabras.isDisjoint(with: no) { return .no }
        if !palabras.isDisjoint(with: si) { return .si }
        return .otraCosa
    }

    /// Envía el mensaje pendiente. Devuelve la frase para decir en voz alta.
    static func enviarPendiente() async -> String {
        guard let p = pendiente else { return "Ya no tengo ningún mensaje preparado." }
        pendiente = nil
        switch p.via {
        case .imessage:
            let ok = AppleScript.ejecutar("""
                tell application "Messages"
                    set cuenta to 1st account whose service type = iMessage
                    send \(AppleScript.texto(p.texto)) to participant \(AppleScript.texto("+" + p.telefono)) of cuenta
                end tell
                """) != nil
            return ok ? "Enviado a \(p.nombre)." : "No he podido enviarlo por iMessage."
        case .whatsapp:
            return await enviarPorWhatsApp(p)
        }
    }

    private static func enviarPorWhatsApp(_ p: MensajePendiente) async -> String {
        var c = URLComponents()
        c.scheme = "whatsapp"
        c.host = "send"
        c.queryItems = [.init(name: "phone", value: p.telefono), .init(name: "text", value: p.texto)]
        guard let url = c.url, NSWorkspace.shared.open(url) else {
            return "No he podido abrir WhatsApp."
        }
        // Para pulsar Intro hace falta permiso de Accesibilidad. Si no lo hay,
        // se lo pedimos y dejamos el mensaje escrito para que lo envíes tú.
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
            return "Te lo he dejado escrito en WhatsApp; pulsa Intro para enviarlo. Si me das permiso de Accesibilidad, la próxima vez lo envío yo."
        }
        // Esperamos a que WhatsApp esté delante con el chat abierto.
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "net.whatsapp.WhatsApp" { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(1200))
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "net.whatsapp.WhatsApp" else {
            return "Te lo he dejado escrito en WhatsApp, pero no he podido enviarlo yo; pulsa Intro."
        }
        pulsarIntro()
        return "Enviado a \(p.nombre) por WhatsApp."
    }

    private static func pulsarIntro() {
        let origen = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: origen, virtualKey: 36, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: origen, virtualKey: 36, keyDown: false)?.post(tap: .cghidEventTap)
    }

    /// Lo que hace la herramienta: busca el contacto y deja el mensaje pendiente de confirmar.
    static func preparar(para contacto: String, texto: String, via: MensajePendiente.Via) async -> String {
        switch await buscarContacto(contacto) {
        case .sinPermiso:
            return "No tengo permiso para ver tus contactos. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Contactos."
        case .ninguno:
            return "No encuentro a \(contacto) en tus contactos."
        case .varios(let nombres):
            return "Hay varios contactos que encajan: \(nombres.joined(separator: ", ")). Pregunta al usuario a cuál."
        case .sinTelefono(let nombre):
            return "\(nombre) no tiene teléfono en tus contactos."
        case .uno(let nombre, let telefono):
            pendiente = MensajePendiente(via: via, nombre: nombre, telefono: telefono, texto: texto)
            return "Mensaje preparado para \(nombre). Aún NO está enviado: el usuario tiene que confirmarlo."
        }
    }

    // MARK: Contactos

    enum Busqueda {
        case uno(nombre: String, telefono: String)
        case varios([String])
        case ninguno
        case sinTelefono(String)
        case sinPermiso
    }

    static func buscarContacto(_ consulta: String) async -> Busqueda {
        let almacen = CNContactStore()
        guard (try? await almacen.requestAccess(for: .contacts)) == true else { return .sinPermiso }

        let claves = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey,
                      CNContactPhoneNumbersKey] as [CNKeyDescriptor]
        let todos: [CNContact] = await Task.detached {
            var lista: [CNContact] = []
            try? almacen.enumerateContacts(with: CNContactFetchRequest(keysToFetch: claves)) { c, _ in lista.append(c) }
            return lista
        }.value

        let buscado = Apps.normalizar(consulta)
        func nombres(_ c: CNContact) -> [String] {
            [Apps.normalizar("\(c.givenName) \(c.familyName)"), Apps.normalizar(c.givenName), Apps.normalizar(c.nickname)]
                .filter { !$0.isEmpty }
        }
        // De más exacto a menos: nombre completo, nombre o apodo, empieza por, contiene.
        let candidatos = [
            todos.filter { nombres($0).first == buscado },
            todos.filter { nombres($0).contains(buscado) },
            todos.filter { nombres($0).contains { $0.hasPrefix(buscado) } },
            todos.filter { nombres($0).contains { $0.contains(buscado) } },
        ].first { !$0.isEmpty } ?? []

        guard !candidatos.isEmpty else { return .ninguno }
        let completo = { (c: CNContact) in "\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces) }
        if candidatos.count > 1 { return .varios(candidatos.prefix(4).map(completo)) }

        let c = candidatos[0]
        // Preferimos el móvil.
        let numeros = c.phoneNumbers.sorted { a, _ in
            [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains(a.label ?? "")
        }
        guard let numero = numeros.first.map({ normalizarTelefono($0.value.stringValue) }) else {
            return .sinTelefono(completo(c))
        }
        return .uno(nombre: completo(c), telefono: numero)
    }

    /// "+34 600 11 22 33" → "34600112233"; "600 11 22 33" → "34600112233" (España por defecto).
    static func normalizarTelefono(_ s: String) -> String {
        var digitos = s.filter(\.isNumber)
        if s.trimmingCharacters(in: .whitespaces).hasPrefix("00") { digitos.removeFirst(2) }
        else if !s.contains("+") && digitos.count == 9 { digitos = "34" + digitos }
        return digitos
    }
}

nonisolated struct EnviarMensaje: Tool {
    let name = "enviarMensaje"
    let description = "Prepara un mensaje de WhatsApp o iMessage para un contacto. Se enviará cuando el usuario lo confirme."

    @Generable nonisolated enum Via { case whatsapp, imessage }

    @Generable nonisolated struct Arguments {
        @Guide(description: "Nombre del contacto, tal como lo dijo el usuario")
        let contacto: String
        @Guide(description: "El texto exacto del mensaje, sin añadir nada")
        let texto: String
        @Guide(description: "whatsapp, salvo que pida iMessage o Mensajes")
        let via: Via
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        if let alto = try await Turno.permitir("\(name): \(arguments)") { return alto }
        let via: MensajePendiente.Via = arguments.via == .imessage ? .imessage : .whatsapp
        return await Mensajes.preparar(para: arguments.contacto, texto: arguments.texto, via: via)
    }
}
