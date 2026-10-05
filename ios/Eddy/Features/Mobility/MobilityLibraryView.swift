import SwiftData
import SwiftUI

/// The bundled guided routines (Train tab → Mobility routines): start one hands-free, or copy it into My routines.
struct MobilityLibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var guidedSession: GuidedSession?
    @State private var errorMessage: String?
    @State private var installed: Set<String> = []
    @State private var minutes: [String: Int] = [:]
    private let templates = RoutineTemplateCatalog.bundled

    var body: some View {
        List(templates) { template in
            VStack(alignment: .leading, spacing: 8) {
                Text(template.name).font(.headline)
                Text(template.description).font(.subheadline).foregroundStyle(.secondary)
                if let m = minutes[template.id] {
                    Text("\(m) min").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        start(GuidedSession(name: template.name, doc: template.doc, routineId: nil, plannedWorkoutId: nil))
                    } label: {
                        Text("Start").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    let isInstalled = installed.contains(template.id)
                    Button { install(template) } label: {
                        Text(isInstalled ? "Added" : "Add").frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel(isInstalled ? "In my routines" : "Add to my routines")
                    .buttonStyle(.bordered)
                    .disabled(isInstalled)
                }
            }
            .padding(.vertical, 4)
        }
        .navigationTitle("Mobility")
        .task { refresh() }
        .fullScreenCover(item: $guidedSession) { GuidedPlayerScreen(session: $0) }
        .guidedStartAlert($errorMessage)
    }

    private func start(_ session: GuidedSession) {
        do { guidedSession = try app.beginGuided(session) } catch { errorMessage = error.localizedDescription }
    }

    private func refresh() {
        let lookup = GuidedExerciseLookup(context: context)
        for template in templates {
            let seconds = GuidedPlanBuilder.totalSeconds(GuidedPlanBuilder.build(template.doc, lookup: lookup.info(for:)))
            minutes[template.id] = Int((Double(seconds) / 60).rounded())
            if RoutineTemplateInstaller.isInstalled(template, in: context) { installed.insert(template.id) }
        }
    }

    private func install(_ template: RoutineTemplate) {
        guard (try? RoutineTemplateInstaller.install(template, in: context)) != nil else { return }
        installed.insert(template.id)
        app.requestSync()
    }
}

extension View {
    /// The alert shown when a guided session can't start (a live workout is in progress).
    func guidedStartAlert(_ message: Binding<String?>) -> some View {
        alert("Can't start the routine", isPresented: Binding(get: { message.wrappedValue != nil },
                                                             set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
