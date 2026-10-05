import Foundation
import SwiftData

/// Local mutations; each marks the row dirty with `touch()` so the next sync pushes it.
@MainActor
enum SkillGoalActions {
    /// Starts a goal at the first step, or resumes the existing goal for the skill.
    @discardableResult
    static func addGoal(skillId: String, context: ModelContext, now: Date = .now) throws -> SkillGoal {
        let steps = try context.fetch(FetchDescriptor<SkillStep>(
            predicate: #Predicate { $0.skillId == skillId },
            sortBy: [SortDescriptor(\.sort)]
        ))
        let first = SkillTreeLogic.firstStepId(steps.map(\.node))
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
            return goal
        }
        let goal = SkillGoal(
            id: UUIDv7.make(), skillId: skillId, currentStepId: first, startedAt: now,
            stepHistory: first.map { [SkillStepHistoryEntry(stepId: $0, at: now)] } ?? [], now: now
        )
        context.insert(goal)
        goal.touch()
        return goal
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
