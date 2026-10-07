import SwiftData
import SwiftUI

struct AddSkillGoalSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Query(sort: \Skill.name) private var skills: [Skill]
    @Query(filter: #Predicate<SkillGoal> { $0.active && $0.deletedAt == nil }) private var activeGoals: [SkillGoal]
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                section("Strength", kind: "strength")
                section("Flexibility", kind: "flexibility")
            }
            .eddyList()
            .navigationTitle("Add skill goal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
            }
            .alert("Couldn’t add the goal", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func section(_ title: String, kind: String) -> some View {
        let taken = Set(activeGoals.map(\.skillId))
        return EddyListSection(title) {
            ForEach(skills.filter { $0.kind == kind && !taken.contains($0.id) }) { skill in
                Button { add(skill) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(skill.name).foregroundStyle(.ink)
                        Text(skill.skillDescription).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(2)
                    }
                }
                .accessibilityIdentifier("add-skill-\(skill.id)")
            }
        }
    }

    private func add(_ skill: Skill) {
        do {
            try SkillGoalActions.addGoal(skillId: skill.id, context: context)
            try context.save()
            app.requestSync()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
