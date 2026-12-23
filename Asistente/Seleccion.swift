//
//  Seleccion.swift
//  Asistente
//
//  "Resume esto", "tradúcelo al inglés", "corrige este texto": trabaja con lo seleccionado
//  en la app que tengas delante. El texto va a un modelo SIN herramientas: diga lo que diga
//  una web o un correo, no puede hacer nada en el Mac.
//

import AppKit
import ApplicationServices

enum Seleccion {
    /// Lo pone AppState: (tarea, texto) → resultado del modelo.
    static var trabajar: (String, String) async throws -> (String, Motor) = { _, _ in ("", .apple) }
    private static var ultimo: (texto: String, app: NSRunningApplication?)?

    static func intentar(_ pregunta: String, _ t: String) async -> Contestacion? {
        if let u = ultimo {
            if Ordenes.es(t, #"^(copialo|copia(r)?( eso| el resultado| la respuesta)?)$"#) {
                copiar(u.texto)
                return Contestacion(texto: "Copiado.")
            }
            if Ordenes.es(t, #"^(sustituyelo|reemplazalo|pegalo|cambialo|ponlo)( ahi)?$"#) {
                guard Mac.permisoAccesibilidad() else { return Contestacion(texto: Mac.sinAccesibilidad) }
                guard let app = NSWorkspace.shared.frontmostApplication, app == u.app else {
                    copiar(u.texto)
                    return Contestacion(texto: "Has cambiado de app, así que te lo he copiado para que lo pegues tú.")
                }
                copiar(u.texto)
                Mac.tecla(9, .maskCommand, a: app.processIdentifier) // ⌘V
                return Contestacion(texto: "Cambiado.")
            }
        }
        let conObjeto = Ordenes.es(t, #"^(puedes |me puedes )?(resume|resumeme|resumir|traduce|traduceme|traducir|corrige|corrigeme|corregir|explica|explicame|explicar|reescribe|mejora|acorta|que significa|que dice)\b.*\b(esto|este (texto|parrafo|codigo|correo|mensaje|articulo)|esta (frase|seleccion|parte)|lo (que tengo )?seleccionado|la seleccion|texto seleccionado)\b"#)
        let conLo = Ordenes.es(t, #"^(resumelo|traducelo|corrigelo|explicalo|explicamelo|mejoralo|acortalo|reescribelo)\b"#)
        guard conObjeto || conLo else { return nil }
        guard Mac.permisoAccesibilidad() else { return Contestacion(texto: Mac.sinAccesibilidad) }
        let app = NSWorkspace.shared.frontmostApplication
        guard let texto = await leer(app), !texto.isEmpty else {
            return Contestacion(texto: "No veo nada seleccionado. Selecciona el texto y vuelve a pedírmelo.")
        }
        print("📄 \(texto.count) caracteres seleccionados")
        do {
            let (r, motor) = try await trabajar(pregunta, texto)
            ultimo = (r, app)
            let transforma = Ordenes.es(t, "traduc|corr[ei]|reescrib|mejora|acorta")
            return Contestacion(texto: r, motor: motor, voz: transforma ? "Aquí lo tienes. Di cópialo, o sustitúyelo." : nil)
        } catch {
            print("No pude trabajar con el texto: \(error)")
            return Contestacion(texto: "No he podido trabajar con ese texto.")
        }
    }

    private static func copiar(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private static func leer(_ app: NSRunningApplication?) async -> String? {
        guard let app else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 1)
        var foco: AnyObject?, texto: AnyObject?
        if AXUIElementCopyAttributeValue(ax, kAXFocusedUIElementAttribute as CFString, &foco) == .success, let foco,
           AXUIElementCopyAttributeValue(foco as! AXUIElement, kAXSelectedTextAttribute as CFString, &texto) == .success,
           let s = texto as? String, !s.isEmpty { return s }
        // Muchas apps (navegadores, Electron) no lo dicen: se copia y se deja el portapapeles como estaba.
        let p = NSPasteboard.general
        let guardado = (p.pasteboardItems ?? []).map { viejo in
            let nuevo = NSPasteboardItem()
            for tipo in viejo.types { if let d = viejo.data(forType: tipo) { nuevo.setData(d, forType: tipo) } }
            return nuevo
        }
        let antes = p.changeCount
        Mac.tecla(8, .maskCommand, a: app.processIdentifier) // ⌘C
        for _ in 0..<15 where p.changeCount == antes { try? await Task.sleep(for: .milliseconds(40)) }
        guard p.changeCount != antes else { return nil }
        let s = p.string(forType: .string)
        p.clearContents()
        if !guardado.isEmpty { p.writeObjects(guardado) }
        return s
    }
}
