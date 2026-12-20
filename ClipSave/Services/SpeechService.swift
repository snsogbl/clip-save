import AppKit
import Foundation

@MainActor
final class SpeechService: NSObject, NSSpeechSynthesizerDelegate {
    static let shared = SpeechService()

    var onStarted: (() -> Void)?
    var onFinished: (() -> Void)?
    var onStopped: (() -> Void)?

    private var synthesizer: NSSpeechSynthesizer?
    private var isStopping = false
    private(set) var isPlaying = false

    private override init() {
        super.init()
    }

    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isPlaying { stop() }
        let synth = NSSpeechSynthesizer()
        synth.delegate = self
        synthesizer = synth
        isStopping = false
        isPlaying = true
        let started = synth.startSpeaking(trimmed)
        if started {
            onStarted?()
        } else {
            isPlaying = false
            onStopped?()
        }
    }

    func stop() {
        guard let synth = synthesizer, isPlaying else { return }
        isStopping = true
        synth.stopSpeaking()
        isPlaying = false
        synthesizer = nil
        onStopped?()
    }

    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.synthesizer === sender else { return }
            self.synthesizer = nil
            self.isPlaying = false
            if self.isStopping {
                self.isStopping = false
                self.onStopped?()
            } else {
                self.onFinished?()
            }
        }
    }
}
