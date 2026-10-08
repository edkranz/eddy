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
            VStack(spacing: 0) {
                // Grey Ledger §7.9: the segments as chips, scrolling sideways when they don't fit.
                ScrollView(.horizontal, showsIndicators: false) {
                    EddyChips(options: TrainSegment.allCases, selection: $segment) { $0.title }
                        .padding(.horizontal, EddyLayout.gutter)
                }
                .padding(.bottom, 4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("trainSegment")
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
            }
            .eddyScreen()
            .navigationTitle("Train")
            .navigationDestination(for: UUID.self) { id in RoutineDetailView(routineId: id) }
            .toolbar {
                if segment == .routines {
                    ToolbarItem(placement: .topBarLeading) { EddyEditKey() }
                        .eddyBarKeys()
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("New routine", systemImage: "list.bullet.rectangle") { editingRoutine = EditTarget() }
                            Button("New folder", systemImage: "folder.badge.plus") { folderName = ""; folderPrompt = FolderPrompt() }
                        } label: { EddyBarKey { Image(systemName: "plus") } }
                        .accessibilityLabel("Add")
                        .accessibilityIdentifier("trainAddMenu")
                    }
                    .eddyBarKeys()
                }
                if segment == .gtg {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add GTG program", systemImage: "plus") { addingGTG = true }
                            .eddyBarKey()
                            .accessibilityIdentifier("gtgAdd")
                    }
                    .eddyBarKeys()
                }
            }
            .settingsToolbar()
            .sheet(item: $editingRoutine) { target in
                RoutineEditorView(routine: target.routine, initialFolderId: target.folderId)
                    .presentationBackground(.paper)
            }
            .sheet(isPresented: $addingGTG) {
                NavigationStack { GTGProgramEditorView(program: nil, defaultWindow: app.notificationPrefs.gtgDefaultWindow) }
                    .presentationBackground(.paper)
            }
            .alert(folderPrompt?.folder == nil ? "New folder" : "Rename folder",
                   isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })) {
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
                Button {
                    app.startEmptyWorkout()
                } label: {
                    Text("[+] Start empty workout").eddyText(.label).foregroundStyle(.ink)
                }
                .accessibilityLabel("Start empty workout")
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
        EddyListSection {
            ForEach(items) { r in
                NavigationLink(value: r.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.eddy(.headline))
                        Text(Self.summary(of: r, names: names)).font(.eddy(.caption)).foregroundStyle(.ink2).lineLimit(1)
                    }
                    .padding(.vertical, 4)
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
            Button { editingRoutine = EditTarget(folderId: folderId) } label: {
                Text("[+] New routine").eddyText(.label)
            }
            .foregroundStyle(.ink)
            .accessibilityLabel("New routine")
        } header: {
            EddyListHeader(title)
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
    @State private var editing = false
    @State private var guidedSession: GuidedSession?
    @State private var guidedError: String?

    var body: some View {
        let routine = try? Routine.find(id: routineId, in: context)
        let lookup = GuidedExerciseLookup(context: context)
        List {
            if let routine {
                EddyListSection {
                    // M7: a guided routine starts in the follow-along player; any routine with a timed item can be
                    // followed along (only its timed parts play).
                    VStack(alignment: .leading, spacing: 6) {
                        if GuidedEntryPolicy.startsGuided(routine.doc, lookup: lookup.info(for:)) {
                            EddyButton("Start guided") { startGuided(routine) }
                            EddyButton("Log manually", kind: .secondary) { app.startWorkout(routine: routine) }
                        } else {
                            EddyButton("Start routine") { app.startWorkout(routine: routine) }
                                .accessibilityIdentifier("startRoutine")
                            if GuidedEntryPolicy.showsFollowAlong(routine.doc, lookup: lookup.info(for:)) {
                                EddyButton("Follow along", kind: .secondary) { startGuided(routine) }
                            }
                        }
                        if let notes = routine.notes { Text(notes).eddyText(.body).foregroundStyle(.ink2) }
                    }
                    .padding(.vertical, 6)
                }
                let cards = Exercise.cards(for: routine.doc.allItems.map(\.exerciseId), in: context)   // one fetch
                ForEach(routine.doc.blocks, id: \.kind) { block in
                    EddyListSection(block.kind.title) {
                        ForEach(block.items) { item in
                            PlanExerciseRow(item: item, name: cards[item.exerciseId]?.name ?? item.exerciseId,
                                            formatter: app.formatter,
                                            lines: [Self.describe(item, showRIR: app.tracksRIR)] + (item.superset.map { ["Superset \($0)"] } ?? []),
                                            thumbnail: cards[item.exerciseId]?.thumbnail, showsChevron: false)
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationTitle(routine?.name ?? "Routine")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true }.eddyBarKey() }
                .eddyBarKeys()
        }
        .sheet(isPresented: $editing) { RoutineEditorView(routine: routine, initialFolderId: routine?.folderId) }
        .fullScreenCover(item: $guidedSession) { GuidedPlayerScreen(session: $0) }
        .guidedStartAlert($guidedError)
    }

    private func startGuided(_ routine: Routine) {
        let session = GuidedSession(name: routine.name, doc: routine.doc, routineId: routine.id, plannedWorkoutId: nil)
        do { guidedSession = try app.beginGuided(session) } catch { guidedError = error.localizedDescription }
    }

    /// "3 × 8–12 @2 · rest 2:00" ("@2" only when effort is logged)
    static func describe(_ item: TemplateItem, showRIR: Bool = true) -> String {
        let working = item.sets.filter { $0.type != .warmup }
        var parts: [String] = []
        if let first = working.first {
            var reps = ""
            if let lo = first.repsMin, let hi = first.repsMax { reps = lo == hi ? "\(lo)" : "\(lo)–\(hi)" }
            else if let r = first.repsMin ?? first.repsMax { reps = "\(r)" }
            else if let h = first.holdS { reps = UnitFormatter.duration(h) }
            parts.append("\(working.count) × \(reps)" + ((showRIR ? first.rirTarget : nil).map { " @\($0)" } ?? ""))
        }
        if let rest = item.restS { parts.append("rest \(UnitFormatter.duration(Double(rest)))") }
        return parts.joined(separator: " · ")
    }
}
