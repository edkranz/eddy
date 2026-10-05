import Foundation

/// One exercise in an ordered list (a live workout or a routine) and its superset label.
struct SupersetMember<ID: Hashable>: Equatable {
    var id: ID
    var label: String?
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
