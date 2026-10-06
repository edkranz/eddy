@preconcurrency import AVFoundation
import Foundation

@MainActor
protocol AudioSessionControlling: AnyObject {
    func configureForVoicePrompts() throws
    func setActive(_ active: Bool, notifyOthers: Bool) throws
}

/// `.playback` keeps cues audible with the silent switch on. The `.voicePrompt` mode is meant for spoken prompts.
/// `.duckOthers` lowers music while we speak. `.interruptSpokenAudioAndMixWithOthers` pauses podcasts instead of talking over them.
@MainActor
final class SystemAudioSession: AudioSessionControlling {
    func configureForVoicePrompts() throws {
        try AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    func setActive(_ active: Bool, notifyOthers: Bool) throws {
        try AVAudioSession.sharedInstance().setActive(active, options: notifyOthers ? [.notifyOthersOnDeactivation] : [])
    }
}

@MainActor
protocol SpeechOutput: AnyObject {
    var onIdle: (@MainActor () -> Void)? { get set }
    var isSpeaking: Bool { get }
    func speak(_ text: String)
    func stop()
}

@MainActor
final class SystemSpeechOutput: NSObject, SpeechOutput {
    private let synthesizer = AVSpeechSynthesizer()
    /// Utterances queued and not yet finished or cancelled. Tracked by identity, not a counter, so a late
    /// `didCancel` from `stop()` cannot mark a newer utterance as done (which would release the session while
    /// it speaks and leave the music ducked).
    private var pending: Set<ObjectIdentifier> = []
    var onIdle: (@MainActor () -> Void)?
    var isSpeaking: Bool { !pending.isEmpty }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.postUtteranceDelay = 0.1
        pending.insert(ObjectIdentifier(utterance))
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        pending.removeAll()
        onIdle?()
    }

    fileprivate func utteranceEnded(_ id: ObjectIdentifier) {
        guard pending.remove(id) != nil else { return }
        if pending.isEmpty { onIdle?() }
    }
}

extension SystemSpeechOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(id) }
    }
}

/// Activates the audio session only while speaking, so music is ducked during a cue and restored between cues.
@MainActor
final class GuidedCueSpeaker {
    private let session: AudioSessionControlling
    private let output: SpeechOutput
    private var configured = false
    private(set) var isSessionActive = false
    var isMuted = false

    init(session: AudioSessionControlling, output: SpeechOutput) {
        self.session = session
        self.output = output
        output.onIdle = { [weak self] in self?.deactivate() }
    }

    convenience init() {
        self.init(session: SystemAudioSession(), output: SystemSpeechOutput())
    }

    func prepare() {
        guard !configured else { return }
        configured = (try? session.configureForVoicePrompts()) != nil
    }

    func say(_ text: String) {
        guard !isMuted else { return }
        if !isSessionActive {
            // The category is applied again before every activation: between cues the session is released, and
            // `SoundEffects` may have switched the shared session to `.ambient` for a pop (a GTG tick, a logged
            // set). Cues must still duck music and sound with the silent switch on.
            prepare()
            do {
                try session.setActive(true, notifyOthers: false)
                isSessionActive = true
            } catch {
                return
            }
        }
        output.speak(text)
    }

    func stopAll() {
        output.stop()
        deactivate()
    }

    private func deactivate() {
        guard isSessionActive, !output.isSpeaking else { return }
        try? session.setActive(false, notifyOthers: true)
        isSessionActive = false
        configured = false   // the next cue configures again (see `say`)
    }
}
