import SwiftData
import SwiftUI

struct AddSkillGoalSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Query(sort: \Skill.name) private var skills: [Skill]
    @Query(filter: #Predicate<SkillGoal> { $0.active && $0.deletedAt == nil }) private var activeGoals: [SkillGoal]
    @State private var errorMessage: String?
    /// Spec §13 K4: where a goal started when the history showed earlier steps were already met.
    @State private var startNote: StartNote?

    private struct StartNote: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var body: some View {
        NavigationStack {
            List {
                section("Strength", kind: "strength")
                section("Flexibility", kind: "flexibility")
            }
            .eddyList()
            .navigationTitle("Add skill goal")
            .toolbar {
                EddyCancelItem { dismiss() }
            }
            .eddyErrorAlert("Couldn’t add the goal", message: $errorMessage)
            .alert(startNote?.title ?? "", isPresented: Binding(get: { startNote != nil }, set: { if !$0 { startNote = nil } })) {
                Button("Done") { dismiss() }
            } message: {
                Text(startNote?.message ?? "")
            }
        }
    }

    private func section(_ title: String, kind: String) -> some View {
        let taken = Set(activeGoals.map(\.skillId))
        return EddyListSection(title) {
            ForEach(skills.filter { $0.kind == kind && !taken.contains($0.id) }) { skill in
                Button { add(skill) } label: {
                    EddyRow(skill.name, subtitle: skill.skillDescription, prominence: .secondary, subtitleLines: 2)
                }
                .accessibilityIdentifier("add-skill-\(skill.id)")
            }
        }
    }

    /// "Starting at Box pistol" / "You've already done Bulgarian split squat: 3 × 8 per side."
    private static func note(for start: SkillGoalStart, in context: ModelContext) -> StartNote? {
        guard let evidence = start.inferredFrom, let currentId = start.goal.currentStepId else { return nil }
        let evidenceId = evidence.stepId
        let steps = (try? context.fetch(FetchDescriptor<SkillStep>(
            predicate: #Predicate { $0.id == currentId || $0.id == evidenceId }))) ?? []
        guard let current = steps.first(where: { $0.id == currentId }),
              let done = steps.first(where: { $0.id == evidenceId }) else { return nil }
        let what = done.criterion.map { "\(done.name): \($0.displayText)" } ?? done.name
        return StartNote(title: "Starting at \(current.name)", message: "Your workouts show you've already done \(what).")
    }

    private func add(_ skill: Skill) {
        do {
            let start = try SkillGoalActions.addGoal(skillId: skill.id, context: context)
            try context.save()
            app.requestSync()
            if let note = Self.note(for: start, in: context) {
                startNote = note
            } else {
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
