import Foundation

/// The hold timer of the live workout's timed sets: Start on a hold or duration set, and what the hold records.
extension AppModel {
    /// Start on a timed set: the countdown to get ready (Settings › Hold countdown), then its hold (and, for a left-side
    /// row, the right side after a switch). A running rest ends: the set is under way, and its rest follows the hold.
    func startHold(_ set: WorkoutSet, of wex: WorkoutExercise, in session: WorkoutSession, previous: SetSnapshot?) {
        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        guard HoldPlan.isTimed(tracking), !set.isCompleted else { return }
        let segments = HoldPlan.segments(for: set, in: session.sets(for: wex), tracking: tracking, previous: previous)
        restTimer.skip()
        Breadcrumbs.add(.workout, "Hold started: \(session.crumbName(set))")
        holdTimer.start(segments, countdown: holdCountdownS,
                        restAfter: session.restSeconds(after: wex, defaultRestS: defaultRestS),
                        exerciseName: exercise?.name ?? wex.exerciseId)
    }

    /// After every change of the hold: it is saved with the workout (a relaunch takes it back), the "Rest over" alert
    /// for the rest after it is scheduled ahead, and the Live Activity follows.
    func holdChanged() {
        if let session = activeSession, session.workout.endedAt == nil { session.saveHold(holdTimer.state) }
        syncHoldRestAlert()
        refreshWorkoutActivity()
    }

    /// A hold ending while the app is asleep starts its rest only when the app next runs, so the rest's alert is
    /// scheduled ahead, as the rest-over notification itself: the real rest's replaces it. With no hold (or one that
    /// counts up) and no rest running, none is pending.
    func syncHoldRestAlert() {
        guard !restTimer.isActive else { return }
        if let end = holdTimer.state.plannedRestEnd, let session = activeSession {
            let held = Set(holdTimer.state.segments.map(\.setId))
            presenter.show(endsAt: end, workoutName: session.workout.name,
                           detail: nextSetDetail(in: session, assumingDone: held))
        } else {
            presenter.cancel()
        }
    }

    /// A relaunch (or a cold launch for a lock-screen button): the hold saved with the workout comes back and is
    /// caught up; without one, hold notifications left pending go.
    func restoreHold(in session: WorkoutSession) {
        let saved = session.savedHold
        let name = saved?.currentSetId.flatMap { Self.locate($0, in: session) }.map { wex, _ in
            session.exercise(for: wex)?.name ?? wex.exerciseId
        }
        holdTimer.restore(name == nil ? nil : saved, exerciseName: name ?? "")
        // No hold back (none saved, garbled, or its set gone): its ahead-scheduled "Rest over" goes too.
        if !holdTimer.isActive { syncHoldRestAlert() }
    }

    /// A side held: its seconds go into the set (still editable) and the set is ticked. The hold over: the normal rest,
    /// counted from when the hold ended.
    func holdRecorded(_ events: [HoldTimerState.Event]) {
        guard let session = activeSession, session.workout.endedAt == nil else { return }
        for event in events {
            switch event {
            case .recorded(let setId, let seconds, _, _):
                guard let (wex, set) = Self.locate(setId, in: session) else { continue }
                let duration = session.exercise(for: wex)?.tracking == .duration
                let write: (WorkoutSet) -> Void = { if duration { $0.durationS = Double(seconds) } else { $0.holdS = Double(seconds) } }
                if set.isCompleted {
                    try? session.update(set, write)
                } else {
                    write(set)
                    // As a tick does: what the row shows for last time (its weight) is logged with the hold.
                    try? session.complete(set, fallback: session.previousMatch(for: set, of: wex))
                }
            case .finished(let setId, let at):
                guard let (wex, _) = Self.locate(setId, in: session) else { continue }
                startRest(after: wex, in: session, since: at)
            }
        }
    }

    static func locate(_ setId: UUID, in session: WorkoutSession) -> (WorkoutExercise, WorkoutSet)? {
        for wex in session.exercises {
            if let set = session.sets(for: wex).first(where: { $0.id == setId }) { return (wex, set) }
        }
        return nil
    }
}
