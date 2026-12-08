//
//  Voz.swift
//  Asistente
//
//  Lee en voz alta las respuestas con AVSpeechSynthesizer (todo local).
//

import AVFoundation

final class Voz: NSObject, AVSpeechSynthesizerDelegate {
    private let sintetizador = AVSpeechSynthesizer()
    private var alTerminar: CheckedContinuation<Void, Never>?

    /// La mejor voz en castellano de España instalada: premium > mejorada > normal.
    /// Para que suene bien, descarga una voz "mejorada" o "premium" en
    /// Ajustes del Sistema > Accesibilidad > Contenido leído > Voz del sistema > Gestionar voces.
    private let voz: AVSpeechSynthesisVoice? = {
        let espanolas = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "es-ES" }
        return espanolas.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "es-ES")
    }()

    private var fraseActual: AVSpeechUtterance?

    override init() {
        super.init()
        sintetizador.delegate = self
    }

    /// Dice el texto y vuelve cuando ha terminado (o cuando alguien lo calla).
    func decir(_ texto: String) async {
        callar()
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = voz
        frase.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        await withCheckedContinuation { continuacion in
            alTerminar = continuacion
            fraseActual = frase
            sintetizador.speak(frase)
        }
    }

    func callar() {
        if sintetizador.isSpeaking {
            sintetizador.stopSpeaking(at: .immediate)
        }
        terminar(fraseActual)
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
