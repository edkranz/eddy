import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Import from Hevy.
struct HevyImportView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var model: HevyImportModel?
    @State private var choosingFile = false
    @State private var searchingFor: String?
    @State private var creatingFor: String?

    var body: some View {
        Group {
            if let model { content(model) } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .eddyScreen()
        .navigationTitle("Import from Hevy")
        .diagnosticsScreen("Import from Hevy")
        .task {
            if model == nil {
                let app = app
                model = HevyImportModel(api: app.api) { try await app.syncEngine?.sync() }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result, let model else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            Task { await model.loadPreview(csv: data) }
        }
        .eddySheet(item: Binding(get: { searchingFor.map(IdentifiedName.init) }, set: { searchingFor = $0?.name })) { item in
            // Mapping past history, not choosing for a workout: avoided exercises stay listed.
            ExercisePickerView(includesAvoided: true) { e in model?.map(item.name, to: e.id) }
        }
        .eddySheet(item: Binding(get: { creatingFor.map(IdentifiedName.init) }, set: { creatingFor = $0?.name })) { item in
            ExerciseEditorView(exercise: nil, initialName: item.name) { e in model?.map(item.name, to: e.id) }
        }
    }

    struct IdentifiedName: Identifiable {
        let name: String
        var id: String { name }
    }

    @ViewBuilder
    private func content(_ model: HevyImportModel) -> some View {
        switch model.phase {
        case .idle:
            EddyEmptyState(title: "Import your Hevy history", systemImage: "square.and.arrow.down",
                           message: "In Hevy: Settings › Export & Import Data › Export workouts.",
                           action: .init("Choose CSV file") { choosingFile = true })
        case .uploading:
            ProgressView("Reading your export…")
        case .preview(let preview):
            List {
                EddyListSection {
                    LabeledContent("Workouts", value: "\(preview.workouts)")
                    LabeledContent("Sets", value: "\(preview.sets)")
                }
                if !preview.unmatched.isEmpty {
                    EddyListSection("Match these exercises") {
                        ForEach(preview.unmatched, id: \.hevyName) { u in
                            mappingRow(model, u)
                        }
                    } footer: {
                        Text("Remembered for next time.")
                    }
                }
                EddyListSection {
                    Button("Import \(preview.workouts) workouts") { Task { await model.commit() } }
                        .disabled(!model.canCommit)
                    Button("Choose a different file") { choosingFile = true }
                }
            }
            .eddyList()
        case .committing:
            ProgressView("Importing and syncing…")
        case .done(let result):
            EddyEmptyState(title: "Import complete", systemImage: "checkmark.square", message: result.summary,
                           action: .init("Import another file", kind: .secondary) { model.reset(); choosingFile = true })
        case .failed(let message):
            EddyEmptyState(title: "Import failed", systemImage: "exclamationmark.square", message: message,
                           action: .init("Try again") { model.reset() })
        }
    }

    private func mappingRow(_ model: HevyImportModel, _ u: HevyUnmatched) -> some View {
        let selected = model.mappings[u.hevyName]
        let selectedName = selected.flatMap { id in
            u.suggestions.first { $0.exerciseId == id }?.name ?? (try? Exercise.find(id: id, in: context))?.name
        }
        // The choice is a menu, not text: it stacks under the row.
        return VStack(alignment: .leading, spacing: 2) {
            EddyRow(u.hevyName)
            Menu {
                ForEach(u.suggestions, id: \.exerciseId) { s in
                    Button("\(s.name) (\(Int((s.score * 100).rounded()))%)") { model.map(u.hevyName, to: s.exerciseId) }
                }
                Divider()
                Button("Search library…") { searchingFor = u.hevyName }
                Button("Create custom exercise…") { creatingFor = u.hevyName }
            } label: {
                HStack {
                    if selected == nil { EddyBang() }
                    Text(selectedName ?? "Choose an exercise").foregroundStyle(.ink).underline()
                    Image(systemName: "chevron.up.chevron.down").font(.eddy(.caption))
                }
                .eddyText(.body)
            }
            .eddyRowDetail()
        }
    }
}
