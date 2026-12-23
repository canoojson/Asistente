//
//  Voz.swift
//  Asistente
//
//  Lee en voz alta las respuestas, todo en local:
//   - Voz neuronal (VozNeural, Pocket TTS "paul") cuando está lista: frase a frase,
//     generando la siguiente mientras suena la anterior.
//   - AVSpeechSynthesizer de respaldo (mientras se descarga la neuronal o si falla).
//

import AVFoundation

final class Voz: NSObject, AVSpeechSynthesizerDelegate {
    /// Volumen de lo que está sonando y parte del texto ya leída (0…1), para la isla.
    var medidor = Medidor()
    var alAvanzar: (Double) -> Void = { _ in }

    // MARK: Voz neuronal

    private let neural = VozNeural()
    private let motor = AVAudioEngine()
    private let reproductor = AVAudioPlayerNode()
    private var formato: AVAudioFormat?
    /// Cambia en cada `decir`/`callar`: los avisos de buffers de un turno anterior se ignoran.
    private var turno = 0
    private var pendientes = 0
    private var alVaciarse: CheckedContinuation<Void, Never>?

    // MARK: Voz de Apple (respaldo)

    private let sintetizador = AVSpeechSynthesizer()
    private var alTerminar: CheckedContinuation<Void, Never>?
    private var fraseActual: AVSpeechUtterance?

    /// La mejor voz en castellano de España instalada: premium > mejorada > normal.
    private let vozApple: AVSpeechSynthesisVoice? = {
        let espanolas = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "es-ES" }
        return espanolas.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "es-ES")
    }()

    override init() {
        super.init()
        sintetizador.delegate = self
        motor.attach(reproductor)
    }

    func cambiarNeural(a voz: String) async throws { try await neural.cambiar(a: voz) }

    /// Descarga (la primera vez) y carga la voz neuronal. Hasta entonces se usa la de Apple.
    func prepararNeural() async {
        await neural.preparar()
        guard await neural.lista else { return }
        let formato = AVAudioFormat(standardFormatWithSampleRate: Double(await neural.sampleRate), channels: 1)!
        self.formato = formato
        motor.connect(reproductor, to: motor.mainMixerNode, format: formato)
        do {
            try Self.medir(reproductor, formato: formato, con: medidor)
        } catch {
            print("Sin ondas para la voz: \(error)")
        }
    }

    /// Fuera del MainActor: el bloque del tap se ejecuta en el hilo de audio.
    nonisolated private static func medir(_ nodo: AVAudioNode, formato: AVAudioFormat, con medidor: Medidor) throws {
        try nodo.installAudioTap(onBus: 0, bufferSize: 1024, format: formato) { lectura, _ in
            medidor.medir(AVAudioPCMBuffer(copying: lectura))
        }
    }

    /// Dice el texto y vuelve cuando ha terminado (o cuando alguien lo calla).
    func decir(_ texto: String) async {
        callar()
        if formato != nil, await decirNeural(texto) { return }
        await decirApple(texto)
    }

    func callar() {
        turno += 1
        // Voz neuronal: parar suelta los buffers pendientes; despertamos a quien espera.
        reproductor.stop()
        pendientes = 0
        medidor.valor = 0
        alVaciarse?.resume()
        alVaciarse = nil
        // Voz de Apple.
        if sintetizador.isSpeaking {
            sintetizador.stopSpeaking(at: .immediate)
        }
        terminar(fraseActual)
    }

    // MARK: Neuronal

    /// false si no ha podido (y hay que tirar de la voz de Apple).
    private func decirNeural(_ texto: String) async -> Bool {
        guard let formato else { return false }
        let miTurno = turno
        let frases = VozNeural.frases(VozNeural.paraVoz(texto))
        var algoDicho = false
        let total = max(frases.reduce(0) { $0 + $1.count }, 1)
        var leidas = 0
        for frase in frases {
            let muestras: [Float]
            do {
                let t0 = Date()
                muestras = try await neural.generar(frase)
                print("🗣️ \(String(format: "%.1f", Date().timeIntervalSince(t0))) s para \(String(format: "%.1f", Double(muestras.count) / formato.sampleRate)) s: \(frase)")
            } catch is CancellationError {
                return true
            } catch {
                print("La voz neuronal falló (\(error)); sigo con la de Apple")
                if algoDicho { await esperarFin(miTurno) }
                guard turno == miTurno else { return true }
                await decirApple(frases.drop { $0 != frase }.joined(separator: " "))
                return true
            }
            guard turno == miTurno, !Task.isCancelled else { return true }
            guard !muestras.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: formato,
                                                                   frameCapacity: AVAudioFrameCount(muestras.count))
            else { continue }
            buffer.frameLength = buffer.frameCapacity
            muestras.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: muestras.count) }

            if !motor.isRunning {
                do { try motor.start() } catch {
                    print("No arranca el audio: \(error)")
                    return false
                }
            }
            pendientes += 1
            leidas += frase.count
            let avance = Double(leidas) / Double(total)
            reproductor.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
                Task { @MainActor in self.bufferTerminado(miTurno, avance: avance) } // Voz vive lo que la app
            }
            if !reproductor.isPlaying { reproductor.play() }
            algoDicho = true
        }
        await esperarFin(miTurno)
        return true
    }

    private func esperarFin(_ miTurno: Int) async {
        guard turno == miTurno, pendientes > 0 else { return }
        await withCheckedContinuation { alVaciarse = $0 }
    }

    private func bufferTerminado(_ deTurno: Int, avance: Double) {
        guard deTurno == turno else { return }
        alAvanzar(avance)
        pendientes = max(pendientes - 1, 0)
        if pendientes == 0 {
            medidor.valor = 0
            alVaciarse?.resume()
            alVaciarse = nil
        }
    }

    // MARK: Apple

    private func decirApple(_ texto: String) async {
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = vozApple
        frase.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        await withCheckedContinuation { continuacion in
            alTerminar = continuacion
            fraseActual = frase
            sintetizador.speak(frase)
        }
    }

    /// Solo despierta a quien espera si el aviso es de la frase que sonaba ahora
    /// (el aviso de una frase cancelada puede llegar tarde, cuando ya suena otra).
    private func terminar(_ frase: AVSpeechUtterance?) {
        guard let frase, frase === fraseActual else { return }
        fraseActual = nil
        alTerminar?.resume()
        alTerminar = nil
    }

    // El delegado puede llegar desde otro hilo: saltamos al MainActor.
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        nonisolated(unsafe) let u = u
        Task { @MainActor in terminar(u) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        nonisolated(unsafe) let u = u
        Task { @MainActor in terminar(u) }
    }
}
