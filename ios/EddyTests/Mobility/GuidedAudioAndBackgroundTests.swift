import AVFoundation
import Foundation
import Testing
import UserNotifications
@testable import Eddy

@MainActor @Suite struct GuidedAudioAndBackgroundTests {
    @Test func systemSessionUsesPlaybackVoicePromptAndDucks() throws {
        try SystemAudioSession().configureForVoicePrompts()
        let session = AVAudioSession.sharedInstance()
        #expect(session.category == .playback)
        #expect(session.mode == .voicePrompt)
        #expect(session.categoryOptions.contains(.duckOthers))
        #expect(session.categoryOptions.contains(.interruptSpokenAudioAndMixWithOthers))
    }

    @Test func sayConfiguresActivatesOnceAndSpeaks() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.say("Switch sides.")
        speaker.say("10 seconds")
        #expect(session.configureCalls == 1)
        #expect(session.activeCalls == [ActiveCall(active: true, notifyOthers: false)])
        #expect(output.spoken == ["Switch sides.", "10 seconds"])
        #expect(speaker.isSessionActive)
    }

    @Test func deactivatesWithNotifyOthersWhenSpeechGoesIdle() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.say("Go.")
        output.finishSpeaking()
        #expect(session.activeCalls == [ActiveCall(active: true, notifyOthers: false), ActiveCall(active: false, notifyOthers: true)])
        #expect(!speaker.isSessionActive)
        speaker.say("Rest. Next: Cat-Cow.")
        #expect(session.activeCalls.last == ActiveCall(active: true, notifyOthers: false))
    }

    /// Sound effects switch the shared session to `.ambient` between cues, so each new activation configures the
    /// voice-prompt category again (and only then, not for every cue while it stays active).
    @Test func everyActivationConfiguresTheVoicePromptCategoryAgain() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.say("Go.")
        speaker.say("10 seconds")
        #expect(session.configureCalls == 1)
        output.finishSpeaking()
        speaker.say("Rest.")
        #expect(session.configureCalls == 2)
    }

    @Test func mutedSpeakerStaysSilentAndNeverTouchesTheSession() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.isMuted = true
        speaker.say("Go.")
        #expect(output.spoken.isEmpty)
        #expect(session.activeCalls.isEmpty)
    }

    @Test func failedActivationSkipsTheUtterance() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        session.failActivation = true
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.say("Go.")
        #expect(output.spoken.isEmpty)
        #expect(!speaker.isSessionActive)
    }

    @Test func stopAllStopsSpeechAndReleasesTheSession() {
        let session = FakeAudioSession(), output = FakeSpeechOutput()
        let speaker = GuidedCueSpeaker(session: session, output: output)
        speaker.say("Go.")
        speaker.stopAll()
        #expect(output.stopCalls == 1)
        #expect(session.activeCalls.last == ActiveCall(active: false, notifyOthers: true))
    }

    @Test func backgroundRequestsSkipPastBoundariesAndUsePrefixedIds() {
        let now = t0
        let requests = GuidedBackgroundCues.requests(for: [
            .init(fireAt: now.addingTimeInterval(0.5), text: "too soon"),
            .init(fireAt: now.addingTimeInterval(10), text: "Switch sides."),
            .init(fireAt: now.addingTimeInterval(40), text: "Routine complete."),
        ], now: now)
        #expect(requests.map(\.identifier) == ["eddy.guided.1", "eddy.guided.2"])
        #expect(requests.map(\.content.body) == ["Switch sides.", "Routine complete."])
        #expect((requests.first?.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 10)
    }

    @Test func schedulingTwiceReplacesAndCancelRemovesPending() {
        let center = FakeNotifications()
        let cues = GuidedBackgroundCues(center: center)
        cues.schedule([.init(fireAt: at(10), text: "a"), .init(fireAt: at(20), text: "b")], now: t0)
        #expect(center.added.count == 2)
        cues.schedule([.init(fireAt: at(30), text: "c")], now: t0)
        #expect(center.removed == [["eddy.guided.0", "eddy.guided.1"]])
        #expect(cues.scheduledIds == ["eddy.guided.0"])
        cues.cancel()
        cues.cancel()
        #expect(center.removed.count == 2)
        #expect(cues.scheduledIds.isEmpty)
    }
}
