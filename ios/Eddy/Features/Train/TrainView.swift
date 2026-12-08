import SwiftData
import SwiftUI

enum TrainSegment: String, CaseIterable, Identifiable {
    case routines, skills, mobility, gtg, library
    var id: String { rawValue }
    var title: String {
        switch self {
        case .routines: "Routines"
        case .skills: "Skills"
        case .mobility: "Mobility"
        case .gtg: "GTG"
        case .library: "Library"
        }
    }
}

/// Train tab: Routines (by folder, plus "start empty workout"), Skills (M5), Mobility (M7), grease-the-groove programs
/// (M8) and the exercise library.
struct TrainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<RoutineFolder> { $0.deletedAt == nil }, sort: \RoutineFolder.sort)
    private var folders: [RoutineFolder]
    @Query(filter: #Predicate<Routine> { $0.deletedAt == nil }, sort: \Routine.sort)
    private var routines: [Routine]

    @State private var editingRoutine: EditTarget?
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""
    @State private var segment: TrainSegment = .routines
    @State private var addingGTG = false

    struct EditTarget: Identifiable {
        let id = UUID()
        var routine: Routine?
        var folderId: UUID?
    }

    struct FolderPrompt: Identifiable {
        let id = UUID()
        var folder: RoutineFolder?
    }

    private var store: RoutineStore { RoutineStore(context: context) }

    var body: some View {
        EddyTabStack {
            Group {
                switch segment {
                case .routines: routinesList
                case .skills: SkillsView()
                case .mobility: MobilityLibraryView()
                case .gtg: GTGProgramListView()
                case .library: ExerciseListContent(onSelect: nil)
                }
            }
            // Segment content sits close under the picker, the same on every segment.
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollsToTopOnTabReselect()
            // The chips ride under the bar, not above the list in a stack, so the large title collapses into the bar
            // as the segment scrolls (see `BodyView`).
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    // The big title is pinned with the chips, so it never scrolls up through the bar's buttons.
                    EddyPinnedTitle("Train")
                    // Grey Ledger §7.9: the segments as chips, scrolling sideways when they don't fit.
                    ScrollView(.horizontal, showsIndicators: false) {
                        EddyChips(options: TrainSegment.allCases, selection: $segment) { $0.title }
                            .padding(.horizontal, EddyLayout.gutter)
                    }
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("trainSegment")
                }
                // Paper under the chips and no scroll edge effect: either, reaching up into the bar, hid the large title.
                .background(.paper, ignoresSafeAreaEdges: [])
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .eddyScreen()
            .navigationTitle("")
            // Inline and blank: the big title is `EddyPinnedTitle`, pinned above the chips.
            .navigationBarTitleDisplayMode(.inline)
            .diagnosticsScreen("Train")
            .navigationDestination(for: UUID.self) { id in RoutineDetailView(routineId: id) }
            .toolbar {
                if segment == .routines {
                    EddyBarItem(placement: .topBarLeading) { EddyEditKey() }
                    EddyBarMenu("Add", systemImage: "plus", identifier: "trainAddMenu") {
                        Button("New routine", systemImage: "list.bullet.rectangle") { editingRoutine = EditTarget() }
                        Button("New folder", systemImage: "folder.badge.plus") { folderName = ""; folderPrompt = FolderPrompt() }
                    }
                }
                if segment == .gtg {
                    EddyBarItem("Add GTG program", systemImage: "plus", identifier: "gtgAdd") { addingGTG = true }
                }
            }
            .settingsToolbar()
            .eddySheet(item: $editingRoutine) { target in
                RoutineEditorView(routine: target.routine, initialFolderId: target.folderId)
            }
            .eddySheet(isPresented: $addingGTG) {
                NavigationStack { GTGProgramEditorView(program: nil, defaultWindow: app.notificationPrefs.gtgDefaultWindow) }
            }
            .alert(folderPrompt?.folder == nil ? "New folder" : "Rename folder",
                   isPresented: $folderPrompt.isPresent) {
                TextField("Name", text: $folderName)
                Button("Save") {
                    let name = folderName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    if let folder = folderPrompt?.folder { try? store.renameFolder(folder, to: name) }
                    else { _ = try? store.createFolder(name: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var routinesList: some View {
        // Every routine's exercise names in one fetch (was one per item per row).
        let names = Exercise.names(for: routines.flatMap { $0.doc.allItems.map(\.exerciseId) }, in: context)
        return List {
            EddyListSection {
                EddyAddButton("Start empty workout") { app.startEmptyWorkout() }
            }
            routineSection(title: "My routines", folderId: nil, names: names)
            ForEach(folders) { folder in
                routineSection(title: folder.name, folderId: folder.id, names: names)
                    .contextMenu {
                        Button("Rename folder") { folderName = folder.name; folderPrompt = FolderPrompt(folder: folder) }
                        Button("Delete folder", role: .destructive) { try? store.deleteFolder(folder) }.eddyMenuTint()
                    }
            }
        }
        .eddyList()
    }

    @ViewBuilder
    private func routineSection(title: String, folderId: UUID?, names: [String: String]) -> some View {
        let items = routines.filter { $0.folderId == folderId }
        EddyListSection(title) {
            ForEach(items) { r in
                NavigationLink(value: r.id) {
                    EddyRow(r.name, subtitle: Self.summary(of: r, names: names), subtitleLines: 1)
                }
                .accessibilityIdentifier("routine-\(r.name)")
                .contextMenu {
                    Button("Edit") { editingRoutine = EditTarget(routine: r) }
                    Button("Duplicate") { _ = try? store.duplicate(r) }
                    Menu("Move to folder") {
                        Button("No folder") { try? store.move(r, toFolder: nil) }
                        ForEach(folders) { f in Button(f.name) { try? store.move(r, toFolder: f.id) } }
                    }
                    Button("Delete", role: .destructive) { try? store.deleteRoutine(r) }.eddyMenuTint()
                }
            }
            .onMove { from, to in try? store.moveRoutines(in: folderId, from: from, to: to) }
            .onDelete { idx in for i in idx { try? store.deleteRoutine(items[i]) } }
            EddyAddButton("New routine") { editingRoutine = EditTarget(folderId: folderId) }
        }
    }

    static func summary(of routine: Routine, names: [String: String]) -> String {
        let list = routine.doc.allItems.map { names[$0.exerciseId] ?? $0.exerciseId }
        return list.isEmpty ? "No exercises" : list.joined(separator: ", ")
    }
}

/// Routine preview with Start and Edit.
struct RoutineDetailView: View {
    let routineId: UUID
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.eddyPalette) private var palette
    @State private var editing = false

    var body: some View {
        let routine = try? Routine.find(id: routineId, in: context)
        List {
            if let routine {
                EddyListSection {
                    VStack(alignment: .leading, spacing: 6) {
                        EddyButton("Start routine") { app.startWorkout(routine: routine) }
                            .accessibilityIdentifier("startRoutine")
                        if let notes = routine.notes { Text(notes).eddyText(.body).foregroundStyle(.ink2) }
                    }
                    .padding(.vertical, 6)
                }
                let cards = Exercise.cards(for: routine.doc.allItems.map(\.exerciseId), in: context)   // one fetch
                ForEach(routine.doc.blocks, id: \.kind) { block in
                    // A superset's rows lie on a band of tray under its title, as on a plan's page.
                    let runs = SupersetGrouping.runs(block.items.map(\.superset))
                    EddyListSection(block.kind.title) {
                        ForEach(Array(block.items.enumerated()), id: \.element.id) { index, item in
                            if let run = runs[index], run.isFirst {
                                SupersetTitle(label: run.label, count: run.count)
                                    .accessibilityAddTraits(.isHeader)
                                    .listRowBackground(EddyCardRowFill(fill: palette.tray))
                            }
                            PlanExerciseRow(item: item, name: cards[item.exerciseId]?.name ?? item.exerciseId,
                                            formatter: app.formatter,
                                            lines: [Self.describe(item, showRIR: app.tracksRIR)],
                                            thumbnail: cards[item.exerciseId]?.thumbnail, showsChevron: false)
                                .listRowBackground(EddyCardRowFill(fill: runs[index] == nil ? nil : palette.tray))
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationTitle(routine?.name ?? "Routine")
        .diagnosticsScreen("Routine")
        .toolbar {
            EddyBarItem("Edit") { editing = true }
        }
        .eddySheet(isPresented: $editing) {
            RoutineEditorView(routine: routine, initialFolderId: routine?.folderId)
        }
    }

    /// "3 × 8–12 @2 · rest 2:00" ("@2" only when effort is logged)
    static func describe(_ item: TemplateItem, showRIR: Bool = true) -> String {
        let working = item.sets.filter { $0.type != .warmup }
        var parts: [String] = []
        if let first = working.first {
            var reps = ""
            if let lo = first.repsMin, let hi = first.repsMax { reps = lo == hi ? "\(lo)" : "\(lo)–\(hi)" }
            else if let r = first.repsMin ?? first.repsMax { reps = "\(r)" }
            else if let h = first.holdS { reps = TimeText.short(h) }
            parts.append("\(working.count) × \(reps)" + ((showRIR ? first.rirTarget : nil).map { " @\($0)" } ?? ""))
        }
        if let rest = item.restS { parts.append("rest \(TimeText.short(Double(rest)))") }
        return parts.joined(separator: " · ")
    }
}
