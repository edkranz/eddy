import Foundation
import SwiftData

/// A goal just added, and the step the history showed was already met when it did not start at the first step.
struct SkillGoalStart {
    let goal: SkillGoal
    let inferredFrom: SkillInferenceEvidence?
}

/// Local mutations; each marks the row dirty with `touch()` so the next sync pushes it.
@MainActor
enum SkillGoalActions {
    /// Starts a goal where the workout history already is (spec §13 K4: past every step a workout met), else at the first
    /// step; or resumes the existing goal for the skill.
    @discardableResult
    static func addGoal(skillId: String, context: ModelContext, now: Date = .now) throws -> SkillGoalStart {
        let steps = try context.fetch(FetchDescriptor<SkillStep>(
            predicate: #Predicate { $0.skillId == skillId },
            sortBy: [SortDescriptor(\.sort)]
        ))
        let inference = steps.map(\.inferenceStep)
        let exerciseIds = inference.reduce(into: Set<String>()) {
            $0.formUnion(SkillCriterion.countingExerciseIds(exerciseId: $1.exerciseId, criterion: $1.criterion))
        }
        let bodyweight = (try? HistoryStore.bodyweights(in: context))?.last?.kg
        let start = SkillHistoryInference.start(steps: inference, sets: try SkillHistoryInference.sets(for: exerciseIds, in: context),
                                                bodyweightKg: bodyweight)
        let first = start.stepId
        let existing = try context.fetch(FetchDescriptor<SkillGoal>(
            predicate: #Predicate { $0.skillId == skillId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        ))
        if let goal = existing.first {
            goal.active = true
            if goal.currentStepId == nil, let first {
                goal.currentStepId = first
                goal.stepHistory.append(SkillStepHistoryEntry(stepId: first, at: now))
            }
            goal.touch()
            return SkillGoalStart(goal: goal, inferredFrom: nil)
        }
        let goal = SkillGoal(
            id: UUIDv7.make(), skillId: skillId, currentStepId: first, startedAt: now,
            stepHistory: first.map { [SkillStepHistoryEntry(stepId: $0, at: now)] } ?? [], now: now
        )
        context.insert(goal)
        goal.touch()
        return SkillGoalStart(goal: goal, inferredFrom: start.evidence)
    }

    static func setCurrentStep(_ goal: SkillGoal, to stepId: String, now: Date = .now) {
        guard goal.currentStepId != stepId else { return }
        goal.currentStepId = stepId
        goal.stepHistory.append(SkillStepHistoryEntry(stepId: stepId, at: now))
        goal.touch()
    }

    static func pause(_ goal: SkillGoal) {
        goal.active = false
        goal.touch()
    }

    /// Soft delete (synced tombstone, like MCP's delete_skill_goal). Measurements stay; re-adding starts a new goal.
    static func delete(_ goal: SkillGoal, context: ModelContext, now: Date = .now) throws {
        goal.markDeleted(at: now)
        try context.save()
    }

    @discardableResult
    static func logMeasurement(skillId: String, stepId: String?, metric: String, value: Double, unit: String,
                               at: Date, context: ModelContext) -> SkillMeasurement {
        let m = SkillMeasurement(id: UUIDv7.make(), skillId: skillId, stepId: stepId, metric: metric, value: value, unit: unit, at: at)
        context.insert(m)
        m.touch()
        return m
    }
}
