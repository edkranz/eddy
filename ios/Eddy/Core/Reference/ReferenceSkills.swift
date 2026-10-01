import Foundation
import SwiftData

struct SkillDTO: Decodable, Sendable {
    let id: String
    let name: String
    let kind: String
    let straightArm: Bool
    let description: String
    let refVersion: Int

    enum CodingKeys: String, CodingKey {
        case id, name, kind, description
        case straightArm = "straight_arm"
        case refVersion = "ref_version"
    }
}

struct SkillStepDTO: Decodable, Sendable {
    let id: String
    let skillId: String
    let sort: Int
    let exerciseId: String?
    let name: String
    let criterion: SkillCriterion
    let refVersion: Int

    enum CodingKeys: String, CodingKey {
        case id, sort, name, criterion
        case skillId = "skill_id"
        case exerciseId = "exercise_id"
        case refVersion = "ref_version"
    }
}

struct SkillStepPrereqDTO: Decodable, Sendable, Equatable {
    let stepId: String
    let requiresStepId: String

    enum CodingKeys: String, CodingKey {
        case stepId = "step_id"
        case requiresStepId = "requires_step_id"
    }
}

struct SkillReferencePayload: Decodable, Sendable {
    var skills: [SkillDTO]?
    var skillSteps: [SkillStepDTO]?
    var skillStepPrereqs: [SkillStepPrereqDTO]?

    enum CodingKeys: String, CodingKey {
        case skills
        case skillSteps = "skill_steps"
        case skillStepPrereqs = "skill_step_prereqs"
    }
}

enum ReferenceSkills {
    /// Upserts skills and steps by id. Prerequisites replace the edge list of every step they mention.
    static func apply(_ payload: SkillReferencePayload, in context: ModelContext) throws {
        let skills = payload.skills ?? []
        let steps = payload.skillSteps ?? []
        let prereqs = payload.skillStepPrereqs ?? []
        if skills.isEmpty && steps.isEmpty && prereqs.isEmpty { return }

        let existingSkills = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Skill>()).map { ($0.id, $0) })
        for dto in skills {
            if let skill = existingSkills[dto.id] {
                skill.name = dto.name
                skill.kind = dto.kind
                skill.straightArm = dto.straightArm
                skill.skillDescription = dto.description
                skill.refVersion = dto.refVersion
            } else {
                context.insert(Skill(id: dto.id, name: dto.name, kind: dto.kind, straightArm: dto.straightArm,
                                     skillDescription: dto.description, refVersion: dto.refVersion))
            }
        }

        var requires: [String: [String]] = [:]
        for p in prereqs { requires[p.stepId, default: []].append(p.requiresStepId) }

        let encoder = JSONEncoder()
        var stepsById = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<SkillStep>()).map { ($0.id, $0) })
        for dto in steps {
            let data = try encoder.encode(dto.criterion)
            let edges = (requires[dto.id] ?? []).sorted()
            if let step = stepsById[dto.id] {
                step.skillId = dto.skillId
                step.sort = dto.sort
                step.exerciseId = dto.exerciseId
                step.name = dto.name
                step.criterionData = data
                step.requiresStepIds = edges
                step.refVersion = dto.refVersion
            } else {
                let step = SkillStep(id: dto.id, skillId: dto.skillId, sort: dto.sort, exerciseId: dto.exerciseId,
                                     name: dto.name, criterionData: data, requiresStepIds: edges, refVersion: dto.refVersion)
                context.insert(step)
                stepsById[dto.id] = step
            }
        }
        let payloadStepIds = Set(steps.map(\.id))
        for (stepId, edges) in requires where !payloadStepIds.contains(stepId) {
            stepsById[stepId]?.requiresStepIds = edges.sorted()
        }
    }
}
