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
            ExercisePickerView { e in model?.map(item.name, to: e.id) }
        }
        .sheet(item: Binding(get: { creatingFor.map(IdentifiedName.init) }, set: { creatingFor = $0?.name })) { item in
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
            ContentUnavailableView {
                Label("Import your Hevy history", systemImage: "square.and.arrow.down")
            } description: {
                Text("In Hevy: Profile → Settings → Export & Import Data → Export workouts. Then choose the CSV here.")
            } actions: {
                Button("Choose CSV file") { choosingFile = true }.buttonStyle(.borderedProminent)
            }
        case .uploading:
            ProgressView("Reading your export…")
        case .preview(let preview):
            List {
                Section {
                    LabeledContent("Workouts", value: "\(preview.workouts)")
                    LabeledContent("Sets", value: "\(preview.sets)")
                }
                if !preview.unmatched.isEmpty {
                    Section {
                        ForEach(preview.unmatched, id: \.hevyName) { u in
                            mappingRow(model, u)
                        }
                    } header: {
                        Text("Match these exercises")
                    } footer: {
                        Text("Your choices are remembered for future imports.")
                    }
                }
                Section {
                    Button("Import \(preview.workouts) workouts") { Task { await model.commit() } }
                        .disabled(!model.canCommit)
                    Button("Choose a different file") { choosingFile = true }
                }
            }
        case .committing:
            ProgressView("Importing and syncing…")
        case .done(let result):
            ContentUnavailableView {
                Label("Import complete", systemImage: "checkmark.circle")
            } description: {
                Text("\(result.importedWorkouts) workouts imported, \(result.skippedDuplicates) already present.")
            } actions: {
                Button("Import another file") { model.reset(); choosingFile = true }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Import failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { model.reset() }
            }
        }
    }

    private func mappingRow(_ model: HevyImportModel, _ u: HevyUnmatched) -> some View {
        let selected = model.mappings[u.hevyName]
        let selectedName = selected.flatMap { id in
            u.suggestions.first { $0.exerciseId == id }?.name ?? (try? Exercise.find(id: id, in: context))?.name
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(u.hevyName).font(.headline)
            Menu {
                ForEach(u.suggestions, id: \.exerciseId) { s in
                    Button("\(s.name) (\(Int((s.score * 100).rounded()))%)") { model.map(u.hevyName, to: s.exerciseId) }
                }
                Divider()
                Button("Search library…") { searchingFor = u.hevyName }
                Button("Create custom exercise…") { creatingFor = u.hevyName }
            } label: {
                HStack {
                    Text(selectedName ?? "Choose an exercise").foregroundStyle(selected == nil ? .red : .accentColor)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
        }
    }
}
