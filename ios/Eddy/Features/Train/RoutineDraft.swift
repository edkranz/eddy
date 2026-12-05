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
    /// Deprecated and ignored (the follow-along player is gone); kept so a routine's doc round-trips unchanged.
    var guided: Bool?
    /// "Default rest": the routine's own default for items without a rest of their own; nil uses Settings'.
    var restS: Int?
    var entries: [Entry] = []

    init() {}

    init(routine: Routine) {
        name = routine.name
        notes = routine.notes ?? ""
        folderId = routine.folderId
        let doc = routine.doc
        guided = doc.guided
        restS = doc.restS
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
        var next = entries[entryIndex].item.sets.last ?? TemplateSet()
        next.maxTest = nil   // a copy is a working set, not another test
        entries[entryIndex].item.sets.append(next)
    }

    /// Removes a set; an item always keeps at least one set (schema: sets.min(1)).
    mutating func removeSet(_ setIndex: Int, from entryIndex: Int) {
        guard entries[entryIndex].item.sets.count > 1 else { return }
        entries[entryIndex].item.sets.remove(at: setIndex)
    }

    mutating func removeEntry(at index: Int) {
        removeFromSuperset(index)
        entries.remove(at: index)
    }

    mutating func moveEntries(from source: IndexSet, to destination: Int) {
        let target = SupersetGrouping.moveTarget(entries.map(\.item.superset), from: source, to: destination)
        entries.move(fromOffsets: target.source, toOffset: target.destination)
    }

    /// "Add to superset…": the entry at `index` and the entries with `members` ids become one superset,
    /// moved next to each other. An empty pick takes the entry out of its superset.
    mutating func setSuperset(_ index: Int, members: Set<UUID>) {
        reorder(SupersetGrouping.setGroup(supersetList, anchor: entries[index].id, members: members))
    }

    mutating func removeFromSuperset(_ index: Int) {
        reorder(SupersetGrouping.remove(supersetList, id: entries[index].id))
    }

    /// Ids of the other entries in this entry's superset.
    func supersetMembers(of index: Int) -> Set<UUID> {
        SupersetGrouping.members(of: entries[index].id, in: supersetList)
    }

    private var supersetList: [SupersetMember<UUID>] {
        entries.map { SupersetMember(id: $0.id, label: $0.item.superset) }
    }

    private mutating func reorder(_ list: [SupersetMember<UUID>]) {
        let byId = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        entries = list.compactMap { member in
            guard var e = byId[member.id] else { return nil }
            e.item.superset = member.label
            return e
        }
    }

    func buildDoc() throws -> TemplateDoc {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw DraftError.emptyName }
        var blocks: [TemplateBlock] = []
        for kind in TemplateBlock.Kind.allCases {
            let items = entries.filter { $0.block == kind }.map(\.item)
            if !items.isEmpty { blocks.append(TemplateBlock(kind: kind, items: items)) }
        }
        if blocks.isEmpty { blocks = [TemplateBlock(kind: .main, items: [])] }
        let doc = TemplateDoc(guided: guided, restS: restS, blocks: blocks)
        try doc.validate()
        return doc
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
