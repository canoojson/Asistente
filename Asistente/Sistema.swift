//
//  Sistema.swift
//  Asistente
//
//  Ajustes de sistema que antes había que hacer a mano:
//   - una sola instancia de la app (una huérfana robaba el atajo),
//   - el remapeo de la tecla 🎤 a F13 (hidutil se pierde al reiniciar),
//   - abrir al iniciar sesión.
//

import AppKit
import ServiceManagement

enum Sistema {
    /// Cierra otras copias de la app que sigan abiertas (p. ej. una lanzada antes desde Xcode).
    /// Gana la más nueva, que es la que acabas de abrir.
    ///
    /// Espera a que mueran de verdad: macOS solo deja registrar F13 a una app a la vez, y si
    /// registramos el atajo mientras la vieja sigue viva, el registro falla en silencio y al
    /// cerrarse la vieja nadie se queda la tecla (suena el pitido de "tecla no válida").
    static func quedarmeSolo() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let yo = NSRunningApplication.current.processIdentifier
        let otras = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != yo }
        for otra in otras {
            print("Cerrando otra instancia (pid \(otra.processIdentifier))")
            otra.terminate()
        }
        let pids = otras.map(\.processIdentifier)
        let limite = Date().addingTimeInterval(3)
        while pids.contains(where: { kill($0, 0) == 0 }) {
            if Date() > limite {
                otras.forEach { $0.forceTerminate() }
                Thread.sleep(forTimeInterval: 0.3)
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    /// Tecla de dictado/🎤 (página consumer 0x0C, uso 0xCF) → F13 (0x68).
    /// Es lo mismo que hacíamos con hidutil a mano; al hacerlo la app al arrancar
    /// (y arrancando ella al iniciar sesión) sobrevive a los reinicios.
    static func remapearTeclaMicro() {
        let mapeo = #"{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0xC000000CF,"HIDKeyboardModifierMappingDst":0x700000068}]}"#
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        proceso.arguments = ["property", "--set", mapeo]
        proceso.standardOutput = FileHandle.nullDevice
        do {
            try proceso.run()
        } catch {
            print("No pude remapear la tecla 🎤: \(error)")
        }
    }

    static var abrirAlIniciar: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                print("No pude cambiar el arranque al iniciar sesión: \(error)")
            }
        }
    }
}
