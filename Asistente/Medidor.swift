//
//  Medidor.swift
//  Asistente
//
//  Volumen del momento (0…1), del micro o de la voz. Lo escribe el hilo de audio y lo lee
//  la animación en cada fotograma, sin pasar por el MainActor.
//

import AVFoundation
import Synchronization

nonisolated final class Medidor: Sendable {
    private let nivel = Mutex<Float>(0)
    private let maximo = Mutex<Float>(0)
    private let llegada = Mutex<Date?>(nil)

    /// Cuándo llegó el último trozo que no fuera silencio absoluto (un micro muerto da ceros o nada).
    var ultimoSonido: Date? { llegada.withLock { $0 } }

    /// Lo más alto desde el último `reiniciar`: si es 0, no ha llegado sonido.
    var pico: Float { maximo.withLock { $0 } }
    func reiniciar() { valor = 0; maximo.withLock { $0 = 0 }; llegada.withLock { $0 = nil } }

    var valor: Float {
        get { nivel.withLock { $0 } }
        set { nivel.withLock { $0 = newValue } }
    }

    func medir(_ buffer: AVAudioPCMBuffer) {
        guard let muestras = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let n = Int(buffer.frameLength)
        var suma: Float = 0
        for i in 0..<n { suma += muestras[i * buffer.stride] * muestras[i * buffer.stride] }
        if suma > 0 { llegada.withLock { $0 = Date() } }
        // El oído va en decibelios: de -50 dB (silencio) a -12 dB (voz fuerte).
        let db = 20 * log10(max((suma / Float(n)).squareRoot(), 1e-6))
        let nuevo = min(max((db + 50) / 38, 0), 1)
        valor = nuevo
        maximo.withLock { $0 = max($0, nuevo) }
    }
}
