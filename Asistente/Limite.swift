//
//  Limite.swift
//  Asistente
//

import Foundation

/// Espera a la tarea como mucho `limite`; nil si no llega a tiempo o falla.
/// Vuelve aunque la tarea no haga caso a la cancelación (por eso no vale un TaskGroup).
@MainActor
func conLimite<T: Sendable>(_ limite: Duration, _ tarea: Task<T, any Error>) async -> T? {
    let (flujo, continuacion) = AsyncStream<T?>.makeStream()
    let espera = Task { continuacion.yield(try? await tarea.value); continuacion.finish() }
    let reloj = Task {
        try? await Task.sleep(for: limite)
        guard !Task.isCancelled else { return }
        tarea.cancel()
        continuacion.yield(nil)
        continuacion.finish()
    }
    defer { espera.cancel(); reloj.cancel() }
    for await valor in flujo { return valor }
    return nil
}
