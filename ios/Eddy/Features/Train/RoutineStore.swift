import Foundation
import SwiftData

/// Routine and folder CRUD. Every write touches the row (marks it for sync) and saves.
@MainActor
struct RoutineStore {
    let context: ModelContext
    var clock: () -> Date = { .now }

    // MARK: Reads

    func folders() throws -> [RoutineFolder] {
        try context.fetch(FetchDescriptor<RoutineFolder>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
    }

    /// Routines in a folder (`nil` = not in any folder), in display order.
    func routines(in folderId: UUID?) throws -> [Routine] {
        let all = try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
        return all.filter { $0.folderId == folderId }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(name: String) throws -> RoutineFolder {
        let sort = (try folders().map(\.sort).max() ?? -1) + 1
        let f = RoutineFolder(name: name.trimmingCharacters(in: .whitespaces), sort: sort,
                              createdAt: clock(), updatedAt: clock())
        context.insert(f)
        try context.save()
        return f
    }

    func renameFolder(_ folder: RoutineFolder, to name: String) throws {
        folder.name = name.trimmingCharacters(in: .whitespaces)
        folder.touch(at: clock())
        try context.save()
    }

    /// Tombstones the folder; its routines move to "no folder".
    func deleteFolder(_ folder: RoutineFolder) throws {
        for r in try routines(in: folder.id) {
            r.folderId = nil
            r.touch(at: clock())
        }
        folder.markDeleted(at: clock())
        try context.save()
    }

    func moveFolders(from source: IndexSet, to destination: Int) throws {
        var list = try folders()
        list.move(fromOffsets: source, toOffset: destination)
        for (i, f) in list.enumerated() where f.sort != i {
            f.sort = i
            f.touch(at: clock())
        }
        try context.save()
    }

    // MARK: Routines

    @discardableResult
    func createRoutine(name: String, folderId: UUID?, notes: String? = nil, doc: TemplateDoc = .empty) throws -> Routine {
        try doc.validate()
        let sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        let r = Routine(folderId: folderId, name: name.trimmingCharacters(in: .whitespaces), notes: notes,
                        doc: doc, sort: sort, createdAt: clock(), updatedAt: clock())
        context.insert(r)
        try context.save()
        return r
    }

    /// Writes a draft to an existing routine or creates a new one.
    @discardableResult
    func save(_ draft: RoutineDraft, into routine: Routine?) throws -> Routine {
        let doc = try draft.buildDoc()
        guard let routine else {
            return try createRoutine(name: draft.name, folderId: draft.folderId,
                                     notes: draft.notes.isEmpty ? nil : draft.notes, doc: doc)
        }
        if routine.folderId != draft.folderId {
            routine.sort = (try routines(in: draft.folderId).map(\.sort).max() ?? -1) + 1
        }
        routine.name = draft.name.trimmingCharacters(in: .whitespaces)
        routine.notes = draft.notes.isEmpty ? nil : draft.notes
        routine.folderId = draft.folderId
        routine.doc = doc
        routine.touch(at: clock())
        try context.save()
        return routine
    }

    func deleteRoutine(_ routine: Routine) throws {
        routine.markDeleted(at: clock())
        try context.save()
    }

    @discardableResult
    func duplicate(_ routine: Routine) throws -> Routine {
        try createRoutine(name: "\(routine.name) copy", folderId: routine.folderId, notes: routine.notes, doc: routine.doc)
    }

    func move(_ routine: Routine, toFolder folderId: UUID?) throws {
        routine.folderId = folderId
        routine.sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        routine.touch(at: clock())
        try context.save()
    }

    /// Reorders routines within one folder like `List.onMove`.
    func moveRoutines(in folderId: UUID?, from source: IndexSet, to destination: Int) throws {
        var list = try routines(in: folderId)
        list.move(fromOffsets: source, toOffset: destination)
        for (i, r) in list.enumerated() where r.sort != i {
            r.sort = i
            r.touch(at: clock())
        }
        try context.save()
    }
}
