import ActivityKit
import Foundation

/// Builds the workout Live Activity's content (notifications spec §8.1) from the live session, the skipped sets and
/// the rest timer. Kept small: ActivityKit allows 4 KB, `WorkoutActivityStateTests` keeps it under 2 KB.
@MainActor
enum WorkoutActivityState {
    /// `showRIR`: Settings → "Log effort (RIR)"; on, the target says "@ RIR 2" when the plan prescribes one.
    static func make(session: WorkoutSession, timer: RestTimerState, now: Date, formatter: UnitFormatter,
                     restAdjustS: Int, previous: [String: [SetSnapshot]] = [:],
                     showRIR: Bool = false) -> WorkoutActivityAttributes.ContentState {
        let exercises = session.exercises
        let setsByExercise = exercises.map { session.sets(for: $0) }
        let cursorInput = zip(exercises, setsByExercise).map { wex, sets in
            CursorExercise(id: wex.id, superset: wex.superset,
                           sets: sets.map { CursorSet(id: $0.id, completed: $0.isCompleted, side: $0.setSide) })
        }
        let skipped = session.skippedSetIds
        let all = setsByExercise.flatMap { $0 }
        let completed = all.filter(\.isCompleted).count

        var state = WorkoutActivityAttributes.ContentState(
            phase: timer.isPaused ? .restPaused : (timer.isRunning(at: now) ? .resting : .ready),
            exerciseName: "", setLabel: "", target: nil, previous: nil, nextUp: nil, nextSetId: nil,
            restEndsAt: timer.isRunning(at: now) ? timer.endsAt : nil,
            restRemainingS: timer.isPaused ? Int(timer.remaining(at: now).rounded()) : nil,
            restTotalS: timer.isActive(at: now) ? Int(timer.totalSeconds.rounded()) : nil,
            completedSets: completed, totalSets: all.count, restAdjustS: restAdjustS, summary: nil)

        func describe(_ position: LiveWorkoutCursor.Position) -> (name: String, label: String, target: String?, last: String?, set: WorkoutSet)? {
            let wex = exercises[position.exerciseIndex]
            let sets = setsByExercise[position.exerciseIndex]
            guard let set = sets.first(where: { $0.id == position.setId }) else { return nil }
            let exercise = session.exercise(for: wex)
            let tracking = exercise?.tracking ?? .weightReps
            let typeIndex = LiveWorkoutView.typeIndex(of: set, in: sets)
            let last = PreviousPerformance.match(previous: previous[wex.exerciseId] ?? [], type: set.setType, index: typeIndex)
            return (exercise?.name ?? wex.exerciseId, setLabel(set, in: sets),
                    target(set, tracking: tracking, previous: last, formatter: formatter, showRIR: showRIR),
                    last.map { "Last: " + PreviousPerformance.describe($0, tracking: tracking, formatter: formatter, showRIR: false) },
                    set)
        }

        if let next = LiveWorkoutCursor.next(cursorInput, skipped: skipped), let info = describe(next) {
            state.exerciseName = info.name
            state.setLabel = info.label
            state.target = info.target
            state.previous = info.last
            state.nextSetId = info.set.id.wireString
            state.startsExercise = !setsByExercise[next.exerciseIndex].contains(where: \.isCompleted)
        } else {
            state.exerciseName = session.workout.name
            state.setLabel = "All sets done"
        }
        if let following = LiveWorkoutCursor.following(cursorInput, skipped: skipped), let info = describe(following) {
            state.nextUp = "Next: " + [info.name, info.target].compactMap { $0 }.joined(separator: " · ")
        }
        return state
    }

    /// "Set 3/4", "Set 2/3 · Left", "Warm-up 1/2".
    static func setLabel(_ set: WorkoutSet, in sets: [WorkoutSet]) -> String {
        if set.setType == .warmup {
            let warmups = sets.filter { $0.setType == .warmup && $0.setSide == set.setSide }
            return "Warm-up \((warmups.firstIndex { $0.id == set.id } ?? 0) + 1)/\(warmups.count)" + sideSuffix(set.setSide)
        }
        let working = sets.filter { $0.setType != .warmup && $0.setSide == set.setSide }
        let n = (working.firstIndex { $0.id == set.id } ?? 0) + 1
        return "Set \(n)/\(working.count)" + sideSuffix(set.setSide)
    }

    private static func sideSuffix(_ side: SetSide?) -> String {
        switch side {
        case .left: " · Left"
        case .right: " · Right"
        case nil: ""
        }
    }

    /// "80 kg × 6–8", "8–12 reps", "+10 kg × 5", "Hold 30s", "1:30"; the set's own values, else last time's. With
    /// `showRIR`, a working set's prescribed effort follows: "80 kg × 6–8 @ RIR 2".
    static func target(_ set: WorkoutSet, tracking: TrackingType, previous: SetSnapshot?, formatter: UnitFormatter,
                       showRIR: Bool = false) -> String? {
        let rir = showRIR && set.setType != .warmup ? set.targetRir.map { " @ RIR \($0)" } ?? "" : ""
        let reps: String? = switch (set.targetRepsMin, set.targetRepsMax) {
        case (let low?, let high?) where low != high: "\(low)–\(high)"
        case (let low?, _): "\(low)"
        case (nil, let high?): "\(high)"
        default: (set.reps ?? previous?.reps).map(String.init)
        }
        switch tracking {
        case .weightReps:
            let weight = (set.weightKg ?? previous?.weightKg).map(formatter.format(kg:))
            if weight == nil && reps == nil { return nil }
            return "\(weight ?? "–") × \(reps ?? "–")" + rir
        case .bodyweightReps, .repsPerSide:
            guard let reps else { return nil }
            if let added = set.addedKg ?? previous?.addedKg, added > 0 { return "+\(formatter.format(kg: added)) × \(reps)" + rir }
            if let assist = set.assistKg ?? previous?.assistKg, assist > 0 { return "−\(formatter.format(kg: assist)) × \(reps)" + rir }
            return "\(reps) \(reps == "1" ? "rep" : "reps")" + rir
        case .hold, .holdPerSide:
            return (set.holdS ?? previous?.holdS).map { "Hold \(UnitFormatter.duration($0))" }
        case .duration:
            return (set.durationS ?? previous?.durationS).map(UnitFormatter.duration)
        case .distanceDuration:
            return (set.distanceM ?? previous?.distanceM).map(formatter.distance(meters:))
        }
    }

    /// "52 min · 18 sets · 6,420 kg".
    static func finishedSummary(_ summary: WorkoutSummary, formatter: UnitFormatter) -> String {
        let minutes = Int((summary.durationS / 60).rounded())
        var parts = ["\(minutes) min", "\(summary.completedSets) \(summary.completedSets == 1 ? "set" : "sets")"]
        if summary.volumeKg > 0 { parts.append(formatter.format(kg: summary.volumeKg)) }
        return parts.joined(separator: " · ")
    }
}

/// Which activities to keep after a launch or an intent (pure, `ActivityReconcilerTests`): with no live workout,
/// none; otherwise the newest one for the live workout, ending duplicates and activities of other workouts.
enum WorkoutActivityReconciler {
    struct Decision: Equatable {
        var adopt: String?
        var end: [String]
    }

    /// `activities`: (activity id, workout id) in ActivityKit's order (oldest first).
    static func decide(activities: [(id: String, workoutId: String)], liveWorkoutId: String?) -> Decision {
        guard let liveWorkoutId else { return Decision(adopt: nil, end: activities.map(\.id)) }
        let adopt = activities.last { $0.workoutId == liveWorkoutId }?.id
        return Decision(adopt: adopt, end: activities.map(\.id).filter { $0 != adopt })
    }
}

/// Starts, updates, ends and re-adopts the workout Live Activity (notifications spec §8.1). Only the activity id is
/// kept: an `Activity` isn't Sendable, so each change looks it up again in a nonisolated helper.
@MainActor
final class WorkoutActivityController {
    private(set) var activityId: String?
    private var workoutId: String?
    private var lastUpdate = Date.distantPast
    private var pending: WorkoutActivityAttributes.ContentState?
    private var throttle: Task<Void, Never>?
    private var cleanedLegacy = false
    /// At most one update every 0.5 s (spec §8.1).
    static let minUpdateInterval: TimeInterval = 0.5

    var isEnabled: @MainActor () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Starts the activity for `attributes`, or updates the one already running for that workout.
    func startOrUpdate(_ attributes: WorkoutActivityAttributes, state: WorkoutActivityAttributes.ContentState) {
        if workoutId != attributes.workoutId {
            reconcile(liveWorkoutId: attributes.workoutId)
        }
        guard activityId == nil else { update(state); return }
        guard isEnabled() else { return }
        activityId = try? Activity.request(attributes: attributes, content: Self.content(state), pushType: nil).id
        workoutId = attributes.workoutId
        lastUpdate = .now
    }

    /// Throttled update.
    func update(_ state: WorkoutActivityAttributes.ContentState) {
        guard activityId != nil else { return }
        pending = state
        let wait = Self.minUpdateInterval - Date.now.timeIntervalSince(lastUpdate)
        guard wait > 0 else { flush(); return }
        guard throttle == nil else { return }
        throttle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.throttle = nil
            self?.flush()
        }
    }

    private func flush() {
        guard let id = activityId, let state = pending else { return }
        pending = nil
        lastUpdate = .now
        let content = Self.content(state)
        Task { await Self.update(id, content) }
    }

    /// Finish: a final state, dismissed after `dismissAfter` (`notifications.live_workout.finished_dismiss_min`).
    func finish(_ state: WorkoutActivityAttributes.ContentState, dismissAfter: TimeInterval) {
        guard let id = activityId else { return }
        clear()
        let content = Self.content(state)
        let dismissAt = Date.now.addingTimeInterval(dismissAfter)
        Task { await Self.end(id, content, dismissAt: dismissAt) }
    }

    /// Discard, sign-out, the switch turned off: end every workout activity at once.
    func endAll() {
        clear()
        Task { await Self.endEvery(except: nil) }
    }

    /// Launch, app activation and every intent: adopt the live workout's activity, end the others (and, once, any
    /// rest-only activity left by an older build).
    func reconcile(liveWorkoutId: String?) {
        let decision = WorkoutActivityReconciler.decide(activities: Self.currentActivities(), liveWorkoutId: liveWorkoutId)
        if decision.adopt != activityId { clear() }
        activityId = decision.adopt
        workoutId = decision.adopt == nil ? nil : liveWorkoutId
        let ending = decision.end
        let legacy = !cleanedLegacy
        cleanedLegacy = true
        Task {
            for id in ending { await Self.end(id, nil, dismissAt: nil) }
            if legacy { await Self.endLegacyRestActivities() }
        }
    }

    /// What the adopted activity shows now, e.g. so a relaunched app takes back the rest it counts down.
    func adoptedState() -> WorkoutActivityAttributes.ContentState? {
        guard let id = activityId else { return nil }
        return Self.contentState(of: id)
    }

    private func clear() {
        throttle?.cancel()
        throttle = nil
        pending = nil
        activityId = nil
        workoutId = nil
    }

    static func content(_ state: WorkoutActivityAttributes.ContentState) -> ActivityContent<WorkoutActivityAttributes.ContentState> {
        // While resting the content goes stale when the rest ends, and the widget shows "Go".
        ActivityContent(state: state, staleDate: state.phase == .resting ? state.restEndsAt : nil)
    }

    // MARK: ActivityKit (nonisolated: the Activity stays local to each function)

    private nonisolated static func currentActivities() -> [(id: String, workoutId: String)] {
        Activity<WorkoutActivityAttributes>.activities.map { (id: $0.id, workoutId: $0.attributes.workoutId) }
    }

    private nonisolated static func contentState(of id: String) -> WorkoutActivityAttributes.ContentState? {
        Activity<WorkoutActivityAttributes>.activities.first { $0.id == id }?.content.state
    }

    private nonisolated static func update(_ id: String, _ content: ActivityContent<WorkoutActivityAttributes.ContentState>) async {
        guard let activity = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await activity.update(content)
    }

    /// `dismissAt` nil ends the activity immediately.
    private nonisolated static func end(_ id: String, _ content: ActivityContent<WorkoutActivityAttributes.ContentState>?,
                                        dismissAt: Date?) async {
        guard let activity = Activity<WorkoutActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        if let dismissAt {
            await activity.end(content, dismissalPolicy: .after(dismissAt))
        } else {
            await activity.end(content, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func endEvery(except keep: String?) async {
        for activity in Activity<WorkoutActivityAttributes>.activities where activity.id != keep {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func endLegacyRestActivities() async {
        for activity in Activity<RestTimerAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
