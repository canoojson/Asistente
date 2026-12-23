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
    @State private var nombre = Nombre.actual

    var body: some View {
        Form {
            Section {
                KeyboardShortcuts.Recorder("Mantener para hablar", name: .hablar)
                KeyboardShortcuts.Recorder("Escribirle", name: .escribir)
            } footer: {
                Text("La tecla 🎤 equivale a F13.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("Seguir la conversación", isOn: $estado.seguirHablando)
            } footer: {
                Text("Mientras te contesta puedes cortarle hablando, y al acabar te escucha unos segundos más. Di «gracias» o «nada más» para terminar.")
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Nombre", text: $nombre, prompt: Text("Asistente"))
                    .onSubmit { estado.nombre = nombre }
                    .onAppear { nombre = Nombre.actual }
                if nombre != Nombre.actual {
                    Button("Guardar el nombre") { estado.nombre = nombre; nombre = Nombre.actual }
                } else if Nombre.esPropio {
                    Button("Enséñale a reconocerlo") { estado.aprenderNombre() }.disabled(estado.aprendiendoNombre)
                }
                if let a = estado.aprendizaje { Text(a).foregroundStyle(.secondary) }
            } footer: {
                Text("Atenderá a «oye» y su nombre, además de a «oye, asistente». Si no lo reconoce, enséñale: lo dices tres veces.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Contestar cuando le llames", isOn: $estado.manosLibres)
            } footer: {
                Text("El micrófono queda siempre abierto y gasta algo más de batería. Todo se procesa en este Mac, y lo que se oye antes de la palabra no se guarda.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Guardar el audio de lo que le dices", isOn: $estado.guardarAudio)
                HStack {
                    Button("Abrir la carpeta") { NSWorkspace.shared.open(Diagnostico.crear("audio").deletingLastPathComponent()) }
                    Button("Borrar los audios") { Grabadora.borrarTodo() }
                }
            } header: { Text("Diagnóstico") } footer: {
                Text("Para averiguar por qué entiende mal algo. Los audios no salen de este Mac y se borran a los siete días, salvo los de los fallos que apuntes con «Esto ha ido mal». Si atiende por el nombre, incluye los tres segundos anteriores.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}
