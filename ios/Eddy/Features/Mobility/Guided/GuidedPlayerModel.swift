import Foundation
import Observation
import UIKit

struct GuidedSession: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let doc: TemplateDoc
    let routineId: UUID?
    let plannedWorkoutId: UUID?
}

struct HapticPulse: Equatable {
    let id: Int
    let kind: GuidedHaptic
}

/// Glue between the pure machine and the side-effect services. It owns the 4 Hz tick loop.
@MainActor
@Observable
final class GuidedPlayerModel {
    let title: String
    private(set) var machine: GuidedPlayerMachine
    private(set) var hapticPulse: HapticPulse?
    private(set) var lastSpoken: String?
    private(set) var voiceEnabled: Bool
    private(set) var didFinish = false
    private(set) var loggedSeconds: [Int: Double] = [:]

    @ObservationIgnored private let speaker: GuidedCueSpeaker
    @ObservationIgnored private let background: GuidedBackgroundCues
    @ObservationIgnored private let recorder: GuidedWorkoutSink
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let autoTick: Bool
    @ObservationIgnored private let keepAwake: @MainActor (Bool) -> Void
    @ObservationIgnored private let onFinished: @MainActor (Workout) async -> Void
    @ObservationIgnored private let onDiscarded: @MainActor () -> Void
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var pulseCounter = 0
    @ObservationIgnored private(set) var finishTask: Task<Void, Never>?

    init(title: String, steps: [GuidedStep], speaker: GuidedCueSpeaker, background: GuidedBackgroundCues,
         recorder: GuidedWorkoutSink, voiceEnabled: Bool, autoTick: Bool = true,
         clock: @escaping @MainActor () -> Date = { Date() },
         keepAwake: @escaping @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 },
         onFinished: @escaping @MainActor (Workout) async -> Void,
         onDiscarded: @escaping @MainActor () -> Void = {}) {
        self.title = title
        self.machine = GuidedPlayerMachine(steps: steps)
        self.speaker = speaker
        self.background = background
        self.recorder = recorder
        self.voiceEnabled = voiceEnabled
        self.autoTick = autoTick
        self.clock = clock
        self.keepAwake = keepAwake
        self.onFinished = onFinished
        self.onDiscarded = onDiscarded
        speaker.isMuted = !voiceEnabled
    }

    var hasLoggedSets: Bool { recorder.hasLoggedSets }

    var summaryText: String {
        let count = loggedSeconds.count
        let minutes = loggedSeconds.values.reduce(0, +) / 60
        return "\(count) \(count == 1 ? "set" : "sets") · \(String(format: "%.1f", minutes)) min"
    }

    func startIfNeeded() {
        guard machine.phase == .idle else { return }
        keepAwake(true) // the screen stays on while the routine runs; released on finish, discard or close
        speaker.prepare()
        background.prepare()
        apply(machine.start(at: clock()))
        if autoTick, machine.phase == .running { startTicking() }
    }

    func tick() { apply(machine.tick(at: clock())) }

    func togglePause() {
        let now = clock()
        apply(machine.phase == .paused ? machine.resume(at: now) : machine.pause(at: now))
    }

    func skip() { apply(machine.skip(at: clock())) }
    func back() { apply(machine.back(at: clock())) }
    func finishEarly() { apply(machine.finish(at: clock())) }

    func discard() {
        stopTicking()
        background.cancel()
        speaker.stopAll()
        keepAwake(false)
        recorder.discard()
        onDiscarded()
    }

    /// The player was closed. The speaker goes away with it, so a cue still playing is stopped and the audio session
    /// released (otherwise other apps' music would stay ducked), and the idle timer is never left disabled.
    func viewDisappeared() {
        stopTicking()
        background.cancel()
        speaker.stopAll()
        keepAwake(false)
    }

    func setVoice(_ on: Bool) {
        voiceEnabled = on
        speaker.isMuted = !on
    }

    /// The phone was locked or the app left: the scheduled notifications cue the next steps, and the 4 Hz tick stops
    /// (nothing on screen to update; it would only keep waking the app until iOS suspends it).
    func enteredBackground() {
        stopTicking()
        background.schedule(machine.upcomingBoundaries(limit: GuidedBackgroundCues.maxPending), now: clock())
    }

    /// Back in front: catch up on the time spent away, then tick again while the routine runs.
    func becameActive() {
        background.cancel()
        tick()
        if autoTick, machine.phase == .running || machine.phase == .paused, tickTask == nil { startTicking() }
    }

    /// True while the tick loop runs (tests).
    var isTicking: Bool { tickTask != nil }

    private func apply(_ effects: [GuidedEffect]) {
        for effect in effects {
            switch effect {
            case .speak(let text):
                lastSpoken = text
                speaker.say(text)
            case .haptic(let kind):
                pulseCounter += 1
                hapticPulse = HapticPulse(id: pulseCounter, kind: kind)
            case .log(let hold):
                loggedSeconds[hold.stepIndex] = hold.holdS ?? hold.durationS ?? 0
                recorder.record(hold)
            case .finished:
                complete()
            }
        }
    }

    private func complete() {
        stopTicking()
        background.cancel()
        keepAwake(false)
        // The routine's own end, not when the app noticed it (it may have finished while the phone was locked).
        let workout = try? recorder.finish(endedAt: machine.finishedAt ?? clock())
        didFinish = true
        guard let workout else {
            onDiscarded() // nothing was logged, so there is no workout: a started plan goes back to planned
            return
        }
        let onFinished = self.onFinished
        finishTask = Task { await onFinished(workout) }
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }
}
