import Foundation

/// Editable copy of a routine. Builds a TemplateDoc that passes the server's zod schema.
struct RoutineDraft: Equatable {
    struct Entry: Equatable, Identifiable {
        var id = UUID()
        var block: TemplateBlock.Kind
        var item: TemplateItem
    }

    enum DraftError: Error, Equatable {
        case emptyName
    }

    var name = ""
    var notes = ""
    var folderId: UUID?
    var guided: Bool?
    var entries: [Entry] = []

    init() {}

    init(routine: Routine) {
        name = routine.name
        notes = routine.notes ?? ""
        folderId = routine.folderId
        let doc = routine.doc
        guided = doc.guided
        entries = doc.blocks.flatMap { b in b.items.map { Entry(block: b.kind, item: $0) } }
    }

    /// Default sets by tracking type: 3 × 8–12 @ RIR 2 for reps, 3 × 30 s holds, 1 × 10 min duration.
    mutating func addExercise(_ exerciseId: String, tracking: TrackingType, restS: Int?, block: TemplateBlock.Kind = .main) {
        let set: TemplateSet
        let count: Int
        switch tracking {
        case .weightReps, .bodyweightReps, .repsPerSide:
            set = TemplateSet(type: .normal, repsMin: 8, repsMax: 12, rirTarget: 2); count = 3
        case .hold, .holdPerSide:
            set = TemplateSet(type: .normal, holdS: 30); count = 3
        case .duration:
            set = TemplateSet(type: .normal, durationS: 600); count = 1
        case .distanceDuration:
            set = TemplateSet(type: .normal, durationS: 1200); count = 1
        }
        let item = TemplateItem(exerciseId: exerciseId, restS: restS, sets: Array(repeating: set, count: count))
        let insertAt = entries.lastIndex(where: { $0.block.order <= block.order }).map { $0 + 1 } ?? 0
        entries.insert(Entry(block: block, item: item), at: insertAt)
    }

    /// Adds a set copying the last one.
    mutating func addSet(to entryIndex: Int) {
        let last = entries[entryIndex].item.sets.last ?? TemplateSet()
        entries[entryIndex].item.sets.append(last)
    }

    /// Removes a set; an item always keeps at least one set (schema: sets.min(1)).
    mutating func removeSet(_ setIndex: Int, from entryIndex: Int) {
        guard entries[entryIndex].item.sets.count > 1 else { return }
        entries[entryIndex].item.sets.remove(at: setIndex)
    }

    mutating func removeEntry(at index: Int) {
        let removed = entries.remove(at: index)
        if let label = removed.item.superset { dissolveIfAlone(label) }
    }

    mutating func moveEntries(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
    }

    /// Toggles a superset between this entry and the next one.
    mutating func toggleSupersetWithNext(_ index: Int) {
        guard index + 1 < entries.count else { return }
        if let label = entries[index].item.superset, entries[index + 1].item.superset == label {
            entries[index + 1].item.superset = nil
            dissolveIfAlone(label)
            return
        }
        let label = entries[index].item.superset ?? entries[index + 1].item.superset ?? nextLabel()
        entries[index].item.superset = label
        entries[index + 1].item.superset = label
    }

    func buildDoc() throws -> TemplateDoc {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw DraftError.emptyName }
        var blocks: [TemplateBlock] = []
        for kind in TemplateBlock.Kind.allCases {
            let items = entries.filter { $0.block == kind }.map(\.item)
            if !items.isEmpty { blocks.append(TemplateBlock(kind: kind, items: items)) }
        }
        if blocks.isEmpty { blocks = [TemplateBlock(kind: .main, items: [])] }
        let doc = TemplateDoc(guided: guided, blocks: blocks)
        try doc.validate()
        return doc
    }

    private mutating func dissolveIfAlone(_ label: String) {
        let members = entries.indices.filter { entries[$0].item.superset == label }
        if members.count == 1 { entries[members[0]].item.superset = nil }
    }

    private func nextLabel() -> String {
        let used = Set(entries.compactMap(\.item.superset))
        return "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init).first { !used.contains($0) } ?? UUIDv7.string()
    }
}

extension TemplateBlock.Kind {
    var order: Int {
        switch self {
        case .warmup: 0
        case .main: 1
        case .cooldown: 2
        }
    }
    var title: String { self == .warmup ? "Warm-up" : rawValue.capitalized }
}
