import Foundation
import Testing
@testable import Eddy

@MainActor @Suite struct GuidedPlayerModelTests {
    struct Rig {
        let model: GuidedPlayerModel
        let output: FakeSpeechOutput
        let session: FakeAudioSession
        let notifications: FakeNotifications
        let sink: FakeSink
        let clock: TestClock
        let box: FinishedBox
    }

    func rig(steps: [GuidedStep] = [StepFactory.prepare("X"), StepFactory.work("X", 20)], voice: Bool = true,
             autoTick: Bool = false) -> Rig {
        let output = FakeSpeechOutput(), session = FakeAudioSession(), notifications = FakeNotifications()
        let sink = FakeSink(), clock = TestClock(t0), box = FinishedBox()
        let model = GuidedPlayerModel(
            title: "Test", steps: steps,
            speaker: GuidedCueSpeaker(session: session, output: output),
            background: GuidedBackgroundCues(center: notifications),
            recorder: sink, voiceEnabled: voice, autoTick: autoTick,
            clock: { clock.now },
            keepAwake: { box.awake.append($0) },
            onFinished: { box.workout = $0 },
            onDiscarded: { box.discarded += 1 })
        return Rig(model: model, output: output, session: session, notifications: notifications, sink: sink, clock: clock, box: box)
    }

    @Test func startSpeaksPulsesAndConfiguresAudio() {
        let r = rig()
        r.model.startIfNeeded()
        r.model.startIfNeeded()
        #expect(r.output.spoken == ["Get ready. First up: X."])
        #expect(r.model.hapticPulse == HapticPulse(id: 1, kind: .stepStart))
        #expect(r.session.configureCalls == 1)
        #expect(r.model.machine.phase == .running)
    }

    @Test func completingRecordsFinishesAndHandsTheWorkoutOn() async {
        let r = rig()
        let workout = Workout(name: "Test", startedAt: t0)
        r.sink.workoutToReturn = workout
        r.model.startIfNeeded()
        r.clock.now = at(30)
        r.model.tick()
        #expect(r.sink.records.map(\.holdS) == [20])
        #expect(r.sink.finishedAt == at(30))
        #expect(r.model.didFinish)
        #expect(r.output.spoken.last == GuidedPlayerMachine.completeText)
        #expect(r.model.summaryText == "1 set · 0.3 min")
        await r.model.finishTask?.value
        #expect(r.box.workout === workout)
    }

    /// Battery: locked or in the background, the 4 Hz tick stops (the scheduled cues take over); it starts again in
    /// front while the routine runs.
    @Test func theTickStopsInTheBackgroundAndResumesInFront() {
        let r = rig(autoTick: true)
        r.model.startIfNeeded()
        #expect(r.model.isTicking)
        r.model.enteredBackground()
        #expect(r.model.isTicking == false)
        r.model.becameActive()
        #expect(r.model.isTicking)
        r.model.viewDisappeared()
        #expect(r.model.isTicking == false)
    }

    @Test func backgroundSchedulesCuesAndForegroundCancelsThem() {
        let r = rig(steps: StepFactory.pigeonThenSquat)
        r.model.startIfNeeded()
        r.clock.now = at(3)
        r.model.enteredBackground()
        #expect(r.notifications.added.map(\.content.body) == [
            "Pigeon Stretch, left side.", "Switch sides.", "Pigeon Stretch, right side.",
            "Rest. Next: Deep Squat Hold.", "Deep Squat Hold.", "Routine complete.",
        ])
        r.clock.now = at(100)
        r.model.becameActive()
        #expect(r.notifications.removed.count == 1)
        #expect(r.sink.records.map(\.stepIndex) == [1, 3])
        #expect(r.model.machine.index == 5)
    }

    @Test func muteSilencesSpeechButKeepsHaptics() {
        let r = rig(voice: false)
        r.model.startIfNeeded()
        #expect(r.output.spoken.isEmpty)
        #expect(r.model.hapticPulse?.kind == .stepStart)
        r.model.setVoice(true)
        r.clock.now = at(10)
        r.model.tick()
        #expect(r.output.spoken == ["X."])
    }

    @Test func pauseSkipAndBackGoThroughTheMachine() {
        let r = rig(steps: StepFactory.pigeonThenSquat)
        r.model.startIfNeeded()
        r.clock.now = at(10); r.model.tick()
        r.clock.now = at(20); r.model.togglePause()
        #expect(r.model.machine.phase == .paused)
        r.clock.now = at(25); r.model.togglePause()
        #expect(r.model.machine.phase == .running)
        r.clock.now = at(35); r.model.skip()
        #expect(r.sink.records.map(\.holdS) == [20])
        r.clock.now = at(36); r.model.back()
        #expect(r.model.machine.index == 1)
    }

    @Test func discardStopsEverythingAndDiscardsTheRecorder() {
        let r = rig(steps: StepFactory.pigeonThenSquat)
        r.model.startIfNeeded()
        r.model.enteredBackground()
        r.model.discard()
        #expect(r.sink.discarded)
        #expect(r.notifications.removed.count == 1)
        #expect(r.output.stopCalls == 1)
        #expect(r.box.discarded == 1)
        #expect(r.box.awake == [true, false])
    }

    @Test func startAsksOnceForNotificationPermissionForLockScreenCues() {
        let r = rig()
        r.model.startIfNeeded()
        r.model.startIfNeeded()
        #expect(r.notifications.authorizationRequests == 1)
    }

    @Test func aRoutineThatEndedWhileLockedIsSavedWithItsRealEndTime() {
        // Locked through the end and reopened 70 s later: the workout (and the Health workout) ends at 30 s, not 100 s.
        let r = rig()
        r.model.startIfNeeded()
        r.clock.now = at(3)
        r.model.enteredBackground()
        r.clock.now = at(100)
        r.model.becameActive()
        #expect(r.model.didFinish)
        #expect(r.sink.finishedAt == at(30))
    }

    @Test func finishingWithNothingLoggedCountsAsADiscard() {
        // A started plan must go back to planned when the session leaves no workout.
        let r = rig()
        r.model.startIfNeeded()
        r.clock.now = at(10)
        r.model.tick()
        r.clock.now = at(12)
        r.model.finishEarly()
        #expect(r.model.didFinish)
        #expect(r.box.discarded == 1)
        #expect(r.box.workout == nil)
    }

    @Test func keepsTheScreenAwakeOnlyWhileTheRoutineRuns() {
        let r = rig()
        r.model.startIfNeeded()
        #expect(r.box.awake == [true])
        r.clock.now = at(30)
        r.model.tick()
        #expect(r.box.awake == [true, false])
        r.model.viewDisappeared()
        #expect(r.box.awake == [true, false, false])
    }

    @Test func finishingReleasesTheAudioSessionOnceTheLastCueIsSpoken() {
        let r = rig()
        r.model.startIfNeeded()
        r.clock.now = at(30)
        r.model.tick()
        r.output.finishSpeaking()
        #expect(r.session.activeCalls.last == ActiveCall(active: false, notifyOthers: true))
    }

    @Test func closingMidCueStopsSpeechAndReleasesTheSession() {
        // The speaker goes away with the screen; a cue still playing would otherwise leave the music ducked.
        let r = rig()
        r.model.startIfNeeded()
        r.clock.now = at(30)
        r.model.tick()
        r.model.viewDisappeared()
        #expect(r.output.stopCalls == 1)
        #expect(r.session.activeCalls.last == ActiveCall(active: false, notifyOthers: true))
    }
}

@MainActor @Suite struct GuidedAppPipelineTests {
    func plan(_ app: AppModel, status: PlannedWorkoutStatus = .planned) throws -> PlannedWorkout {
        let doc = #"{"v":1,"guided":true,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":40}]}]}]}"#
        let p = PlannedWorkout(date: "2026-10-01", name: "Evening mobility", status: status, docData: Data(doc.utf8))
        app.context.insert(p)
        try app.context.save()
        return p
    }

    @Test func startingAPlannedGuidedSessionMarksItStarted() throws {
        let app = AppModel(uiTesting: true)
        let p = try plan(app)
        let session = GuidedSession(name: p.name, doc: try #require(p.templateDoc), routineId: nil, plannedWorkoutId: p.id)
        #expect(try app.beginGuided(session) == session)
        #expect(p.statusValue == .started)
        #expect(p.needsSync)
    }

    @Test func guidedStartIsRefusedWhileALiveWorkoutRuns() throws {
        let app = AppModel(uiTesting: true)
        app.startEmptyWorkout()
        let p = try plan(app)
        let session = GuidedSession(name: p.name, doc: try #require(p.templateDoc), routineId: nil, plannedWorkoutId: p.id)
        #expect(throws: TodayActionError.workoutInProgress) { try app.beginGuided(session) }
        #expect(p.statusValue == .planned)
    }

    @Test func finishingMarksThePlanDoneAndPostsTheFinishNotification() async throws {
        let app = AppModel(uiTesting: true)
        let p = try plan(app, status: .started)
        let workout = Workout(name: p.name, startedAt: t0, endedAt: at(600))
        workout.plannedWorkoutId = p.id
        app.context.insert(workout)
        let posted = PostedIds()
        let token = NotificationCenter.default.addObserver(forName: .eddyWorkoutFinished, object: nil, queue: nil) { note in
            if let id = note.userInfo?["workout_id"] as? UUID { posted.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        await app.guidedWorkoutFinished(workout)
        #expect(p.statusValue == .done)
        #expect(posted.ids.contains(workout.id))
    }

    @Test func discardingReleasesAStartedPlan() throws {
        let app = AppModel(uiTesting: true)
        let p = try plan(app, status: .started)
        app.guidedWorkoutDiscarded(plannedWorkoutId: p.id)
        #expect(p.statusValue == .planned)
    }
}

final class PostedIds: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [UUID] = []
    func append(_ id: UUID) { lock.withLock { stored.append(id) } }
    var ids: [UUID] { lock.withLock { stored } }
}
