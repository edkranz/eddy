import Foundation

/// One exercise in an ordered list (a live workout or a routine) and its superset label.
struct SupersetMember<ID: Hashable>: Equatable {
    var id: ID
    var label: String?
}

/// An exercise's place in a run of neighbours sharing a superset label (`SupersetGrouping.runs`).
struct SupersetRun: Equatable {
    var label: String
    /// Exercises in the run.
    var count: Int
    var isFirst: Bool
    var isLast: Bool
}

/// "Add to superset…": the user picks which exercises share a superset with one exercise. Members are kept next to
/// each other (the rest timer runs after the group's last exercise), and a superset never has a single member.
enum SupersetGrouping {
    /// Makes `anchor` plus `members` exactly one superset. Members move to sit together at the position of the
    /// group's first exercise; exercises no longer picked leave the group. An empty pick removes the anchor.
    static func setGroup<ID: Hashable>(_ list: [SupersetMember<ID>], anchor: ID, members: Set<ID>) -> [SupersetMember<ID>] {
        let picked = members.subtracting([anchor])
        guard !picked.isEmpty, let anchorItem = list.first(where: { $0.id == anchor }) else { return remove(list, id: anchor) }
        let selected = picked.union([anchor])
        let label = anchorItem.label ?? nextLabel(used: Set(list.compactMap(\.label)))
        var out = list.map { item -> SupersetMember<ID> in
            var item = item
            if selected.contains(item.id) { item.label = label } else if item.label == label { item.label = nil }
            return item
        }
        let group = out.filter { selected.contains($0.id) }
        let firstIndex = out.firstIndex { selected.contains($0.id) } ?? 0
        out.removeAll { selected.contains($0.id) }
        out.insert(contentsOf: group, at: min(firstIndex, out.count))
        return dissolveSingles(out)
    }

    static func remove<ID: Hashable>(_ list: [SupersetMember<ID>], id: ID) -> [SupersetMember<ID>] {
        dissolveSingles(list.map { $0.id == id ? SupersetMember(id: $0.id, label: nil) : $0 })
    }

    /// The other exercises in `id`'s superset.
    static func members<ID: Hashable>(of id: ID, in list: [SupersetMember<ID>]) -> Set<ID> {
        guard let label = list.first(where: { $0.id == id })?.label else { return [] }
        return Set(list.filter { $0.label == label && $0.id != id }.map(\.id))
    }

    /// What a drag in a reorder list really moves: dragging one member of a superset takes its whole run of neighbours
    /// along, and a drop inside another superset's run lands at that run's edge, so supersets stay paired.
    /// `destination` is `List.onMove`'s offset into the original list.
    static func moveTarget(_ labels: [String?], from source: IndexSet, to destination: Int) -> (source: IndexSet, destination: Int) {
        let runs = segments(labels)
        var moving = IndexSet()
        for i in source where labels.indices.contains(i) {
            if let range = runs.first(where: { $0.contains(i) }) { moving.formUnion(IndexSet(integersIn: range)) }
        }
        var dest = min(max(destination, 0), labels.count)
        if dest > 0, dest < labels.count, let label = labels[dest], labels[dest - 1] == label, !moving.contains(dest),
           let range = runs.first(where: { $0.contains(dest) }) {
            dest = dest > (moving.first ?? 0) ? range.upperBound : range.lowerBound
        }
        return (moving, dest)
    }

    /// A drag in a list that shows one row per `segments` piece, as the exercise indices it means: the pieces dragged
    /// and the exercise offset of the piece they are dropped before (`List.onMove` numbers pieces, not exercises).
    static func expandMove(_ labels: [String?], fromPieces pieces: IndexSet, toPiece destination: Int) -> (source: IndexSet, destination: Int) {
        let runs = segments(labels)
        var source = IndexSet()
        for i in pieces where runs.indices.contains(i) { source.formUnion(IndexSet(integersIn: runs[i])) }
        return (source, runs.indices.contains(destination) ? runs[destination].lowerBound : labels.count)
    }

    /// The list cut into what is drawn as one piece: each run of neighbours sharing a superset label, and every other
    /// exercise on its own, as index ranges in order. A superset whose members were moved apart (Reorder) is two runs.
    static func segments(_ labels: [String?]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start = 0
        while start < labels.count {
            var end = start + 1
            if let label = labels[start] {
                while end < labels.count, labels[end] == label { end += 1 }
            }
            out.append(start..<end)
            start = end
        }
        return out
    }

    /// Each exercise's place in its superset's run (`segments`), or nil outside a superset: what a screen needs to
    /// draw the run as one tray holding its exercises.
    static func runs(_ labels: [String?]) -> [SupersetRun?] {
        var out = [SupersetRun?](repeating: nil, count: labels.count)
        for range in segments(labels) {
            guard let label = labels[range.lowerBound] else { continue }
            for i in range {
                out[i] = SupersetRun(label: label, count: range.count, isFirst: i == range.lowerBound,
                                     isLast: i == range.upperBound - 1)
            }
        }
        return out
    }

    static func nextLabel(used: Set<String>) -> String {
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init).first { !used.contains($0) } ?? UUIDv7.string()
    }

    private static func dissolveSingles<ID: Hashable>(_ list: [SupersetMember<ID>]) -> [SupersetMember<ID>] {
        var counts: [String: Int] = [:]
        for item in list { if let l = item.label { counts[l, default: 0] += 1 } }
        return list.map { item in
            guard let l = item.label, counts[l] == 1 else { return item }
            return SupersetMember(id: item.id, label: nil)
        }
    }
}
