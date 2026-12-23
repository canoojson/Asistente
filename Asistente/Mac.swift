//
//  Mac.swift
//  Asistente
//
//  Control del Mac: aspecto, brillo, wifi, bloqueo, apps, ventanas, ficheros y estado.
//

import AppKit
import ApplicationServices
import IOKit.ps
import UniformTypeIdentifiers

enum Mac {
    static func intentar(_ pregunta: String, _ t: String) async -> String? {
        if Ordenes.es(t, #"^(pon|activa|cambia a|quita|desactiva)( el)? (modo|tema) (oscuro|claro)$"#) {
            let quitar = t.hasPrefix("quita") || t.hasPrefix("desactiva")
            let oscuro = t.hasSuffix("oscuro") != quitar
            return AppleScript.ejecutar("tell application \"System Events\" to tell appearance preferences to set dark mode to \(oscuro)") == nil
                ? "No tengo permiso para cambiar el aspecto." : "Modo \(oscuro ? "oscuro" : "claro") puesto."
        }
        if Ordenes.es(t, #"^(sube|baja|pon)(me)?( un poco| mucho)?( el)? brillo"#) {
            guard permisoAccesibilidad() else { return sinAccesibilidad }
            let tope = Ordenes.es(t, "maximo|tope|minimo"), bajar = t.hasPrefix("baja") || t.contains("minimo")
            let veces = tope ? 16 : t.contains("mucho") ? 7 : 3
            for _ in 0..<veces { tecla(bajar ? 145 : 144); try? await Task.sleep(for: .milliseconds(15)) }
            return tope ? "Brillo al \(bajar ? "mínimo" : "máximo")." : bajar ? "Brillo más bajo." : "Más brillo."
        }
        if Ordenes.es(t, #"^(activa|enciende|pon|conecta|desactiva|apaga|quita|desconecta)( el)? (wifi|wi-fi|wi fi)$"#) {
            let encender = Ordenes.es(t, "^(activa|enciende|pon|conecta)")
            let puertos = await Proceso.correr("/usr/sbin/networksetup", ["-listallhardwareports"]) ?? ""
            guard let disp = Ordenes.captura(#"Wi-Fi\s+Device: (\w+)"#, en: puertos),
                  await Proceso.correr("/usr/sbin/networksetup", ["-setairportpower", disp, encender ? "on" : "off"]) != nil
            else { return "No he podido cambiar el wifi." }
            return encender ? "Wifi encendido." : "Wifi apagado."
        }
        // Apple no deja cambiarlos a otras apps: se abre su panel.
        if Ordenes.es(t, #"^(activa|enciende|pon|desactiva|apaga|quita)( el)? bluetooth$"#) {
            abrirAjustes("com.apple.BluetoothSettings")
            return "macOS no me deja cambiar el Bluetooth. Te he abierto el ajuste."
        }
        if Ordenes.es(t, #"^(activa|pon|desactiva|quita)( el)?( modo)? (no molestar|concentracion)$"#) {
            abrirAjustes("com.apple.Focus-Settings.extension")
            return "macOS no me deja cambiar No molestar. Te he abierto el ajuste."
        }
        if Ordenes.es(t, #"^bloquea(r|me)?( la| el)? (pantalla|mac|ordenador|portatil)$"#) {
            guard permisoAccesibilidad() else { return sinAccesibilidad }
            tecla(12, [.maskCommand, .maskControl])
            return "Bloqueado."
        }
        if Ordenes.es(t, #"^apaga la pantalla$"#) {
            Task { try? await Task.sleep(for: .seconds(2)); await Proceso.correr("/usr/bin/pmset", ["displaysleepnow"]) }
            return "Apago la pantalla."
        }
        if let r = estado(t) { return r }
        if Ordenes.es(t, #"que (esta |hace que se )?(calent|calienta|caliente|gasta|consum)"#, #"por que (esta|va) tan (caliente|lento)"#) { return await queGasta() }
        if let r = ventanas(t) { return r }
        if let nombre = Ordenes.captura(#"^(?:cierra|ciérrame|quita)\s+(?:la app |la aplicación |el programa )?(.+)$"#, en: pregunta) { return cerrar(nombre) }
        return await Ficheros.intentar(t)
    }

    // MARK: Accesibilidad y teclas

    static let sinAccesibilidad = "Para eso necesito el permiso de Accesibilidad, en Ajustes del Sistema, Privacidad y seguridad."

    static func permisoAccesibilidad() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func tecla(_ codigo: CGKeyCode, _ modificadores: CGEventFlags = [], a pid: pid_t? = nil) {
        for abajo in [true, false] {
            let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: codigo, keyDown: abajo)
            e?.flags = modificadores
            if let pid { e?.postToPid(pid) } else { e?.post(tap: .cghidEventTap) }
        }
    }

    private static func abrirAjustes(_ panel: String) {
        if let url = URL(string: "x-apple.systempreferences:\(panel)") { NSWorkspace.shared.open(url) }
    }

    // MARK: Estado

    private static func estado(_ t: String) -> String? {
        if Ordenes.es(t, #"(cuanta|que|como (va|esta)) .*bateria"#, #"^bateria$"#) {
            let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
            let fuentes = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
            guard let f = fuentes.first, let d = IOPSGetPowerSourceDescription(info, f)?.takeUnretainedValue() as? [String: Any],
                  let nivel = d[kIOPSCurrentCapacityKey] as? Int else { return "Este Mac no tiene batería." }
            let cargando = d[kIOPSIsChargingKey] as? Bool == true
            let minutos = d[cargando ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return "La batería está al \(nivel) %" + (cargando ? ", cargando" : "")
                + (minutos > 0 ? ". Faltan más o menos \(Temporizadores.decir(minutos * 60)) \(cargando ? "para llenarse" : "para agotarse")" : "") + "."
        }
        if Ordenes.es(t, #"cuanto (espacio|sitio)|espacio (libre|queda)|cuanto disco"#) {
            let v = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
            guard let libre = v?.volumeAvailableCapacityForImportantUsage, let total = v?.volumeTotalCapacity else { return nil }
            return "Quedan \(libre / 1_000_000_000) gigas libres de \(total / 1_000_000_000)."
        }
        return nil
    }

    private static func queGasta() async -> String {
        // ps da la media desde que arrancó cada proceso; top, en su segunda muestra, lo de ahora.
        let salida = await Proceso.correr("/usr/bin/top", ["-l", "2", "-n", "4", "-o", "cpu", "-stats", "cpu,command"]) ?? ""
        let ultimas = salida.components(separatedBy: "%CPU").last?.split(separator: "\n").dropFirst().prefix(3) ?? []
        let lista = ultimas.compactMap { l -> String? in
            let p = l.split(separator: " ", maxSplits: 1)
            guard p.count == 2, let cpu = Double(p[0]), cpu >= 3 else { return nil }
            let nombre = p[1].trimmingCharacters(in: .whitespaces)
            return "\(nombre == "WindowServer" ? "el dibujo de la pantalla" : nombre), con un \(Int(cpu)) %"
        }
        return lista.isEmpty ? "Ahora mismo nada está gastando mucho procesador." : "Lo que más procesador gasta ahora: " + lista.joined(separator: "; ") + "."
    }

    // MARK: Apps y ventanas

    private static func appAbierta(_ nombre: String) -> NSRunningApplication? {
        let b = Apps.normalizar(nombre)
        let abiertas = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        func nombres(_ a: NSRunningApplication) -> [String] {
            [a.localizedName, a.bundleURL.flatMap(Apps.nombreEnEspanol), a.bundleURL?.deletingPathExtension().lastPathComponent]
                .compactMap { $0.map(Apps.normalizar) }
        }
        return abiertas.first { nombres($0).contains(b) } ?? abiertas.first { nombres($0).contains { $0.hasPrefix(b) } }
    }

    /// Con `terminate`, como ⌘Q: si hay algo sin guardar, la app pregunta.
    private static func cerrar(_ nombre: String) -> String? {
        guard let app = appAbierta(nombre) else { return Apps.buscar(nombre) == nil ? nil : "\(nombre) no está abierta." }
        app.terminate()
        return "Cierro \(app.localizedName ?? nombre)."
    }

    private static func ventanas(_ t: String) -> String? {
        let patron = #"^(?:pon|mueve|coloca|manda|maximiza|minimiza|centra)\s*(?:la ventana(?: de)?|esta ventana|esto)?\s*(.*?)\s*(?:a la izquierda|a la derecha|en el centro|a pantalla completa|en grande)?$"#
        let sitio = Ordenes.es(t, "a la izquierda$") ? "izquierda" : Ordenes.es(t, "a la derecha$") ? "derecha"
            : Ordenes.es(t, "^centra|en el centro$") ? "centro" : Ordenes.es(t, "^maximiza|en grande$") ? "todo" : Ordenes.es(t, "^minimiza") ? "minimizar" : nil
        guard let sitio, let nombre = Ordenes.captura(patron, en: t) else { return nil }
        guard let app = nombre.isEmpty ? NSWorkspace.shared.frontmostApplication : appAbierta(nombre) else { return nil }
        guard permisoAccesibilidad() else { return sinAccesibilidad }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var v: AnyObject?
        if AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &v) != .success {
            AXUIElementCopyAttributeValue(ax, kAXMainWindowAttribute as CFString, &v)
        }
        guard let v, let pantalla = NSScreen.main, let primera = NSScreen.screens.first else { return "\(app.localizedName ?? "Esa app") no tiene ninguna ventana." }
        let ventana = v as! AXUIElement
        if sitio == "minimizar" {
            AXUIElementSetAttributeValue(ventana, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return "Minimizada."
        }
        var r = pantalla.visibleFrame
        switch sitio {
        case "izquierda": r.size.width /= 2
        case "derecha": r.size.width /= 2; r.origin.x += r.width
        case "centro": r = r.insetBy(dx: r.width * 0.17, dy: r.height * 0.1)
        default: break
        }
        // Accesibilidad cuenta desde arriba; AppKit, desde abajo.
        var origen = CGPoint(x: r.minX, y: primera.frame.maxY - r.maxY), tam = r.size
        for _ in 0..<2 { // dos veces: algunas apps recortan el tamaño antes de moverse
            AXUIElementSetAttributeValue(ventana, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origen)!)
            AXUIElementSetAttributeValue(ventana, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &tam)!)
        }
        app.activate()
        return "Hecho."
    }
}

// MARK: - Ficheros

enum Ficheros {
    /// "abre el último PDF", "abre el pdf que descargué ayer", "busca el archivo presupuesto".
    static func intentar(_ t: String) async -> String? {
        guard Ordenes.es(t, #"^(abre|abreme|busca|buscame|ensename|donde esta) .*\b(pdf|archivo|fichero|documento|foto|imagen|captura|descarga|video|hoja de calculo|presentacion|word|excel)s?\b"#) else { return nil }
        let tipo: UTType? = Ordenes.es(t, "pdf") ? .pdf : Ordenes.es(t, "foto|imagen|captura") ? .image : Ordenes.es(t, "video") ? .movie
            : Ordenes.es(t, "hoja|excel") ? .spreadsheet : Ordenes.es(t, "presentacion") ? .presentation : nil
        let deCuando = Ordenes.es(t, "ayer") ? Calendar.current.date(byAdding: .day, value: -1, to: Date()) : Ordenes.es(t, "hoy") ? Date() : nil
        let relleno: Set<String> = ["abre", "abreme", "busca", "buscame", "ensename", "donde", "esta", "pdf", "archivo", "fichero", "documento", "foto",
            "imagen", "captura", "pantalla", "descarga", "descargas", "video", "hoja", "calculo", "presentacion", "word", "excel", "ultimo", "ultima", "descargue",
            "descargado", "baje", "ayer", "hoy", "mas", "reciente", "he", "se", "llama", "llamado", "llamada", "hice", "sobre"]
        let nombre = Texto.palabras(t).subtracting(relleno)
        guard !nombre.isEmpty || tipo != nil || Ordenes.es(t, "ultim|descarg") else { return nil }

        var urls: [URL] = []
        if nombre.isEmpty {
            for c in [URL.downloadsDirectory, .desktopDirectory] {
                urls += (try? FileManager.default.contentsOfDirectory(at: c, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            }
        } else {
            let filtro = nombre.map { "kMDItemFSName == \"*\($0)*\"cd" }.joined(separator: " && ")
            urls = (await Proceso.correr("/usr/bin/mdfind", ["-onlyin", NSHomeDirectory(), filtro]) ?? "")
                .split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter { !$0.path.contains("/Library/") && !$0.path.contains("/.") }
        }
        let claves: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .contentTypeKey]
        let candidatos = urls.compactMap { u -> (url: URL, fecha: Date, tipo: UTType)? in
            guard let v = try? u.resourceValues(forKeys: claves), let f = v.addedToDirectoryDate ?? v.contentModificationDate, let ty = v.contentType else { return nil }
            if let tipo, !ty.conforms(to: tipo) { return nil }
            if let deCuando, !Calendar.current.isDate(f, inSameDayAs: deCuando) { return nil }
            return (u, f, ty)
        }.sorted { $0.fecha > $1.fecha }
        guard let mejor = candidatos.first else { return "No encuentro ningún archivo así." }
        // Solo se abren documentos; instaladores, scripts y apps se enseñan en el Finder, no se ejecutan.
        let seguros: [UTType] = [.pdf, .image, .audiovisualContent, .plainText, .rtf, .spreadsheet, .presentation, .epub]
        let office = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "odt"].contains(mejor.url.pathExtension.lowercased())
        let abrible = (office || seguros.contains { mejor.tipo.conforms(to: $0) }) && !mejor.tipo.conforms(to: .script) && !mejor.tipo.conforms(to: .executable)
        if abrible && t.hasPrefix("abre") { NSWorkspace.shared.open(mejor.url) } else { NSWorkspace.shared.activateFileViewerSelecting([mejor.url]) }
        let otros = nombre.isEmpty ? 0 : candidatos.count - 1
        return "\(abrible && t.hasPrefix("abre") ? "Abro" : "Te lo enseño en el Finder:") \(mejor.url.deletingPathExtension().lastPathComponent)."
            + (otros > 0 ? " Hay \(otros) más que encajan; este es el más reciente." : "")
    }
}
