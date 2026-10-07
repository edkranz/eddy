import SwiftData
import SwiftUI

struct SkillStepBadgeInfo: Equatable, Sendable {
    enum Kind: Sendable { case current, next }
    let kind: Kind
    let skillName: String
    let stepName: String
    let position: Int
    let total: Int

    var text: String {
        kind == .current ? "\(skillName) · step \(position)/\(total)" : "\(skillName) · next step"
    }
}

enum SkillStepBadgeResolver {
    /// The active goal whose current step (or, failing that, next step) uses this exercise.
    static func badge(forExercise exerciseId: String, goals: [SkillGoal], steps: [SkillStep], skills: [Skill]) -> SkillStepBadgeInfo? {
        let active = goals.filter { $0.active && $0.deletedAt == nil }.sorted { $0.skillId < $1.skillId }
        for kind in [SkillStepBadgeInfo.Kind.current, .next] {
            for goal in active {
                let ladder = steps.filter { $0.skillId == goal.skillId }.sorted { $0.sort < $1.sort }
                let targetId = kind == .current
                    ? goal.currentStepId
                    : SkillTreeLogic.nextStepId(from: goal.currentStepId, in: ladder.map(\.node))
                guard let targetId,
                      let index = ladder.firstIndex(where: { $0.id == targetId }),
                      ladder[index].exerciseId == exerciseId else { continue }
                let name = skills.first { $0.id == goal.skillId }?.name ?? goal.skillId
                return SkillStepBadgeInfo(kind: kind, skillName: name, stepName: ladder[index].name,
                                          position: index + 1, total: ladder.count)
            }
        }
        return nil
    }

    /// Every exercise's badge at once (the same choice as `badge(forExercise:)`: a current step beats a next step, then
    /// goals by skill id), so a workout resolves its badges once instead of once per exercise.
    static func badges(goals: [SkillGoal], steps: [SkillStep], skills: [Skill]) -> [String: SkillStepBadgeInfo] {
        let active = goals.filter { $0.active && $0.deletedAt == nil }.sorted { $0.skillId < $1.skillId }
        let ladders = Dictionary(grouping: steps, by: \.skillId).mapValues { $0.sorted { $0.sort < $1.sort } }
        let names = Dictionary(skills.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var result: [String: SkillStepBadgeInfo] = [:]
        for kind in [SkillStepBadgeInfo.Kind.current, .next] {
            for goal in active {
                let ladder = ladders[goal.skillId] ?? []
                let targetId = kind == .current
                    ? goal.currentStepId
                    : SkillTreeLogic.nextStepId(from: goal.currentStepId, in: ladder.map(\.node))
                guard let targetId, let index = ladder.firstIndex(where: { $0.id == targetId }),
                      let exerciseId = ladder[index].exerciseId, result[exerciseId] == nil else { continue }
                result[exerciseId] = SkillStepBadgeInfo(
                    kind: kind, skillName: names[goal.skillId] ?? goal.skillId, stepName: ladder[index].name,
                    position: index + 1, total: ladder.count)
            }
        }
        return result
    }
}

/// The badges of the active skill goals, from 3 queries: views pass each exercise its entry.
@MainActor
struct SkillStepBadges: DynamicProperty {
    @Query(filter: #Predicate<SkillGoal> { $0.active && $0.deletedAt == nil }) private var goals: [SkillGoal]
    @Query private var steps: [SkillStep]
    @Query private var skills: [Skill]

    var byExercise: [String: SkillStepBadgeInfo] {
        SkillStepBadgeResolver.badges(goals: goals, steps: steps, skills: skills)
    }
}

/// "Planche · step 4/8".
struct SkillStepBadgeLabel: View {
    let info: SkillStepBadgeInfo?

    var body: some View {
        if let info {
            Text(info.text)
                .eddyText(.micro)
                .foregroundStyle(.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .overlay { Rectangle().strokeBorder(.ink, lineWidth: EddyStroke.frame) }
                .accessibilityIdentifier("skill-step-badge")
        }
    }
}

struct SkillStepBadgeView: View {
    let exerciseId: String
    private var badges = SkillStepBadges()

    init(exerciseId: String) {
        self.exerciseId = exerciseId
    }

    var body: some View {
        SkillStepBadgeLabel(info: badges.byExercise[exerciseId])
    }
}

extension View {
    /// Shows "Planche · step 4/8" beside a live-workout exercise that is a skill step.
    func skillStepBadge(exerciseId: String) -> some View {
        HStack(spacing: 6) {
            self
            SkillStepBadgeView(exerciseId: exerciseId)
        }
    }
}
