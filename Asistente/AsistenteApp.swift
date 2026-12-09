//
//  AsistenteApp.swift
//  Asistente
//
//

import SwiftUI

@main
struct AsistenteApp: App {
    @State private var estado: AppState

    init() {
        setvbuf(stdout, nil, _IOLBF, 0) // los print salen al momento aunque no haya terminal
        _estado = State(initialValue: AppState())
    }

    var body: some Scene {
        MenuBarExtra("Asistente", systemImage: estado.fase.icono) {
            Text(estado.fase.texto)
            if !estado.ultimaPregunta.isEmpty {
                Divider()
                Text("Tú: \(estado.ultimaPregunta)")
            }
            if !estado.ultimaRespuesta.isEmpty {
                Text("Asistente: \(estado.ultimaRespuesta)")
                    .lineLimit(6)
                if let motor = estado.ultimoMotor {
                    Text("Ha contestado: \(motor.rawValue)")
                }
            }
            if estado.fase == .hablando || estado.fase == .pensando {
                Button("Callar") { estado.callar() }
                    .keyboardShortcut(".")
            }
            Divider()
            Text("Modelo grande: \(estado.estadoModeloGrande)")
            Toggle("Abrir al iniciar sesión", isOn: $estado.abrirAlIniciar)
            Button(Spotify.configurado ? "Configurar Spotify… (listo)" : "Configurar Spotify…") {
                Spotify.pedirCredenciales()
            }
            Divider()
            Button("Salir") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
