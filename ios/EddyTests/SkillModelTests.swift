import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
enum SkillTestSupport {
    /// The app's real schema (EddySchema.models), in memory, so the test also proves the models are registered.
    static func container() throws -> ModelContainer {
        let container = try EddySchema.makeContainer(inMemory: true)
        TestContainers.keep(container)
        return container
    }

    static func date(_ iso: String) throws -> Date {
        try #require(ISO8601.date(from: iso))
    }

    static func step(_ id: String, skill: String, sort: Int, exercise: String?, requires: [String], criterion: SkillCriterion) throws -> SkillStep {
        SkillStep(id: id, skillId: skill, sort: sort, exerciseId: exercise, name: id,
                  criterionData: try JSONEncoder().encode(criterion), requiresStepIds: requires, refVersion: 1)
    }
}

@MainActor
struct SkillModelTests {
    static let sample = """
    {"skills":[{"id":"planche","name":"Planche","kind":"strength","straight_arm":true,"description":"Straight-arm balance.","ref_version":3}],
     "skill_steps":[
       {"id":"planche-lean","skill_id":"planche","sort":1,"exercise_id":"planche-lean","name":"Planche lean","criterion":{"type":"hold","sets":3,"target":30},"ref_version":3},
       {"id":"planche-frog-stand","skill_id":"planche","sort":2,"exercise_id":"frog-stand","name":"Frog stand","criterion":{"type":"hold","sets":3,"target":30},"ref_version":3}],
     "skill_step_prereqs":[{"step_id":"planche-lean","requires_step_id":"dips-bar-dip"},{"step_id":"planche-frog-stand","requires_step_id":"planche-lean"}]}
    """

    @Test func criterionDecodesAndLabelsLikeTheBackend() throws {
        let decode = { (json: String) in try JSONDecoder().decode(SkillCriterion.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"type":"reps","sets":3,"target":8,"max_rir":2}"#).displayText == "3 × 8 (RIR ≤ 2)")
        #expect(try decode(#"{"type":"reps","sets":3,"target":10,"max_rir":2,"per_side":true}"#).displayText == "3 × 10 per side (RIR ≤ 2)")
        #expect(try decode(#"{"type":"reps","sets":3,"target":5,"max_rir":2,"added_load_bw_pct":40}"#).displayText == "3 × 5 at +40% BW (RIR ≤ 2)")
        #expect(try decode(#"{"type":"hold","sets":3,"target":15}"#).displayText == "3 × 15 s")
        #expect(try decode(#"{"type":"negatives","sets":3,"target":5,"eccentric_s":5}"#).displayText == "3 × 5 negatives (5 s down)")
        #expect(try decode(#"{"type":"measurement","metric":"fingertip_to_floor","unit":"cm","comparator":"lte","target":0}"#).displayText == "Fingertip to floor ≤ 0 cm")
        #expect(try decode(#"{"type":"measurement","metric":"straight_leg_raise","unit":"deg","comparator":"gte","target":110}"#).displayText == "Straight leg raise ≥ 110°")
        #expect(try decode(#"{"type":"self_assessed","description":"Palms flat."}"#).displayText == "Palms flat.")
    }

    @Test func appliesSkillsStepsAndPrerequisites() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let payload = try JSONDecoder().decode(SkillReferencePayload.self, from: Data(Self.sample.utf8))
        try ReferenceSkills.apply(payload, in: context)

        let skills = try context.fetch(FetchDescriptor<Skill>())
        #expect(skills.map(\.id) == ["planche"])
        #expect(skills.first?.straightArm == true)
        #expect(skills.first?.skillDescription == "Straight-arm balance.")
        let steps = try context.fetch(FetchDescriptor<SkillStep>(sortBy: [SortDescriptor(\.sort)]))
        #expect(steps.map(\.id) == ["planche-lean", "planche-frog-stand"])
        #expect(steps[0].requiresStepIds == ["dips-bar-dip"])
        #expect(steps[1].criterion == SkillCriterion(type: .hold, sets: 3, target: 30))
    }

    @Test func reapplyingUpdatesInsteadOfDuplicating() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        try ReferenceSkills.apply(try JSONDecoder().decode(SkillReferencePayload.self, from: Data(Self.sample.utf8)), in: context)
        let renamed = Self.sample.replacingOccurrences(of: "\"Frog stand\"", with: "\"Frog stand (bent arm)\"")
        try ReferenceSkills.apply(try JSONDecoder().decode(SkillReferencePayload.self, from: Data(renamed.utf8)), in: context)
        let steps = try context.fetch(FetchDescriptor<SkillStep>())
        #expect(steps.count == 2)
        #expect(steps.contains { $0.name == "Frog stand (bent arm)" })
    }

    @Test func bundledReferenceContainsTheSkillTrees() throws {
        let url = try #require(Bundle.main.url(forResource: "reference", withExtension: "json"))
        let payload = try JSONDecoder().decode(SkillReferencePayload.self, from: Data(contentsOf: url))
        #expect(payload.skills?.count == 25)
        let planche = (payload.skillSteps ?? []).filter { $0.skillId == "planche" }.sorted { $0.sort < $1.sort }.map(\.id)
        #expect(planche == [
            "planche-lean", "planche-frog-stand", "planche-straight-arm-frog", "planche-tuck",
            "planche-advanced-tuck", "planche-straddle", "planche-half-lay", "planche-full",
        ])
        #expect(payload.skillStepPrereqs?.contains(SkillStepPrereqDTO(stepId: "planche-lean", requiresStepId: "dips-bar-dip")) == true)
    }

    @Test func goalRowRoundTrips() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let t = try SkillTestSupport.date("2026-09-30T21:04:05.123Z")
        let goal = SkillGoal(id: UUID(), skillId: "planche", currentStepId: "planche-tuck", startedAt: t,
                             stepHistory: [SkillStepHistoryEntry(stepId: "planche-tuck", at: t)], now: t)
        let row = goal.toRow()
        #expect(row["active"] == .bool(true))
        #expect(row["started_at"] == .string("2026-09-30T21:04:05.123Z"))
        #expect(row["step_history"] == .array([.object(["step_id": .string("planche-tuck"), "at": .string("2026-09-30T21:04:05.123Z")])]))
        #expect(row["deleted_at"] == .null)

        var incoming = row
        incoming["server_seq"] = .number(42)
        try SkillGoal.apply(row: incoming, in: context)
        let stored = try #require(try context.fetch(FetchDescriptor<SkillGoal>()).first)
        #expect(stored.id == goal.id)
        #expect(stored.serverSeq == 42)
        #expect(stored.needsSync == false)
        #expect(stored.stepHistory == [SkillStepHistoryEntry(stepId: "planche-tuck", at: t)])
    }

    @Test func applyKeepsANewerLocalEdit() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let old = try SkillTestSupport.date("2026-09-01T00:00:00.000Z")
        let local = SkillGoal(id: UUID(), skillId: "planche", currentStepId: "planche-straddle", startedAt: old)
        context.insert(local)
        local.touch()
        var stale = local.toRow()
        stale["current_step_id"] = .string("planche-tuck")
        stale["updated_at"] = .string("2026-09-01T00:00:00.000Z")
        try SkillGoal.apply(row: stale, in: context)
        #expect(local.currentStepId == "planche-straddle")
        #expect(local.needsSync == true)
    }

    @Test func measurementRowRoundTrips() throws {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let t = try SkillTestSupport.date("2026-09-30T08:00:00.000Z")
        let m = SkillMeasurement(id: UUID(), skillId: "toe-touch", stepId: nil, metric: "fingertip_to_floor", value: -3.5, unit: "cm", at: t, now: t)
        let row = m.toRow()
        #expect(row["value"] == .number(-3.5))
        #expect(row["step_id"] == .null)
        try SkillMeasurement.apply(row: row, in: context)
        let stored = try #require(try context.fetch(FetchDescriptor<SkillMeasurement>()).first)
        #expect(stored.metric == "fingertip_to_floor")
        #expect(stored.value == -3.5)
        #expect(stored.at == t)
    }

    @Test func dirtyRowsAreFetchedAndSignOutWipesThem() throws {
        let context = try SkillTestSupport.container().mainContext
        let now = Date()
        context.insert(SkillGoal(id: UUIDv7.make(), skillId: "planche", currentStepId: "planche-lean", startedAt: now))
        context.insert(SkillMeasurement(id: UUIDv7.make(), skillId: "toe-touch", stepId: nil, metric: "fingertip_to_floor",
                                        value: 12, unit: "cm", at: now))
        try context.save()
        #expect(try SkillGoal.fetchDirty(in: context).count == 1)
        #expect(try SkillMeasurement.fetchDirty(in: context).count == 1)
        #expect(SyncRegistry.type(forTable: "user_skill_goals") == SkillGoal.self)
        #expect(SyncRegistry.type(forTable: "skill_measurements") == SkillMeasurement.self)
        try LocalStore.wipeUserData(context)
        #expect(try context.fetch(FetchDescriptor<SkillGoal>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SkillMeasurement>()).isEmpty)
    }
}
