import SwiftData
import SwiftUI

/// The bundled guided routines (Train → Mobility): start one hands-free, or copy it into My routines.
struct MobilityLibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var guidedSession: GuidedSession?
    @State private var errorMessage: String?
    @State private var installed: Set<String> = []
    @State private var minutes: [String: Int] = [:]
    private let templates = RoutineTemplateCatalog.bundled

    var body: some View {
        List {
            EddyListSection {
                ForEach(templates) { template in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(template.name).font(.eddy(.headline))
                            Spacer(minLength: 8)
                            if let m = minutes[template.id] {
                                Text("\(m) min").font(.eddy(.caption)).foregroundStyle(.ink2)
                            }
                        }
                        // Two lines of the description; VoiceOver reads all of it.
                        Text(template.description).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(2)
                            .accessibilityLabel(template.description)
                        HStack(spacing: 6) {
                            EddyButton("Start") {
                                start(GuidedSession(name: template.name, doc: template.doc, routineId: nil, plannedWorkoutId: nil))
                            }
                            let isInstalled = installed.contains(template.id)
                            EddyButton(isInstalled ? "Added" : "Add", kind: .secondary) { install(template) }
                                .accessibilityLabel(isInstalled ? "In my routines" : "Add to my routines")
                                .disabled(isInstalled)
                        }
                    }
                    .padding(.vertical, EddyLayout.rowPad)
                }
            }
        }
        .eddyList()
        .navigationTitle("Train")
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
