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
    private(set) var authorizationRequests = 0
    func requestAuthorization() { authorizationRequests += 1 }
    func add(_ request: UNNotificationRequest) { added.append(request) }
    func removePending(ids: [String]) { removed.append(ids) }
}

@MainActor final class FakeSink: GuidedWorkoutSink {
    private(set) var records: [LoggedHold] = []
    private(set) var finishedAt: Date?
    private(set) var discarded = false
    var workoutToReturn: Workout?
    var hasLoggedSets: Bool { !records.isEmpty }
    func record(_ hold: LoggedHold) { records.append(hold) }
    func finish(endedAt: Date) throws -> Workout? { finishedAt = endedAt; return workoutToReturn }
    func discard() { discarded = true }
}

@MainActor final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@MainActor final class FinishedBox {
    var workout: Workout?
    var discarded = 0
    var awake: [Bool] = []
}
