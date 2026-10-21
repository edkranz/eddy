import Foundation

/// A coach's change to a started plan, applied to the live workout (spec §13). Pure: it decides, the session acts.
///
/// - An exercise the athlete touched (a set ticked, values typed, a hold running, swapped) or added by hand is kept
///   as it is. A logged set is never lost and a touched exercise is never duplicated.
/// - Every other plan exercise is replaced by the new doc's: removed, and the new doc's items inserted. One whose item
///   the coach did not change stays.
/// - A new-doc item that matches a kept exercise (same `exercise_id`) is not inserted again.
enum PlanRevisionMerge {
    struct LiveItem: Equatable {
        let id: UUID
        let exerciseId: String
        /// Built from the plan's doc; false for an exercise the athlete added.
        let fromPlan: Bool
        let hasCompletedSet: Bool
        /// Not ticked yet, but being worked on: values typed in a set, a hold or a note on it.
        var inProgress = false
    }

    enum MergeStep: Equatable {
        case keep(UUID)
        case remove(UUID)
        /// `at` is the item's place in the workout after the merge (its index in the new doc).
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
        for item in live where isKept(item) {
            if let i = firstUnused(new, newUsed, item.exerciseId) { newUsed.insert(i) }
        }
        // Untouched plan exercises: unchanged ones stay, the rest go.
        var steps: [MergeStep] = []
        var removed: [MergeStep] = []
        for item in live {
            if isKept(item) {
                steps.append(.keep(item.id))
            } else if let s = source[item.id],
                      let i = firstUnused(new, newUsed, item.exerciseId, where: { $0 == old[s] }) {
                newUsed.insert(i)
                steps.append(.keep(item.id))
            } else {
                removed.append(.remove(item.id))
            }
        }
        // Old items nobody holds any more were removed by the athlete; an unchanged one is not brought back.
        for i in old.indices where !oldUsed.contains(i) {
            if let j = firstUnused(new, newUsed, old[i].exerciseId, where: { $0 == old[i] }) { newUsed.insert(j) }
        }
        let inserts: [MergeStep] = new.indices.filter { !newUsed.contains($0) }.map {
            .insert(new[$0], at: $0, coachChanged: true)
        }
        return steps + removed + inserts
    }

    /// Whether the steps change the workout.
    static func changes(_ steps: [MergeStep]) -> Bool {
        steps.contains { if case .keep = $0 { false } else { true } }
    }

    /// The merged order: the remaining `kept` exercises (in their order) fill the places the inserts leave.
    static func order(of steps: [MergeStep], kept: [UUID]) -> [Placed] {
        let inserts = steps.compactMap { step -> (TemplateItem, Int)? in
            if case .insert(let item, let at, _) = step { return (item, at) }
            return nil
        }
        let total = kept.count + inserts.count
        var slots = [Placed?](repeating: nil, count: total)
        for (item, at) in inserts.sorted(by: { $0.1 < $1.1 }) {
            var index = min(at, total - 1)
            while slots[index] != nil { index = (index + 1) % total }
            slots[index] = .new(item)
        }
        var remaining = kept.makeIterator()
        return slots.map { $0 ?? remaining.next().map { .live($0) } }.compactMap { $0 }
    }
}
