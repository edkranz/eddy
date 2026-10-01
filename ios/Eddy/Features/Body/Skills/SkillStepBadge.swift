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
}

struct SkillStepBadgeView: View {
    let exerciseId: String
    @Query(filter: #Predicate<SkillGoal> { $0.active && $0.deletedAt == nil }) private var goals: [SkillGoal]
    @Query private var steps: [SkillStep]
    @Query private var skills: [Skill]

    var body: some View {
        if let info = SkillStepBadgeResolver.badge(forExercise: exerciseId, goals: goals, steps: steps, skills: skills) {
            Label(info.text, systemImage: "figure.gymnastics")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .accessibilityIdentifier("skill-step-badge")
        }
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
