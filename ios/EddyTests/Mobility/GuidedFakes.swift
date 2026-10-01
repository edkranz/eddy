import Foundation
import UserNotifications
@testable import Eddy

struct ActiveCall: Equatable {
    let active: Bool
    let notifyOthers: Bool
}

@MainActor final class FakeAudioSession: AudioSessionControlling {
    var configureCalls = 0
    var activeCalls: [ActiveCall] = []
    var failActivation = false
    func configureForVoicePrompts() throws { configureCalls += 1 }
    func setActive(_ active: Bool, notifyOthers: Bool) throws {
        if active && failActivation { throw NSError(domain: "FakeAudioSession", code: 1) }
        activeCalls.append(ActiveCall(active: active, notifyOthers: notifyOthers))
    }
}

@MainActor final class FakeSpeechOutput: SpeechOutput {
    var onIdle: (@MainActor () -> Void)?
    private(set) var isSpeaking = false
    private(set) var spoken: [String] = []
    private(set) var stopCalls = 0
    func speak(_ text: String) { spoken.append(text); isSpeaking = true }
    func stop() { stopCalls += 1; isSpeaking = false }
    func finishSpeaking() { isSpeaking = false; onIdle?() }
}

@MainActor final class FakeNotifications: NotificationScheduling {
    private(set) var added: [UNNotificationRequest] = []
    private(set) var removed: [[String]] = []
    func add(_ request: UNNotificationRequest) { added.append(request) }
    func removePending(ids: [String]) { removed.append(ids) }
}
