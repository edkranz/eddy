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
        .sheet(item: Binding(get: { searchingFor.map(IdentifiedName.init) }, set: { searchingFor = $0?.name })) { item in
            ExercisePickerView { e in model?.map(item.name, to: e.id) }.presentationBackground(.paper)
        }
        .sheet(item: Binding(get: { creatingFor.map(IdentifiedName.init) }, set: { creatingFor = $0?.name })) { item in
            ExerciseEditorView(exercise: nil, initialName: item.name) { e in model?.map(item.name, to: e.id) }
                .presentationBackground(.paper)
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
            VStack(spacing: 12) {
                EddyEmptyState(title: "Import your Hevy history", systemImage: "square.and.arrow.down",
                               message: "In Hevy: Settings › Export & Import Data › Export workouts.")
                    .fixedSize(horizontal: false, vertical: true)
                EddyButton("Choose CSV file") { choosingFile = true }
            }
            .padding(EddyLayout.gutter)
        case .uploading:
            ProgressView("Reading your export…")
        case .preview(let preview):
            List {
                EddyListSection {
                    LabeledContent("Workouts", value: "\(preview.workouts)")
                    LabeledContent("Sets", value: "\(preview.sets)")
                }
                if !preview.unmatched.isEmpty {
                    EddyListSection {
                        ForEach(preview.unmatched, id: \.hevyName) { u in
                            mappingRow(model, u)
                        }
                    } header: {
                        EddyListHeader("Match these exercises")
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
            VStack(spacing: 12) {
                EddyEmptyState(title: "Import complete", systemImage: "checkmark.square", message: result.summary)
                    .fixedSize(horizontal: false, vertical: true)
                EddyButton("Import another file", kind: .secondary) { model.reset(); choosingFile = true }
            }
            .padding(EddyLayout.gutter)
        case .failed(let message):
            VStack(spacing: 12) {
                EddyEmptyState(title: "Import failed", systemImage: "exclamationmark.square", message: message)
                    .fixedSize(horizontal: false, vertical: true)
                EddyButton("Try again") { model.reset() }
            }
            .padding(EddyLayout.gutter)
        }
    }

    private func mappingRow(_ model: HevyImportModel, _ u: HevyUnmatched) -> some View {
        let selected = model.mappings[u.hevyName]
        let selectedName = selected.flatMap { id in
            u.suggestions.first { $0.exerciseId == id }?.name ?? (try? Exercise.find(id: id, in: context))?.name
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(u.hevyName).font(.eddy(.headline))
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
            }
        }
    }
}
