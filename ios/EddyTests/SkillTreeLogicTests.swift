import Foundation
import SwiftData
import Testing
@testable import Eddy

struct SkillTreeLogicTests {
    // a → b → c → p1 → p2 (pistol branch) and c → s1 → s2 (shrimp branch); a also requires a step of another skill.
    let tree: [SkillStepNode] = [
        SkillStepNode(id: "a", sort: 1, requires: ["other-x"]),
        SkillStepNode(id: "b", sort: 2, requires: ["a"]),
        SkillStepNode(id: "c", sort: 3, requires: ["b"]),
        SkillStepNode(id: "p1", sort: 4, requires: ["c"]),
        SkillStepNode(id: "p2", sort: 5, requires: ["p1"]),
        SkillStepNode(id: "s1", sort: 6, requires: ["c"]),
        SkillStepNode(id: "s2", sort: 7, requires: ["s1"]),
    ]

    @Test func nextStepMatchesTheBackend() {
        #expect(SkillTreeLogic.nextStepId(from: nil, in: tree) == "a")
        #expect(SkillTreeLogic.nextStepId(from: "c", in: tree) == "p1")
        #expect(SkillTreeLogic.nextStepId(from: "p2", in: tree) == nil)
        #expect(SkillTreeLogic.nextStepId(from: "s2", in: tree) == nil)
    }

    @Test func nextStepIdFallsBackToTheFirstStep() {
        #expect(SkillTreeLogic.nextStepId(from: "retired-step", in: tree) == "a")
    }

    @Test func previousStepIgnoresOtherSkills() {
        #expect(SkillTreeLogic.previousStepId(from: "s1", in: tree) == "c")
        #expect(SkillTreeLogic.previousStepId(from: "a", in: tree) == nil)
        #expect(SkillTreeLogic.previousStepId(from: nil, in: tree) == nil)
    }

    @Test func statuses() {
        let status = { (id: String) in SkillTreeLogic.status(of: id, current: "c", in: tree) }
        #expect(status("a") == .done)
        #expect(status("b") == .done)
        #expect(status("c") == .current)
        #expect(status("p1") == .next)
        #expect(status("s1") == .next)
        #expect(status("p2") == .locked)
        #expect(SkillTreeLogic.status(of: "a", current: nil, in: tree) == .next)
        #expect(SkillTreeLogic.status(of: "b", current: nil, in: tree) == .locked)
    }

    @Test func branchParent() {
        #expect(SkillTreeLogic.branchParent(of: tree[5], in: tree) == "c")
        #expect(SkillTreeLogic.branchParent(of: tree[3], in: tree) == nil)
        #expect(SkillTreeLogic.branchParent(of: tree[0], in: tree) == nil)
    }

    @Test func advancesCountForwardMovesSinceADate() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let day: TimeInterval = 86_400
        let history = [
            SkillStepHistoryEntry(stepId: "a", at: now - 30 * day),
            SkillStepHistoryEntry(stepId: "b", at: now - 20 * day),
            SkillStepHistoryEntry(stepId: "c", at: now - 10 * day),
            SkillStepHistoryEntry(stepId: "b", at: now - 5 * day),
            SkillStepHistoryEntry(stepId: "c", at: now - 2 * day),
        ]
        #expect(SkillTreeLogic.advances(in: history, nodes: tree, since: now - 14 * day) == 2)
    }
}

@MainActor
struct SkillGoalActionsTests {
    private func seeded() throws -> ModelContainer {
        let container = try SkillTestSupport.container()
        let context = container.mainContext
        let hold = SkillCriterion(type: .hold, sets: 3, target: 15)
        context.insert(Skill(id: "planche", name: "Planche", kind: "strength", straightArm: true, skillDescription: "x", refVersion: 1))
        context.insert(try SkillTestSupport.step("planche-lean", skill: "planche", sort: 1, exercise: "planche-lean", requires: ["dips-bar-dip"], criterion: hold))
        context.insert(try SkillTestSupport.step("planche-frog-stand", skill: "planche", sort: 2, exercise: "frog-stand", requires: ["planche-lean"], criterion: hold))
        context.insert(try SkillTestSupport.step("planche-tuck", skill: "planche", sort: 3, exercise: "tuck-planche", requires: ["planche-frog-stand"], criterion: hold))
        try context.save()
        return container
    }

    @Test func addGoalStartsAtTheFirstStep() throws {
        let container = try seeded()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: container.mainContext, now: now).goal
        #expect(goal.currentStepId == "planche-lean")
        #expect(goal.stepHistory == [SkillStepHistoryEntry(stepId: "planche-lean", at: now)])
        #expect(goal.needsSync)
    }

    @Test func addGoalResumesAPausedGoal() throws {
        let container = try seeded()
        let context = container.mainContext
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        SkillGoalActions.setCurrentStep(goal, to: "planche-tuck")
        SkillGoalActions.pause(goal)
        let again = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        #expect(again.id == goal.id)
        #expect(again.active)
        #expect(again.currentStepId == "planche-tuck")
        #expect(try context.fetch(FetchDescriptor<SkillGoal>()).count == 1)
    }

    @Test func setCurrentStepAppendsHistoryOnlyOnChange() throws {
        let container = try seeded()
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: container.mainContext).goal
        SkillGoalActions.setCurrentStep(goal, to: "planche-frog-stand")
        SkillGoalActions.setCurrentStep(goal, to: "planche-frog-stand")
        #expect(goal.stepHistory.map(\.stepId) == ["planche-lean", "planche-frog-stand"])
    }

    /// Delete is a synced tombstone (the server and MCP's delete_skill_goal see it); re-adding starts a fresh goal.
    @Test func deleteTombstonesTheGoal() throws {
        let container = try seeded()
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        try context.save()
        goal.needsSync = false
        try SkillGoalActions.delete(goal, context: context, now: now)
        #expect(goal.deletedAt == now)
        #expect(goal.needsSync)
        #expect(goal.toRow()["deleted_at"] != .null)
        let again = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        #expect(again.id != goal.id)
    }

    @Test func logMeasurementInsertsADirtyRow() throws {
        let container = try seeded()
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        let m = SkillGoalActions.logMeasurement(skillId: "toe-touch", stepId: nil, metric: "fingertip_to_floor",
                                                value: -2, unit: "cm", at: at, context: container.mainContext)
        #expect(m.value == -2)
        #expect(m.needsSync)
        #expect(try container.mainContext.fetch(FetchDescriptor<SkillMeasurement>()).count == 1)
    }

    @Test func badgeShowsTheCurrentOrNextStep() throws {
        let container = try seeded()
        let context = container.mainContext
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        SkillGoalActions.setCurrentStep(goal, to: "planche-frog-stand")
        let goals = try context.fetch(FetchDescriptor<SkillGoal>())
        let steps = try context.fetch(FetchDescriptor<SkillStep>())
        let skills = try context.fetch(FetchDescriptor<Skill>())

        let current = SkillStepBadgeResolver.badge(forExercise: "frog-stand", goals: goals, steps: steps, skills: skills)
        #expect(current?.text == "Planche · step 2/3")
        let next = SkillStepBadgeResolver.badge(forExercise: "tuck-planche", goals: goals, steps: steps, skills: skills)
        #expect(next?.text == "Planche · next step")
        #expect(SkillStepBadgeResolver.badge(forExercise: "pullups", goals: goals, steps: steps, skills: skills) == nil)

        SkillGoalActions.pause(goal)
        #expect(SkillStepBadgeResolver.badge(forExercise: "frog-stand", goals: goals, steps: steps, skills: skills) == nil)
    }

    /// perf M8: the workout resolves every exercise's badge at once, with the per-exercise answer.
    @Test func allBadgesAtOnceMatchTheOneByOneAnswer() throws {
        let container = try seeded()
        let context = container.mainContext
        let goal = try SkillGoalActions.addGoal(skillId: "planche", context: context).goal
        SkillGoalActions.setCurrentStep(goal, to: "planche-frog-stand")
        let goals = try context.fetch(FetchDescriptor<SkillGoal>())
        let steps = try context.fetch(FetchDescriptor<SkillStep>())
        let skills = try context.fetch(FetchDescriptor<Skill>())
        let all = SkillStepBadgeResolver.badges(goals: goals, steps: steps, skills: skills)
        for exerciseId in Set(steps.compactMap(\.exerciseId)).union(["pullups"]) {
            #expect(all[exerciseId] == SkillStepBadgeResolver.badge(forExercise: exerciseId, goals: goals, steps: steps, skills: skills))
        }
        #expect(all["frog-stand"]?.text == "Planche · step 2/3")
    }
}

@MainActor
struct MeasurementOptionsTests {
    @Test func listsEachMetricOnceInLadderOrder() throws {
        func m(_ metric: String, _ unit: String) -> SkillCriterion {
            SkillCriterion(type: .measurement, target: 0, metric: metric, unit: unit, comparator: "lte")
        }
        let steps = [
            try SkillTestSupport.step("ms-160", skill: "ms", sort: 3, exercise: nil, requires: ["ms-140"], criterion: m("straddle_angle", "deg")),
            try SkillTestSupport.step("ms-120", skill: "ms", sort: 1, exercise: nil, requires: [], criterion: m("straddle_angle", "deg")),
            try SkillTestSupport.step("ms-full", skill: "ms", sort: 4, exercise: nil, requires: ["ms-160"], criterion: m("pubis_to_floor", "cm")),
            try SkillTestSupport.step("ms-held", skill: "ms", sort: 5, exercise: nil, requires: ["ms-full"],
                                      criterion: SkillCriterion(type: .selfAssessed, selfDescription: "Held.")),
        ]
        #expect(LogMeasurementSheet.options(for: steps) == [
            MetricOption(metric: "straddle_angle", unit: "deg"),
            MetricOption(metric: "pubis_to_floor", unit: "cm"),
        ])
    }
}
