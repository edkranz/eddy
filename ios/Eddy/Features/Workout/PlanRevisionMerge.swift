import Foundation

/// A coach's change to a started plan, applied to the live workout (spec §13). Pure: it decides, the session acts.
///
/// - An exercise the athlete touched (a set ticked, values typed, a hold running, swapped, a set count, rest,
///   superset or RIR changed) or added by hand is kept as it is and keeps its place relative to the other kept ones. A
///   logged set is never lost and a touched exercise is never duplicated.
/// - Every other plan exercise follows the new doc: one the coach left as it was stays, the rest are removed and the
///   new doc's items inserted, and all of them take the new doc's order.
/// - A new-doc item that matches a kept exercise (same `exercise_id`) is not inserted again.
enum PlanRevisionMerge {
    struct LiveItem: Equatable {
        let id: UUID
        let exerciseId: String
        /// Built from the plan's doc; false for an exercise the athlete added.
        let fromPlan: Bool
        let hasCompletedSet: Bool
        /// Not ticked yet, but the athlete worked on it: values typed in a set, a hold, a note, a changed set count, rest,
        /// superset or RIR.
        var inProgress = false
        /// The exercise's superset label.
        var superset: String?
    }

    /// The steps come in the merged order: kept exercises and inserts as they will stand, then the removals.
    enum MergeStep: Equatable {
        case keep(UUID)
        case remove(UUID)
        /// `at` is the item's place in the workout after the merge.
        case insert(TemplateItem, at: Int, coachChanged: Bool)
    }

    /// A place in the merged workout.
    enum Placed: Equatable {
        case live(UUID)
        case new(TemplateItem)
    }

    /// `previousDoc` is the doc the live exercises were built from. With it, an untouched exercise the coach left as
    /// it was stays (no churn, no marker), and one the athlete removed by hand is not brought back.
    static func apply(live: [LiveItem], newDoc: TemplateDoc, previousDoc: TemplateDoc? = nil) -> [MergeStep] {
        let new = newDoc.allItems
        let old = previousDoc?.allItems ?? []
        var newUsed = Set<Int>()
        var oldUsed = Set<Int>()
        func firstUnused(_ items: [TemplateItem], _ used: Set<Int>, _ exerciseId: String,
                         where match: (TemplateItem) -> Bool = { _ in true }) -> Int? {
            items.indices.first { !used.contains($0) && items[$0].exerciseId == exerciseId && match(items[$0]) }
        }
        func isKept(_ item: LiveItem) -> Bool { item.hasCompletedSet || item.inProgress || !item.fromPlan }

        // Which old item each plan exercise came from.
        var source: [UUID: Int] = [:]
        for item in live where item.fromPlan {
            if let i = firstUnused(old, oldUsed, item.exerciseId) { oldUsed.insert(i); source[item.id] = i }
        }
        // Kept exercises take their match in the new doc.
        var keptMatch: [UUID: Int] = [:]
        for item in live where isKept(item) {
            if let i = firstUnused(new, newUsed, item.exerciseId) { newUsed.insert(i); keptMatch[item.id] = i }
        }
        // Untouched plan exercises: unchanged ones stay (at the new doc's place for them), the rest go.
        var fixed: [UUID] = []                         // kept in the live order
        var flexible: [(newIndex: Int, step: MergeStep)] = []
        var removed: [MergeStep] = []
        for item in live {
            if isKept(item) {
                fixed.append(item.id)
            } else if let s = source[item.id],
                      let i = firstUnused(new, newUsed, item.exerciseId, where: { $0 == old[s] }) {
                newUsed.insert(i)
                flexible.append((i, .keep(item.id)))
            } else {
                removed.append(.remove(item.id))
            }
        }
        // Old items nobody holds any more were removed by the athlete; an unchanged one is not brought back.
        for i in old.indices where !oldUsed.contains(i) {
            if let j = firstUnused(new, newUsed, old[i].exerciseId, where: { $0 == old[i] }) {
                newUsed.insert(j)
            }
        }
        // Superset labels the new doc's items share with exercises already in the workout are remapped.
        let remap = supersetRemap(live: live, new: new, keptMatch: keptMatch, inserted: new.indices.filter { !newUsed.contains($0) },
                                  taken: Set(live.compactMap(\.superset)))
        for i in new.indices where !newUsed.contains(i) {
            var item = new[i]
            if let label = item.superset, let mapped = remap[label] { item.superset = mapped }
            flexible.append((i, .insert(item, at: 0, coachChanged: true)))
        }

        // The flexible exercises (unchanged ones and inserts) follow the new doc's order. A kept exercise stays right
        // after the exercise it followed in the live list (the nearest one still in the workout; first stays first), so
        // a swapped, manual or touched exercise never moves because the others did.
        let removedIds = Set(removed.compactMap { step -> UUID? in if case .remove(let id) = step { id } else { nil } })
        let fixedIds = Set(fixed)
        var anchored: [UUID?: [UUID]] = [:]
        var previous: UUID?
        for item in live where !removedIds.contains(item.id) {
            if fixedIds.contains(item.id) { anchored[previous, default: []].append(item.id) }
            previous = item.id
        }
        var merged: [MergeStep] = []
        func emitKept(after anchor: UUID?) {
            for id in anchored[anchor] ?? [] {
                merged.append(.keep(id))
                emitKept(after: id)
            }
        }
        emitKept(after: nil)
        for entry in flexible.sorted(by: { $0.newIndex < $1.newIndex }) {
            switch entry.step {
            case .insert(let item, _, let changed):
                merged.append(.insert(item, at: merged.count, coachChanged: changed))
            case .keep(let id):
                merged.append(.keep(id))
                emitKept(after: id)
            case .remove: break
            }
        }
        return merged + removed
    }

    /// New letters for the superset labels of inserted items that the workout's kept exercises already use. A label a
    /// kept plan exercise holds for the same group in the new doc is not a collision: the insert joins its partner.
    private static func supersetRemap(live: [LiveItem], new: [TemplateItem], keptMatch: [UUID: Int], inserted: [Int],
                                      taken: Set<String>) -> [String: String] {
        var collides = Set<String>()
        for item in live where item.hasCompletedSet || item.inProgress || !item.fromPlan {
            guard let label = item.superset else { continue }
            if item.fromPlan, let i = keptMatch[item.id], new[i].superset == label { continue }
            collides.insert(label)
        }
        var used = taken.union(new.compactMap(\.superset))
        var map: [String: String] = [:]
        for i in inserted {
            guard let label = new[i].superset, collides.contains(label), map[label] == nil else { continue }
            let free = SupersetGrouping.nextLabel(used: used)
            used.insert(free)
            map[label] = free
        }
        return map
    }

    /// Whether the steps change the workout: something removed or inserted, or the kept exercises in another order.
    static func changes(_ steps: [MergeStep], live: [LiveItem]) -> Bool {
        var keptOrder: [UUID] = []
        for step in steps {
            switch step {
            case .remove, .insert: return true
            case .keep(let id): keptOrder.append(id)
            }
        }
        return keptOrder != live.map(\.id)
    }

    /// The merged order.
    static func order(of steps: [MergeStep]) -> [Placed] {
        steps.compactMap { step -> Placed? in
            switch step {
            case .keep(let id): .live(id)
            case .insert(let item, _, _): .new(item)
            case .remove: nil
            }
        }
    }
}
