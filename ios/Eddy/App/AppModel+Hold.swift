import Foundation

/// The hold timer of the live workout's timed sets: Start on a hold or duration set, and what the hold records.
extension AppModel {
    /// Start on a timed set: its hold (and, for a left-side row, the right side after a switch). A running rest ends:
    /// the set is under way, and its rest follows the hold.
    func startHold(_ set: WorkoutSet, of wex: WorkoutExercise, in session: WorkoutSession, previous: SetSnapshot?) {
        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        guard HoldPlan.isTimed(tracking), !set.isCompleted else { return }
        let segments = HoldPlan.segments(for: set, in: session.sets(for: wex), tracking: tracking, previous: previous)
        restTimer.skip()
        holdTimer.start(segments, exerciseName: exercise?.name ?? wex.exerciseId)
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
                    try? session.complete(set)
                }
            case .finished(let setId, let at):
                guard let (wex, _) = Self.locate(setId, in: session) else { continue }
                startRest(after: wex, in: session, since: at)
            }
        }
    }

    private static func locate(_ setId: UUID, in session: WorkoutSession) -> (WorkoutExercise, WorkoutSet)? {
        for wex in session.exercises {
            if let set = session.sets(for: wex).first(where: { $0.id == setId }) { return (wex, set) }
        }
        return nil
    }
}
