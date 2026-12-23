//
//  Ajustes.swift
//  Asistente
//
//  Ventana de ajustes: teclas y palabra de activación.
//

import AppKit
import KeyboardShortcuts
import SwiftUI

enum VentanaAjustes {
    private static var ventana: NSWindow?

    static func abrir(_ estado: AppState) {
        if ventana == nil {
            let v = NSWindow(contentViewController: NSHostingController(rootView: VistaAjustes(estado: estado)))
            v.title = "Ajustes del asistente"
            v.styleMask = [.titled, .closable]
            v.isReleasedWhenClosed = false
            v.center()
            ventana = v
        }
        NSApp.activate()
        ventana?.makeKeyAndOrderFront(nil)
    }
}

private struct VistaAjustes: View {
    @Bindable var estado: AppState

    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Mantener para hablar", name: .hablar)
                KeyboardShortcuts.Recorder("Escribirle", name: .escribir)
            } footer: {
                Text("La tecla 🎤 equivale a F13.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("Contestar a «Oye, asistente»", isOn: $estado.manosLibres)
            } footer: {
                Text("El micrófono queda siempre abierto y gasta algo más de batería. Todo se procesa en este Mac, y lo que se oye antes de la palabra no se guarda.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}
