import Foundation

/// A workout's exercises and sets as the cursor sees them (value types, so the cursor stays pure).
struct CursorExercise: Equatable, Sendable {
    let id: UUID
    let superset: String?
    let sets: [CursorSet]
}

struct CursorSet: Equatable, Sendable {
    let id: UUID
    let completed: Bool
    let side: SetSide?
}

/// Which set the lock screen's "Done set" completes next (notifications spec §8.1). Pure.
///
/// The order follows the workout: exercises in order; inside a superset round-robin (A1, B1, A2, B2), matching
/// `WorkoutSession.restSeconds(after:)`, which only rests after the group's last exercise; per-side rows one after
/// the other. The next set is the first that is neither completed nor skipped.
enum LiveWorkoutCursor {
    struct Position: Equatable, Sendable {
        let exerciseIndex: Int
        let setId: UUID
    }

    static func order(_ exercises: [CursorExercise]) -> [Position] {
        var out: [Position] = []
        var index = 0
        while index < exercises.count {
            guard let label = exercises[index].superset else {
                out += exercises[index].sets.map { Position(exerciseIndex: index, setId: $0.id) }
                index += 1
                continue
            }
            var end = index
            while end + 1 < exercises.count, exercises[end + 1].superset == label { end += 1 }
            // Round r of each member: its r-th set per side, so a per-side exercise contributes its left and right rows.
            let members = (index...end).map { Self.rounds(of: exercises[$0].sets) }
            for round in 0..<(members.map(\.count).max() ?? 0) {
                for (offset, memberRounds) in members.enumerated() where round < memberRounds.count {
                    out += memberRounds[round].map { Position(exerciseIndex: index + offset, setId: $0.id) }
                }
            }
            index = end + 1
        }
        return out
    }

    /// The set after `skipped` and completed sets, or nil when every set is done.
    static func next(_ exercises: [CursorExercise], skipped: Set<UUID> = []) -> Position? {
        let pending = pendingIds(exercises, skipped: skipped)
        return order(exercises).first { pending.contains($0.setId) }
    }

    /// The set after `next` (the "Next:" line), or nil.
    static func following(_ exercises: [CursorExercise], skipped: Set<UUID> = []) -> Position? {
        let pending = pendingIds(exercises, skipped: skipped)
        return Array(order(exercises).filter { pending.contains($0.setId) }.dropFirst()).first
    }

    /// The row the live workout scrolls to after `ticked` is ticked: the cursor's next set, counting `ticked` as done
    /// (the input may be read before the tick lands). Nil when nothing is left.
    static func scrollTarget(afterTicking ticked: UUID, _ exercises: [CursorExercise], skipped: Set<UUID> = []) -> UUID? {
        next(exercises, skipped: skipped.union([ticked]))?.setId
    }

    private static func pendingIds(_ exercises: [CursorExercise], skipped: Set<UUID>) -> Set<UUID> {
        Set(exercises.flatMap(\.sets).filter { !$0.completed && !skipped.contains($0.id) }.map(\.id))
    }

    /// Sets grouped into rounds: the n-th row of each side (or the n-th row when the exercise has no sides).
    private static func rounds(of sets: [CursorSet]) -> [[CursorSet]] {
        var counters: [SetSide?: Int] = [:]
        var rounds: [[CursorSet]] = []
        for set in sets {
            let n = counters[set.side, default: 0]
            counters[set.side] = n + 1
            if n < rounds.count { rounds[n].append(set) } else { rounds.append([set]) }
        }
        return rounds
    }
}
