//
//  Registro.swift
//  Asistente
//
//  Todo lo que se imprime queda también en ~/Library/Logs/Asistente/asistente.log, con la hora.
//  No sale del Mac, pero incluye lo que dices y lo que se contesta: solo lo puede leer tu usuario.
//

import AppKit
import Synchronization

/// Tapa al `print` de Swift en toda la app, para no tener que cambiar cada aviso.
nonisolated func print(_ cosas: Any...) {
    let texto = cosas.map { String(describing: $0) }.joined(separator: " ")
    Swift.print(texto)
    Registro.apuntar(texto)
}

nonisolated enum Registro {
    static let fichero = URL.libraryDirectory.appending(path: "Logs/Asistente/asistente.log")
    private static let maximoBytes = 2_000_000
    private static let salida = Mutex<FileHandle?>(abrir())

    /// Lo último, a mano para acompañar a un fallo apuntado.
    private static let recientes = Mutex<[(Date, String)]>([])

    static func lineas(desde: Date) -> [String] {
        recientes.withLock { $0.filter { $0.0 >= desde }.map { "\($0.0.formatted(.dateTime.hour().minute().second()))  \($0.1)" } }
    }

    static func apuntar(_ texto: String) {
        recientes.withLock { r in
            r.append((Date(), texto))
            if r.count > 300 { r.removeFirst(100) }
        }
        let hora = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                              timeZone: .current, calendar: .current))
        salida.withLock { try? $0?.write(contentsOf: Data("\(hora)  \(texto)\n".utf8)) }
    }

    /// Al arrancar, si ha crecido mucho, el anterior pasa a asistente.anterior.log.
    private static func abrir() -> FileHandle? {
        // Las pruebas desde el terminal no se mezclan con lo que se le pregunta de verdad.
        guard !CommandLine.arguments.contains(where: { ["--contestar", "--probar-lectura", "--probar-voces", "--probar-eco", "--bateria"].contains($0) }) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: fichero.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let tamano = try? fichero.resourceValues(forKeys: [.fileSizeKey]).fileSize, tamano > maximoBytes {
            let anterior = fichero.deletingLastPathComponent().appending(path: "asistente.anterior.log")
            try? fm.removeItem(at: anterior)
            try? fm.moveItem(at: fichero, to: anterior)
        }
        if !fm.fileExists(atPath: fichero.path) {
            fm.createFile(atPath: fichero.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let mango = try? FileHandle(forWritingTo: fichero)
        _ = try? mango?.seekToEnd()
        return mango
    }

    @MainActor static func ensenar() { NSWorkspace.shared.open(fichero) }
}
