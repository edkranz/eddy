import SwiftUI

/// A GTG program in a List (Train → GTG, Settings → Notifications): its exercise, its schedule
/// (`GTGProgramSummary`), today's sets where given, and an Active switch. The row opens `destination`.
struct GTGProgramRow<Destination: View>: View {
    let program: GTGProgram
    /// The exercise's name (the screen looks every program's up in one fetch).
    let name: String
    /// Today's sets and reps; nil leaves the line out.
    var today: GTGDaySummary?
    @ViewBuilder var destination: Destination
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        let snapshot = program.snapshot(exerciseName: name)
        HStack(spacing: 12) {
            NavigationLink {
                destination
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    EddyRow(name)
                    // One line when it fits; on narrow phones the days drop to their own line.
                    ViewThatFits(in: .horizontal) {
                        Text(GTGProgramSummary.schedule(snapshot)).lineLimit(1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GTGProgramSummary.repsAndWindow(snapshot))
                            Text(GTGProgramSummary.days(snapshot.weekdays))
                        }
                    }
                    .eddyRowDetail()
                    if let today {
                        Text(GTGProgramSummary.today(today)).eddyRowDetail()
                    }
                }
            }
            .accessibilityIdentifier("gtg-program-\(name)")
            Toggle("Active", isOn: Binding(get: { program.active }, set: { setActive($0) }))
                .labelsHidden()
                .accessibilityIdentifier("gtg-active-\(name)")
        }
    }

    /// Syncs and reschedules the prompts (an inactive program sends none).
    private func setActive(_ active: Bool) {
        program.active = active
        program.touch()
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }
}
