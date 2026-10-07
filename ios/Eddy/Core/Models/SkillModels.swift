import Foundation
import SwiftData

/// Reference row (`skills`). `skillDescription` maps the `description` column (reserved in Core Data).
@Model
final class Skill {
    @Attribute(.unique) var id: String
    var name: String
    /// strength | flexibility
    var kind: String
    var straightArm: Bool
    var skillDescription: String
    var refVersion: Int

    init(id: String, name: String, kind: String, straightArm: Bool, skillDescription: String, refVersion: Int) {
        self.id = id
        self.name = name
        self.kind = kind
        self.straightArm = straightArm
        self.skillDescription = skillDescription
        self.refVersion = refVersion
    }
}

/// Reference row (`skill_steps`) plus its `skill_step_prereqs` edges.
@Model
final class SkillStep {
    @Attribute(.unique) var id: String
    var skillId: String
    var sort: Int
    var exerciseId: String?
    var name: String
    var criterionData: Data
    var requiresStepIds: [String]
    var refVersion: Int

    init(id: String, skillId: String, sort: Int, exerciseId: String?, name: String, criterionData: Data, requiresStepIds: [String], refVersion: Int) {
        self.id = id
        self.skillId = skillId
        self.sort = sort
        self.exerciseId = exerciseId
        self.name = name
        self.criterionData = criterionData
        self.requiresStepIds = requiresStepIds
        self.refVersion = refVersion
    }

    var criterion: SkillCriterion? {
        try? JSONDecoder().decode(SkillCriterion.self, from: criterionData)
    }
}

struct SkillStepHistoryEntry: Codable, Sendable, Equatable {
    var stepId: String
    var at: Date
}

/// Synced (`user_skill_goals`). A new local goal starts dirty so the next sync pushes it.
@Model
final class SkillGoal {
    #Index<SkillGoal>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var skillId: String
    var currentStepId: String?
    var active: Bool
    var startedAt: Date
    var stepHistoryData: Data
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), skillId: String, currentStepId: String?, active: Bool = true, startedAt: Date,
         stepHistory: [SkillStepHistoryEntry] = [], now: Date = .now) {
        self.id = id
        self.skillId = skillId
        self.currentStepId = currentStepId
        self.active = active
        self.startedAt = startedAt
        self.stepHistoryData = (try? JSONEncoder().encode(stepHistory)) ?? Data("[]".utf8)
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }

    var stepHistory: [SkillStepHistoryEntry] {
        get { (try? JSONDecoder().decode([SkillStepHistoryEntry].self, from: stepHistoryData)) ?? [] }
        set { stepHistoryData = (try? JSONEncoder().encode(newValue)) ?? Data("[]".utf8) }
    }
}

/// Synced (`skill_measurements`). Values are metric: cm, deg or s.
@Model
final class SkillMeasurement {
    #Index<SkillMeasurement>([\.needsSync])
    @Attribute(.unique) var id: UUID
    var skillId: String
    var stepId: String?
    var metric: String
    var value: Double
    var unit: String
    var at: Date
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    @Attribute(hashModifier: EddySchema.indexHashModifier) var needsSync: Bool

    init(id: UUID = UUIDv7.make(), skillId: String, stepId: String?, metric: String, value: Double, unit: String, at: Date,
         now: Date = .now) {
        self.id = id
        self.skillId = skillId
        self.stepId = stepId
        self.metric = metric
        self.value = value
        self.unit = unit
        self.at = at
        self.createdAt = now
        self.updatedAt = now
        self.deletedAt = nil
        self.serverSeq = 0
        self.needsSync = true
    }
}
