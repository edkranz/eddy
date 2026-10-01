import Foundation

/// A work step that should be written as a `sets` row. Keyed by `stepIndex` so a redone step replaces its row.
struct LoggedHold: Equatable, Sendable {
    let stepIndex: Int
    let itemIndex: Int
    let setIndex: Int
    let exerciseId: String
    let trackingType: String
    let side: GuidedSide?
    let holdS: Double?
    let durationS: Double?
    let reps: Int?
    let completedAt: Date
}

enum GuidedHaptic: Equatable, Sendable { case stepStart, countdown, finish }

enum GuidedEffect: Equatable, Sendable {
    case speak(String)
    case haptic(GuidedHaptic)
    case log(LoggedHold)
    case finished
}

/// Pure, value-type state machine for the guided player. Time only enters through `at:` arguments, and
/// every deadline is a wall-clock `Date`, so a suspended app catches up exactly when it resumes.
struct GuidedPlayerMachine: Sendable {
    enum Phase: Equatable, Sendable { case idle, running, paused, finished }

    static let minLoggedS: TimeInterval = 5
    static let tenSecondCueMinStepS = 20
    static let staleCueS: TimeInterval = 2
    static let restartThresholdS: TimeInterval = 3
    static let completeText = "Routine complete. Nice work."

    let steps: [GuidedStep]
    private(set) var index = 0
    private(set) var phase: Phase = .idle
    /// Wall-clock start of the current step, shifted forward by pauses.
    private(set) var stepStart = Date.distantPast
    private(set) var pausedAt: Date?
    /// When the routine ended: the last step's deadline on a natural finish (even if the app only noticed later, after
    /// being suspended), or the moment the user ended it early.
    private(set) var finishedAt: Date?
    private var firedCues: Set<Int> = []

    init(steps: [GuidedStep]) { self.steps = steps }

    var current: GuidedStep? { steps.indices.contains(index) ? steps[index] : nil }

    var deadline: Date? { current.map { stepStart.addingTimeInterval(TimeInterval($0.durationS)) } }

    func elapsed(at now: Date) -> TimeInterval {
        guard let step = current else { return 0 }
        let duration = TimeInterval(step.durationS)
        switch phase {
        case .idle: return 0
        case .finished: return duration
        case .paused: return min(duration, max(0, (pausedAt ?? now).timeIntervalSince(stepStart)))
        case .running: return min(duration, max(0, now.timeIntervalSince(stepStart)))
        }
    }

    func remaining(at now: Date) -> TimeInterval {
        guard let step = current else { return 0 }
        return max(0, TimeInterval(step.durationS) - elapsed(at: now))
    }

    mutating func start(at now: Date) -> [GuidedEffect] {
        guard phase == .idle else { return [] }
        guard !steps.isEmpty else {
            phase = .finished
            return [.finished]
        }
        phase = .running
        return enter(0, at: now, announce: true)
    }

    /// Advances through every step whose deadline has passed (logging each completed work step once),
    /// then emits countdown cues for the step that is current at `now`.
    mutating func tick(at now: Date) -> [GuidedEffect] {
        guard phase == .running else { return [] }
        var effects: [GuidedEffect] = []
        while phase == .running, let end = deadline, now >= end {
            effects += complete(at: end, elapsedS: TimeInterval(steps[index].durationS))
            effects += advance(from: end, now: now)
        }
        if phase == .running { effects += countdownCues(at: now) }
        return effects
    }

    /// Ends the routine early (user tapped "Save what I did"). Logs the current hold if it ran ≥ 5 s.
    mutating func finish(at now: Date) -> [GuidedEffect] {
        guard phase == .running || phase == .paused else { return [] }
        let effects = complete(at: now, elapsedS: elapsed(at: now))
        phase = .finished
        pausedAt = nil
        finishedAt = now
        return effects + [.haptic(.finish), .finished]
    }

    static func cueText(for step: GuidedStep, previous: GuidedStep?) -> String? {
        switch step.kind {
        case .prepare:
            return "Get ready. First up: \(step.exerciseName)."
        case .switchSides:
            return "Switch sides."
        case .transition:
            return "Rest. Next: \(step.nextName ?? step.exerciseName)."
        case .work:
            if step.side == .right, previous?.kind == .switchSides { return "Go." }
            var text = step.exerciseName
            if let reps = step.targetReps { text += ", \(reps) reps" }
            if let side = step.side { text += ", \(side.rawValue) side" }
            return text + "."
        }
    }

    // MARK: - Internals (private members stay usable from the extension in this file)

    private mutating func enter(_ i: Int, at start: Date, announce: Bool) -> [GuidedEffect] {
        index = i
        stepStart = start
        firedCues = []
        guard announce else { return [] }
        var effects: [GuidedEffect] = [.haptic(.stepStart)]
        if let text = Self.cueText(for: steps[i], previous: i > 0 ? steps[i - 1] : nil) { effects.append(.speak(text)) }
        return effects
    }

    private mutating func advance(from start: Date, now: Date) -> [GuidedEffect] {
        let next = index + 1
        guard next < steps.count else { return finishRun(at: start) }
        return enter(next, at: start, announce: now.timeIntervalSince(start) < Self.staleCueS)
    }

    private mutating func finishRun(at end: Date) -> [GuidedEffect] {
        phase = .finished
        pausedAt = nil
        finishedAt = end
        return [.haptic(.finish), .speak(Self.completeText), .finished]
    }

    private func complete(at end: Date, elapsedS: TimeInterval) -> [GuidedEffect] {
        guard let step = current, step.kind == .work, elapsedS >= Self.minLoggedS else { return [] }
        return [.log(Self.logEntry(step: step, stepIndex: index, elapsedS: elapsedS, at: end))]
    }

    private mutating func countdownCues(at now: Date) -> [GuidedEffect] {
        guard let step = current else { return [] }
        let rem = remaining(at: now)
        var thresholds = [3, 2, 1]
        if step.kind == .work, step.durationS >= Self.tenSecondCueMinStepS { thresholds.insert(10, at: 0) }
        var effects: [GuidedEffect] = []
        for t in thresholds where !firedCues.contains(t) && rem <= Double(t) {
            firedCues.insert(t)
            guard rem > Double(t) - 1 else { continue } // crossed while suspended: stay quiet
            effects.append(t == 10 ? .speak("10 seconds") : .haptic(.countdown))
        }
        return effects
    }

    static func logEntry(step: GuidedStep, stepIndex: Int, elapsedS: TimeInterval, at: Date) -> LoggedHold {
        let secs = elapsedS.rounded()
        let isHold = step.trackingType == "hold" || step.trackingType == "hold_per_side"
        let isDuration = step.trackingType == "duration"
        return LoggedHold(
            stepIndex: stepIndex, itemIndex: step.itemIndex, setIndex: step.setIndex, exerciseId: step.exerciseId,
            trackingType: step.trackingType, side: step.side,
            holdS: isHold ? secs : nil,
            durationS: isHold ? nil : secs,
            reps: (isHold || isDuration) ? nil : step.targetReps,
            completedAt: at)
    }
}

// MARK: - Controls (same file so the private helpers above are reachable)

extension GuidedPlayerMachine {
    struct Boundary: Equatable, Sendable {
        let fireAt: Date
        let text: String
    }

    mutating func pause(at now: Date) -> [GuidedEffect] {
        guard phase == .running else { return [] }
        let settled = tick(at: now)
        guard phase == .running else { return settled }
        phase = .paused
        pausedAt = now
        return settled + [.speak("Paused.")]
    }

    mutating func resume(at now: Date) -> [GuidedEffect] {
        guard phase == .paused, let pausedAt else { return [] }
        stepStart = stepStart.addingTimeInterval(now.timeIntervalSince(pausedAt))
        self.pausedAt = nil
        phase = .running
        return [.speak("Resuming.")]
    }

    /// Ends the current step now (logging a hold that ran ≥ 5 s) and starts the next one. Resumes if paused.
    mutating func skip(at now: Date) -> [GuidedEffect] {
        guard phase == .running || phase == .paused else { return [] }
        let logged = complete(at: now, elapsedS: elapsed(at: now))
        pausedAt = nil
        phase = .running
        return logged + advance(from: now, now: now)
    }

    /// ≥ 3 s into a step: restart it. Otherwise jump to the previous work step (skipping switch/rest steps).
    /// A redone work step logs again with the same `stepIndex`, so the recorder replaces its row.
    mutating func back(at now: Date) -> [GuidedEffect] {
        guard phase == .running || phase == .paused else { return [] }
        var target = index
        if elapsed(at: now) < Self.restartThresholdS {
            var i = index - 1
            while i >= 0, steps[i].kind != .work { i -= 1 }
            if i >= 0 { target = i }
        }
        pausedAt = nil
        phase = .running
        return enter(target, at: now, announce: true)
    }

    /// Start times of the next steps and the finish, for lock-screen notifications while suspended.
    func upcomingBoundaries(limit: Int) -> [Boundary] {
        guard phase == .running, var t = deadline else { return [] }
        var out: [Boundary] = []
        var i = index + 1
        while out.count < limit {
            guard i < steps.count else {
                out.append(Boundary(fireAt: t, text: "Routine complete."))
                break
            }
            if let text = Self.cueText(for: steps[i], previous: nil) { out.append(Boundary(fireAt: t, text: text)) }
            t = t.addingTimeInterval(TimeInterval(steps[i].durationS))
            i += 1
        }
        return out
    }
}
