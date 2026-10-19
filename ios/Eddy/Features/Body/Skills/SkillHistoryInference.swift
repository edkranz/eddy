import Foundation
import SwiftData

/// One step as the inference reads it: its exercise, criterion and prerequisites.
struct SkillInferenceStep: Sendable, Equatable {
    let id: String
    let sort: Int
    let exerciseId: String?
    let criterion: SkillCriterion?
    let requires: [String]
}

extension SkillStep {
    var inferenceStep: SkillInferenceStep {
        SkillInferenceStep(id: id, sort: sort, exerciseId: exerciseId, criterion: criterion, requires: requiresStepIds)
    }
}

/// A logged set as the inference scores it.
struct SkillHistorySet: Sendable, Equatable {
    var workoutId: String
    var exerciseId: String
    var type: String
    var side: String? = nil
    var reps: Int? = nil
    var holdS: Double? = nil
    var durationS: Double? = nil
    var weightKg: Double? = nil
    var addedKg: Double? = nil
}

/// The step the history shows was met, furthest along the ladder: why a goal started where it did.
struct SkillInferenceEvidence: Sendable, Equatable {
    let stepId: String
}

/// Spec §13 K4: where a new skill goal starts, from the athlete's whole workout history. Mirror of the backend's
/// `stepAchieved` / `inferStartStepId` (backend/src/engine/skills.ts), with `qualifies` and `scoreSession`'s met rule.
enum SkillHistoryInference {
    private static func setBased(_ c: SkillCriterion) -> Bool { c.type == .reps || c.type == .hold || c.type == .negatives }

    private static func value(_ c: SkillCriterion, _ s: SkillHistorySet) -> Double? {
        c.type == .hold ? (s.holdS ?? s.durationS) : s.reps.map(Double.init)
    }

    static func qualifies(_ c: SkillCriterion, _ s: SkillHistorySet, bodyweightKg: Double?) -> Bool {
        if s.type == "warmup" { return false }
        if c.type != .negatives && s.type == "negative" { return false }
        guard let v = value(c, s), v > 0 else { return false }
        if c.type == .reps, let pct = c.addedLoadBwPct {
            guard let bodyweightKg else { return false }
            if (s.addedKg ?? s.weightKg ?? 0) < pct / 100 * bodyweightKg { return false }
        }
        if c.type == .negatives, let duration = s.durationS, let reps = s.reps, reps > 0,
           duration / Double(reps) < (c.eccentricS ?? 0) { return false }
        return true
    }

    /// One workout's sets meet the criterion: its top `sets` qualifying values all reach the target (per side when
    /// `per_side`; a set without a side counts for both).
    static func met(_ c: SkillCriterion, sets: [SkillHistorySet], bodyweightKg: Double?) -> Bool {
        guard setBased(c), let target = c.target else { return false }
        let count = c.sets ?? 1
        let qualifying = sets.filter { qualifies(c, $0, bodyweightKg: bodyweightKg) }
        func reaches(_ group: [SkillHistorySet]) -> Bool {
            let top = group.compactMap { value(c, $0) }.sorted(by: >).prefix(count)
            return top.count == count && top.allSatisfy { $0 >= target }
        }
        if c.perSide == true {
            return reaches(qualifying.filter { $0.side != "right" }) && reaches(qualifying.filter { $0.side != "left" })
        }
        return reaches(qualifying)
    }

    static func achieved(_ step: SkillInferenceStep, sets: [SkillHistorySet], bodyweightKg: Double?) -> Bool {
        guard let c = step.criterion, setBased(c) else { return false }
        let ids = SkillCriterion.countingExerciseIds(exerciseId: step.exerciseId, criterion: c)
        let byWorkout = Dictionary(grouping: sets.filter { ids.contains($0.exerciseId) }, by: \.workoutId)
        return byWorkout.values.contains { met(c, sets: $0, bodyweightKg: bodyweightKg) }
    }

    /// The step to start at and the furthest step met (nil without history): the first step in ladder order that is
    /// not achieved and whose prerequisites in the skill all are; the last step when all are. A met step makes every
    /// step it requires achieved too.
    static func start(steps: [SkillInferenceStep], sets: [SkillHistorySet], bodyweightKg: Double?)
        -> (stepId: String?, evidence: SkillInferenceEvidence?) {
        let ordered = steps.sorted { $0.sort < $1.sort }
        let nodes = ordered.map { SkillStepNode(id: $0.id, sort: $0.sort, requires: $0.requires) }
        let inSkill = Set(ordered.map(\.id))
        var done = Set<String>()
        var furthest: SkillInferenceStep?
        for step in ordered where achieved(step, sets: sets, bodyweightKg: bodyweightKg) {
            done.insert(step.id)
            done.formUnion(SkillTreeLogic.ancestors(of: step.id, in: nodes))
            furthest = step
        }
        guard let furthest else { return (SkillTreeLogic.firstStepId(nodes), nil) }
        let open = ordered.first { !done.contains($0.id) && $0.requires.filter(inSkill.contains).allSatisfy(done.contains) }
        return ((open ?? ordered.last)?.id, SkillInferenceEvidence(stepId: furthest.id))
    }

    static func startStepId(steps: [SkillInferenceStep], sets: [SkillHistorySet], bodyweightKg: Double?) -> String? {
        start(steps: steps, sets: sets, bodyweightKg: bodyweightKg).stepId
    }

    /// Every live set of the given exercises in finished, non-deleted workouts.
    static func sets(for exerciseIds: Set<String>, in context: ModelContext) throws -> [SkillHistorySet] {
        let ids = Array(exerciseIds)
        guard !ids.isEmpty else { return [] }
        let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { ids.contains($0.exerciseId) && $0.deletedAt == nil }))
        guard !wexes.isEmpty else { return [] }
        let workoutIds = Array(Set(wexes.map(\.workoutId)))
        let finished = Set(try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { workoutIds.contains($0.id) && $0.deletedAt == nil && $0.endedAt != nil })).map(\.id))
        let byId = Dictionary(uniqueKeysWithValues: wexes.map { ($0.id, $0) })
        let wexIds = wexes.map(\.id)
        return try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { wexIds.contains($0.workoutExerciseId) && $0.deletedAt == nil })).compactMap { set in
            guard let wex = byId[set.workoutExerciseId], finished.contains(wex.workoutId) else { return nil }
            return SkillHistorySet(workoutId: wex.workoutId.uuidString, exerciseId: wex.exerciseId, type: set.type, side: set.side,
                                   reps: set.reps, holdS: set.holdS, durationS: set.durationS, weightKg: set.weightKg,
                                   addedKg: set.addedKg)
        }
    }
}
