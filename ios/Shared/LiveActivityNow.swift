import Foundation

/// "What to do now" on the workout Live Activity, and what its one tick does. Pure, so the lock screen, the Dynamic
/// Island and the tests agree. Compiled into both the app and the widget extension.
///
/// | State | Shows | Tick | Secondary |
/// |---|---|---|---|
/// | A set is next | SET 3/4 · Pull-up · 8 reps @ RIR 2 | log it as prescribed, then rest (`CompleteSetIntent`) | Skip set |
/// | Resting | REST · countdown · Next: Pull-up · Set 3/4 · … | end the rest now (`EndRestIntent`); once it is over, log the next set | +N s · Pause |
/// | Rest paused | REST PAUSED · remaining · Next: … | end the rest now | Resume |
/// | Rest over (stale, or drawn past its end) | GO · SET 3/4 · Pull-up · … | log the set as prescribed | Skip set |
/// | Holding | HOLD · SET 1/2 · LEFT · countdown (or count-up) · Plank | stop the hold, logging the time so far | none |
/// | Switching sides | SWITCH SIDES · SET 1/2 · RIGHT · the right side's countdown (still until the switch ends) | end the hold (the other side is dropped) | none |
/// | Getting ready | GET READY · SET 1/2 · LEFT · the side's countdown (still until the countdown ends) | end the hold (nothing is logged) | none |
/// | Hold over (stale, or drawn past its end) | TIME · SET 1/2 · LEFT · Plank | wake the app, which logs it | none |
/// | Every set ticked | ALL SETS DONE · Finish in Eddy | none | none |
/// | Finished | DONE · Workout done · 52 min · 18 sets | none (a static check) | none |
struct WorkoutActivityNow: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case set, rest, restPaused, go, allDone, finished, hold, switchSides, getReady, holdOver
    }

    enum Tick: Equatable, Sendable {
        /// Log the set with its targets (`CompleteSetIntent`): the rest starts as after a tick in the app.
        case completeSet(setId: String)
        /// The rest is over early: go to the next set (`EndRestIntent`). Once the rest (ending `restEndsAt`) is over,
        /// the activity may still show it at 0:00 (iOS marks it stale late), so the tick then logs `nextSetId`, as Go's.
        case endRest(nextSetId: String?, restEndsAt: Date?)
        /// Stop the hold on this set (`StopHoldIntent`): the time so far is logged. `switching`: tapped while switching
        /// sides or counting down, so it never stops the side that may have started since.
        case stopHold(setId: String, switching: Bool)
    }

    enum Secondary: Equatable, Sendable {
        case skipSet(setId: String)
        case addRest(seconds: Int)
        case pauseRest
        case resumeRest
    }

    var kind: Kind
    /// Small caps line: "SET 3/4", "NEXT EXERCISE · SET 1/3", "WARM-UP 1/2", "REST", "GO · SET 3/4", "DONE".
    var eyebrow: String
    /// "Pull-up", "Rest", "Workout done".
    var title: String
    /// "8 reps @ RIR 2"; while resting "Next: Pull-up · Set 3/4 · 8 reps @ RIR 2"; finished: the summary.
    var detail: String?
    /// "Last: 80 kg × 8" when a set is next, else what follows ("Next: Row · 60 kg × 8").
    var footnote: String?
    /// The countdown (`.rest`).
    var restEndsAt: Date?
    /// The frozen remaining time (`.restPaused`).
    var restRemainingS: Int?
    /// `.hold`: the side's start and end (nil: counting up). `.switchSides` / `.getReady`: the next side's start (the
    /// switch's or countdown's end) and end, so the clock stands at its full time until then and counts down by itself.
    var holdStartedAt: Date? = nil
    var holdEndsAt: Date? = nil
    /// Dynamic Island compact text: "3/4", "W1/2", "3/4 L".
    var compact: String
    var tick: Tick?
    var secondary: [Secondary]

    /// A hold is on: holding, switching sides or getting ready.
    var isHold: Bool { kind == .hold || waitsForSide }
    /// Switching sides or getting ready: the clock shows the next side's full time until it starts.
    var waitsForSide: Bool { kind == .switchSides || kind == .getReady }

    /// The tick's accessibility label.
    var tickLabel: String {
        switch tick {
        case .completeSet?: "Done set"
        case .endRest?: "End rest"
        case .stopHold?: "Stop hold"
        case nil: ""
        }
    }

    /// When the content goes out of date with no update from the app (asleep, it cannot send one): while resting, at
    /// the rest's end (then Go); holding, at the side's end; switching sides or getting ready, at the next side's end
    /// (the widget counts it down itself). `WorkoutActivityController` sends it as the content's `staleDate`.
    static func staleDate(of state: WorkoutActivityAttributes.ContentState) -> Date? {
        switch state.phase {
        case .resting: state.restEndsAt
        case .holding: state.holdEndsAt
        case .switchingSides, .gettingReady: state.holdNextEndsAt
        case .ready, .restPaused, .finished: nil
        }
    }

    /// `isStale`: iOS has marked the content stale. It does so well after the `staleDate` (about 1.5 min on the iOS 26
    /// simulator), so a render at `now` past that date counts as stale too, like the GTG activity's "due".
    static func make(_ state: WorkoutActivityAttributes.ContentState, isStale reported: Bool,
                     now: Date = .now) -> WorkoutActivityNow {
        let isStale = reported || staleDate(of: state).map { $0 <= now } == true
        let restTick = Tick.endRest(nextSetId: state.nextSetId,
                                    restEndsAt: state.phase == .resting ? state.restEndsAt : nil)
        let nextLine: String? = state.nextSetId == nil
            ? nil
            : "Next: " + [state.exerciseName, state.setLabel, state.target].compactMap { $0 }.joined(separator: " · ")
        switch state.phase {
        case .holding, .switchingSides, .gettingReady:
            let switching = state.phase != .holding
            let tick = Tick.stopHold(setId: state.holdSetId ?? "", switching: switching)
            let label = state.setLabel.uppercased()
            if isStale {
                return WorkoutActivityNow(kind: .holdOver, eyebrow: "TIME · " + label, title: state.exerciseName,
                                          detail: state.target, footnote: nil, restEndsAt: nil, restRemainingS: nil,
                                          compact: compactLabel(state.setLabel), tick: tick, secondary: [])
            }
            // The lock screen shows the clock in place of the title: the detail names the exercise.
            let detail = [state.exerciseName, state.target].compactMap { $0 }.joined(separator: " · ")
            if switching {
                let ready = state.phase == .gettingReady
                return WorkoutActivityNow(kind: ready ? .getReady : .switchSides,
                                          eyebrow: (ready ? "GET READY · " : "SWITCH SIDES · ") + label, title: state.exerciseName,
                                          detail: detail, footnote: nil, restEndsAt: nil, restRemainingS: nil,
                                          holdStartedAt: state.holdEndsAt, holdEndsAt: state.holdNextEndsAt, compact: "",
                                          tick: tick, secondary: [])
            }
            return WorkoutActivityNow(kind: .hold, eyebrow: "HOLD · " + label, title: state.exerciseName, detail: detail,
                                      footnote: nil, restEndsAt: nil, restRemainingS: nil, holdStartedAt: state.holdStartedAt,
                                      holdEndsAt: state.holdEndsAt, compact: "", tick: tick, secondary: [])
        case .finished:
            return WorkoutActivityNow(kind: .finished, eyebrow: "DONE", title: "Workout done", detail: state.summary,
                                      footnote: nil, restEndsAt: nil, restRemainingS: nil, compact: "Done", tick: nil,
                                      secondary: [])
        case .restPaused:
            return WorkoutActivityNow(kind: .restPaused, eyebrow: "REST PAUSED", title: "Rest", detail: nextLine,
                                      footnote: nil, restEndsAt: nil, restRemainingS: state.restRemainingS,
                                      compact: TimeText.clock(state.restRemainingS ?? 0), tick: restTick, secondary: [.resumeRest])
        case .resting where !isStale && state.restEndsAt != nil:
            return WorkoutActivityNow(kind: .rest, eyebrow: "REST", title: "Rest", detail: nextLine, footnote: nil,
                                      restEndsAt: state.restEndsAt, restRemainingS: nil, compact: "",
                                      tick: restTick, secondary: [.addRest(seconds: state.restAdjustS), .pauseRest])
        case .resting, .ready:
            let go = state.phase == .resting
            guard let setId = state.nextSetId else {
                return WorkoutActivityNow(kind: .allDone, eyebrow: "ALL SETS DONE", title: state.exerciseName,
                                          detail: "Finish in Eddy", footnote: nil, restEndsAt: nil, restRemainingS: nil,
                                          compact: "\(state.completedSets)/\(state.totalSets)", tick: nil, secondary: [])
            }
            var eyebrow = state.setLabel.uppercased()
            if state.startsExercise == true, state.completedSets > 0 { eyebrow = "NEXT EXERCISE · " + eyebrow }
            if go { eyebrow = "GO · " + eyebrow }
            return WorkoutActivityNow(kind: go ? .go : .set, eyebrow: eyebrow, title: state.exerciseName,
                                      detail: state.target, footnote: state.previous ?? state.nextUp,
                                      restEndsAt: nil, restRemainingS: nil, compact: compactLabel(state.setLabel),
                                      tick: .completeSet(setId: setId), secondary: [.skipSet(setId: setId)])
        }
    }

    /// "Set 3/4" → "3/4", "Warm-up 1/2" → "W1/2", "Set 2/3 · Left" → "2/3 L".
    static func compactLabel(_ setLabel: String) -> String {
        var label = setLabel
        if label.hasPrefix("Set ") { label.removeFirst(4) }
        if label.hasPrefix("Warm-up ") { label = "W" + String(label.dropFirst(8)) }
        return label.replacingOccurrences(of: " · Left", with: " L").replacingOccurrences(of: " · Right", with: " R")
    }
}

/// The GTG day Live Activity's rows and status line. Pure, shared by the lock screen, the Dynamic Island and tests.
struct GTGDayActivityNow: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        /// "4/9 sets · 20 reps", or "4 sets · 20 reps" without a target.
        var progress: String
        /// The tick's label and the reps it logs: "+5".
        var tickLabel: String
    }

    enum Status: Equatable, Sendable {
        /// Counting down to the next prompt.
        case next(Date)
        /// A prompt is waiting for an answer (spec §4 D): held until a set or a skip arrives, or its time has just passed
        /// and the app has not updated the activity yet.
        case due
        case held(until: Date, reason: String?)
        /// Every target in: "Done for today · 9 sets · 45 reps".
        case finished(String)
        /// Over short of the plan: "Done for today · 3 of 9 planned · 15 reps".
        case outOfPrompts(String)
        case none
    }

    var rows: [Row]
    var status: Status

    /// What the activity counts down to: the next prompt, or the end of a hold.
    var countdownTo: Date? {
        switch status {
        case .next(let date): date
        case .held(let until, _): until
        default: nil
        }
    }
    /// The tick logs one set per program; nil when the day is over.
    var showsTicks: Bool
    /// While `status` is `.due`: when the prompt came due, so the activity counts up from it instead of a bare "Due".
    var dueSince: Date? = nil

    static func make(_ state: GTGDayAttributes.ContentState, isStale: Bool, now: Date = .now) -> GTGDayActivityNow {
        let rows = state.programs.map { program in
            Row(id: program.id, name: program.name, progress: progress(program), tickLabel: "+\(program.repsPerSet)")
        }
        if let summary = state.finishedSummary {
            return GTGDayActivityNow(rows: rows, status: state.targetMet == false ? .outOfPrompts(summary) : .finished(summary),
                                     showsTicks: false)
        }
        let status: Status
        var dueSince: Date?
        if let until = state.heldUntil, until > now {
            status = .held(until: until, reason: state.holdReason)
        } else if state.dueSince != nil {
            // Held until an answer arrives (spec §4 D): a refresh does not start a new countdown.
            status = .due
            dueSince = state.dueSince
        } else if let next = state.nextPromptAt {
            // The activity goes stale at the next prompt (or when a hold ends, and then the prompt is still ahead).
            let due = next <= now || (isStale && state.heldUntil == nil)
            status = due ? .due : .next(next)
            if due { dueSince = min(next, now) }
        } else {
            status = .none
        }
        return GTGDayActivityNow(rows: rows, status: status, showsTicks: true, dueSince: dueSince)
    }

    /// "4/9 sets · 20 reps"; "1 done · 4 more fit · 9 planned · 5 reps" once the plan is out of reach.
    static func progress(_ program: GTGDayAttributes.Program) -> String {
        let sets = GTGProgressText.sets(done: program.setsToday, stillFit: program.stillFit, planned: program.targetSets)
        return "\(sets) · \(program.repsToday) \(program.repsToday == 1 ? "rep" : "reps")"
    }
}
