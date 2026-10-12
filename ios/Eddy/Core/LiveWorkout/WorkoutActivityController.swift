import ActivityKit
import Foundation

/// Builds the workout Live Activity's content (notifications spec §8.1) from the live session, the skipped sets, the
/// rest timer and a running hold. Kept small: ActivityKit allows 4 KB, `WorkoutActivityStateTests` keeps it under 2 KB.
@MainActor
enum WorkoutActivityState {
    /// `showRIR`: Settings → "Log effort (RIR)"; on, the target says "@ RIR 2" when the plan prescribes one.
    static func make(session: WorkoutSession, timer: RestTimerState, hold: HoldTimerState = .idle, now: Date,
                     formatter: UnitFormatter,
                     restAdjustS: Int, previous: [String: [SetSnapshot]] = [:],
                     showRIR: Bool = false, assumingDone: Set<UUID> = []) -> WorkoutActivityAttributes.ContentState {
        let exercises = session.exercises
        let setsByExercise = exercises.map { session.sets(for: $0) }
        let cursorInput = zip(exercises, setsByExercise).map { wex, sets in
            CursorExercise(id: wex.id, superset: wex.superset,
                           sets: sets.map { CursorSet(id: $0.id, completed: $0.isCompleted || assumingDone.contains($0.id),
                                                      side: $0.setSide) })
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

        // A running hold shows its own set, in place of the cursor's (and of a rest, which waits for the hold).
        if let holdSetId = hold.currentSetId, let phase = hold.phase,
           let index = setsByExercise.firstIndex(where: { $0.contains { $0.id == holdSetId } }),
           let info = describe(LiveWorkoutCursor.Position(exerciseIndex: index, setId: holdSetId)) {
            state.exerciseName = info.name
            state.setLabel = info.label
            state.target = info.target
            state.holdSetId = holdSetId.wireString
            state.restEndsAt = nil
            state.restRemainingS = nil
            state.restTotalS = nil
            switch phase {
            case .holding(_, let startedAt, let endsAt):
                state.phase = .holding
                state.holdStartedAt = startedAt
                state.holdEndsAt = endsAt
            case .switching(let next, let endsAt):
                state.phase = .switchingSides
                state.holdEndsAt = endsAt
                state.holdNextEndsAt = next.targetSeconds.map { endsAt.addingTimeInterval($0) }
            case .countdown(let first, let endsAt, _):
                state.phase = .gettingReady
                state.holdEndsAt = endsAt
                state.holdNextEndsAt = first.targetSeconds.map { endsAt.addingTimeInterval($0) }
            }
            if let following = LiveWorkoutCursor.following(cursorInput, skipped: skipped), let next = describe(following) {
                state.nextUp = "Next: " + [next.name, next.target].compactMap { $0 }.joined(separator: " · ")
            }
            return state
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
            return (set.holdS ?? previous?.holdS).map { "Hold \(TimeText.short($0))" }
        case .duration:
            return (set.durationS ?? previous?.durationS).map(TimeText.short)
        case .distanceDuration:
            return (set.distanceM ?? previous?.distanceM).map(formatter.distance(meters:))
        }
    }

    /// "52 min · 18 sets · 6420 kg"; "1 h 15 min · …" past the hour.
    static func finishedSummary(_ summary: WorkoutSummary, formatter: UnitFormatter) -> String {
        var parts = [TimeText.duration(summary.durationS), "\(summary.completedSets) \(summary.completedSets == 1 ? "set" : "sets")"]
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
/// kept; ActivityKit goes through `client`.
@MainActor
final class WorkoutActivityController {
    private(set) var activityId: String?
    private var workoutId: String?
    private var lastUpdate = Date.distantPast
    /// Builds the state to send. Kept until the throttled flush, so a burst of changes builds it once, from the latest data.
    private var pending: (@MainActor () -> WorkoutActivityAttributes.ContentState?)?
    /// The state the activity shows (requested or last updated): an equal state is not sent again.
    private var lastSent: WorkoutActivityAttributes.ContentState?
    private var throttle: Task<Void, Never>?
    /// The last queued ActivityKit call; each waits for the one before, so they reach iOS in order.
    private var queue: Task<Void, Never>?
    private var cleanedLegacy = false
    /// At most one update every 0.5 s (spec §8.1).
    static let minUpdateInterval: TimeInterval = 0.5

    var isEnabled: @MainActor () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled }
    var client: LiveActivityClient<WorkoutActivityAttributes> = .live

    /// Starts the activity for `attributes`, or updates the one already running for that workout.
    func startOrUpdate(_ attributes: WorkoutActivityAttributes, state: WorkoutActivityAttributes.ContentState) {
        startOrUpdate(attributes) { state }
    }

    /// Like `startOrUpdate(_:state:)`, but `build` runs only when something is sent: at once to start the activity,
    /// otherwise in the throttled flush (nil sends nothing).
    func startOrUpdate(_ attributes: WorkoutActivityAttributes,
                       build: @escaping @MainActor () -> WorkoutActivityAttributes.ContentState?) {
        // Swiped away, or ended by iOS: forget it, so the workout gets a new one (requests only work in the foreground).
        if let id = activityId, !client.activities().contains(where: { $0.id == id && $0.isLive }) { clear() }
        if workoutId != attributes.workoutId {
            reconcile(liveWorkoutId: attributes.workoutId)
        }
        guard activityId == nil else { update(build); return }
        guard isEnabled(), let state = build() else { return }
        Perf.event("liveActivity.request")
        activityId = try? client.request(attributes, Self.content(state))
        workoutId = attributes.workoutId
        lastUpdate = .now
        lastSent = activityId == nil ? nil : state
    }

    /// Throttled update.
    func update(_ state: WorkoutActivityAttributes.ContentState) {
        update { state }
    }

    /// Throttled update whose state is built when it is sent.
    func update(_ build: @escaping @MainActor () -> WorkoutActivityAttributes.ContentState?) {
        guard activityId != nil else { return }
        pending = build
        let wait = Self.minUpdateInterval - Date.now.timeIntervalSince(lastUpdate)
        guard wait > 0 else { flush(); return }
        guard throttle == nil else { return }
        throttle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            // Cancelled by `flushNow` or `clear`: the sleep ends early, and nothing is left to send.
            guard !Task.isCancelled else { return }
            self?.throttle = nil
            self?.flush()
        }
    }

    private func flush() {
        guard let id = activityId, let build = pending else { return }
        pending = nil
        guard let state = build(), state != lastSent else { return }
        lastSent = state
        lastUpdate = .now
        let content = Self.content(state)
        Perf.event("liveActivity.update")
        enqueue { client in await client.update(id, content) }
    }

    /// Finish: a final state, dismissed after `dismissAfter` (`notifications.live_workout.finished_dismiss_min`); with
    /// 0, the default, it leaves the lock screen at once.
    func finish(_ state: WorkoutActivityAttributes.ContentState, dismissAfter: TimeInterval) {
        guard let id = activityId else { return }
        clear()
        let content = Self.content(state)
        let policy = Self.dismissalPolicy(after: dismissAfter, now: .now)
        enqueue { client in await client.end(id, content, policy) }
    }

    /// `.immediate` for no keep time, else a dismissal `seconds` after `now`.
    static func dismissalPolicy(after seconds: TimeInterval, now: Date) -> ActivityUIDismissalPolicy {
        seconds > 0 ? .after(now.addingTimeInterval(seconds)) : .immediate
    }

    /// Discard, sign-out, the switch turned off: end every workout activity at once.
    func endAll() {
        clear()
        // Taken now, so a workout started right after keeps its new activity.
        let ids = client.activities().map(\.id)
        enqueue { client in for id in ids { await client.end(id, nil, .immediate) } }
    }

    /// Launch, app activation and every intent: adopt the live workout's activity, end the others (and, once, any
    /// rest-only activity left by an older build). Only live activities count: a finished workout's "Workout done"
    /// is already ended and stays until its `finished_dismiss_min` (if any), and a dismissed one can't show anything.
    func reconcile(liveWorkoutId: String?) {
        let activities = client.activities().filter(\.isLive).map { (id: $0.id, workoutId: $0.attributes.workoutId) }
        let decision = WorkoutActivityReconciler.decide(activities: activities, liveWorkoutId: liveWorkoutId)
        if decision.adopt != activityId { clear() }
        activityId = decision.adopt
        workoutId = decision.adopt == nil ? nil : liveWorkoutId
        let ending = decision.end
        let legacy = !cleanedLegacy
        cleanedLegacy = true
        enqueue { client in
            for id in ending { await client.end(id, nil, .immediate) }
            if legacy { await Self.endLegacyRestActivities() }
        }
    }

    /// What the adopted activity shows now, e.g. so a relaunched app takes back the rest it counts down.
    func adoptedState() -> WorkoutActivityAttributes.ContentState? {
        guard let id = activityId else { return nil }
        return client.activities().first { $0.id == id }?.content
    }

    /// Sends a held-back update now and waits until ActivityKit has it: the Live Activity buttons call it before
    /// their intent returns, since iOS may suspend the app (launched in the background for the tap) right after.
    func flushNow() async {
        throttle?.cancel()
        throttle = nil
        flush()
        await settled()
    }

    /// Waits for the queued ActivityKit calls.
    func settled() async {
        await queue?.value
    }

    private func clear() {
        throttle?.cancel()
        throttle = nil
        pending = nil
        lastSent = nil
        activityId = nil
        workoutId = nil
    }

    private func enqueue(_ work: @escaping @MainActor (LiveActivityClient<WorkoutActivityAttributes>) async -> Void) {
        let previous = queue
        let client = self.client
        queue = Task { @MainActor in
            await previous?.value
            await work(client)
        }
    }

    static func content(_ state: WorkoutActivityAttributes.ContentState) -> ActivityContent<WorkoutActivityAttributes.ContentState> {
        // While resting the content goes stale when the rest ends, and the widget shows "Go"; a hold's when its side
        // ends. Counting down or switching, the widget counts the next side down itself: stale only once that side is
        // over.
        let staleDate: Date? = switch state.phase {
        case .resting: state.restEndsAt
        case .holding: state.holdEndsAt
        case .switchingSides, .gettingReady: state.holdNextEndsAt
        default: nil
        }
        return ActivityContent(state: state, staleDate: staleDate)
    }

    private nonisolated static func endLegacyRestActivities() async {
        for activity in Activity<RestTimerAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
