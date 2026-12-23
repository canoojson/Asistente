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
                Text("\(Nombre.actual): \(estado.ultimaRespuesta)")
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
            Button("Escribirle…") { estado.escribir() }
            Button("Ajustes…") { VentanaAjustes.abrir(estado) }
                .keyboardShortcut(",")
            Toggle("Abrir al iniciar sesión", isOn: $estado.abrirAlIniciar)
            Button(Spotify.configurado ? "Claves de Spotify… (puestas)" : "Claves de Spotify… (opcional)") {
                Spotify.pedirCredenciales()
            }
            Button(ConfigBusqueda.configurado ? "Configurar búsqueda web… (Brave)" : "Configurar búsqueda web… (solo Wikipedia)") {
                ConfigBusqueda.pedirClave()
            }
            Picker("Voz", selection: $estado.vozElegida) {
                ForEach(VozNeural.voces, id: \.id) { Text($0.nombre).tag($0.id) }
            }
            Button("Ciudad para el tiempo…") { Tiempo.pedirCiudad() }
            Button("Extensiones…") { Extensiones.ensenarCarpeta() }
            Button("Ver registro") { Registro.ensenar() }
            Button("Esto ha ido mal…") { Fallos.preguntarYGuardar() }
                .disabled(estado.ultimaPregunta.isEmpty)
            Divider()
            Button("Salir") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }
}
