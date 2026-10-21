import Foundation
import SwiftData

/// A value copy of a logged set, used for "previous" hints and summaries.
struct SetSnapshot: Equatable, Sendable {
    var type: SetType = .normal
    var side: SetSide?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var reps: Int?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    var rir: Int?

    init(type: SetType = .normal, side: SetSide? = nil, weightKg: Double? = nil, addedKg: Double? = nil,
         assistKg: Double? = nil, reps: Int? = nil, holdS: Double? = nil, durationS: Double? = nil,
         distanceM: Double? = nil, rir: Int? = nil) {
        self.type = type; self.side = side; self.weightKg = weightKg; self.addedKg = addedKg
        self.assistKg = assistKg; self.reps = reps; self.holdS = holdS; self.durationS = durationS
        self.distanceM = distanceM; self.rir = rir
    }

    init(_ s: WorkoutSet) {
        self.init(type: s.setType, side: s.setSide, weightKg: s.weightKg, addedKg: s.addedKg,
                  assistKg: s.assistKg, reps: s.reps, holdS: s.holdS, durationS: s.durationS,
                  distanceM: s.distanceM, rir: s.rir)
    }
}

enum PreviousPerformance {
    /// Completed sets of `exerciseId` from the most recent finished workout that logged it,
    /// excluding `excludingWorkoutId` (the live workout).
    @MainActor
    static func lastSets(exerciseId: String, excludingWorkoutId: UUID?, in context: ModelContext) throws -> [SetSnapshot] {
        let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil }))
        let workoutIds = Array(Set(wexes.map(\.workoutId))).filter { $0 != excludingWorkoutId }
        guard !workoutIds.isEmpty else { return [] }
        let workouts = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { workoutIds.contains($0.id) && $0.endedAt != nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        for w in workouts {
            let inWorkout = wexes.filter { $0.workoutId == w.id }.sorted { $0.sort < $1.sort }
            var out: [SetSnapshot] = []
            for e in inWorkout {
                out += try WorkoutSet.forExercise(e.id, in: context)
                    .filter { $0.isCompleted || w.isImported }.map(SetSnapshot.init)
            }
            if !out.isEmpty { return out }
        }
        return []
    }

    /// Previous set shown next to row `index` of the given type: warm-ups match warm-ups by
    /// position, every other type matches the non-warm-up sets by position (Hevy behaviour).
    static func match(previous: [SetSnapshot], type: SetType, index: Int) -> SetSnapshot? {
        let pool = previous.filter { (type == .warmup) == ($0.type == .warmup) }
        return pool.indices.contains(index) ? pool[index] : nil
    }

    /// "60 kg × 8 @2", "+10 kg × 5", "−16 kg × 6", "BW × 12", "L 45s", "5.00 km · 25:00".
    static func describe(_ s: SetSnapshot, tracking: TrackingType, formatter: UnitFormatter, showRIR: Bool = true) -> String {
        let side = s.side.map { $0 == .left ? "L " : "R " } ?? ""
        // A loaded hold or carry leads with its weight: "16 kg · 45 s". Bodyweight ones (no weight, or 0) read as before.
        let loadPrefix = (s.weightKg ?? 0) > 0 ? "\(formatter.format(kg: s.weightKg ?? 0)) · " : ""
        let rir = (showRIR ? s.rir : nil).map { " @\($0 >= 5 ? "5+" : String($0))" } ?? ""
        switch tracking {
        case .weightReps:
            return "\(side)\(s.weightKg.map(formatter.format(kg:)) ?? "–") × \(s.reps.map(String.init) ?? "–")\(rir)"
        case .bodyweightReps, .repsPerSide:
            let load: String
            if let added = s.addedKg, added > 0 { load = "+\(formatter.format(kg: added))" }
            else if let assist = s.assistKg, assist > 0 { load = "−\(formatter.format(kg: assist))" }
            else if let w = s.weightKg, w > 0 { load = formatter.format(kg: w) }
            else { load = "BW" }
            return "\(side)\(load) × \(s.reps.map(String.init) ?? "–")\(rir)"
        case .hold, .holdPerSide:
            return "\(side)\(loadPrefix)\(s.holdS.map(TimeText.short) ?? "–")\(rir)"
        case .duration:
            return s.durationS.map(TimeText.short) ?? "–"   // no weight: the server takes none on a timed set
        case .distanceDuration:
            let d = s.distanceM.map(formatter.distance(meters:)) ?? "–"
            return "\(loadPrefix)\(d) · \(s.durationS.map(TimeText.short) ?? "–")"
        }
    }
}
