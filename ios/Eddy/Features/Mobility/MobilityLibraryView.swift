import SwiftData
import SwiftUI

/// The bundled mobility routines (Train → Mobility): start one as a live workout (its holds use the hold timer), or
/// copy it into My routines.
struct MobilityLibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var errorMessage: String?
    @State private var installed: Set<String> = []
    private let templates = RoutineTemplateCatalog.bundled

    var body: some View {
        List {
            EddyListSection {
                ForEach(templates) { template in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(template.name).font(.eddy(.headline))
                        // Two lines of the description; VoiceOver reads all of it.
                        Text(template.description).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(2)
                            .accessibilityLabel(template.description)
                        HStack(spacing: 6) {
                            EddyButton("Start") { start(template) }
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
        .alert("Can't start the routine", isPresented: Binding(get: { errorMessage != nil },
                                                             set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func start(_ template: RoutineTemplate) {
        do { try app.startWorkout(template: template.doc, name: template.name) } catch { errorMessage = error.localizedDescription }
    }

    private func refresh() {
        for template in templates where RoutineTemplateInstaller.isInstalled(template, in: context) {
            installed.insert(template.id)
        }
    }

    private func install(_ template: RoutineTemplate) {
        guard (try? RoutineTemplateInstaller.install(template, in: context)) != nil else { return }
        installed.insert(template.id)
        app.requestSync()
    }
}
