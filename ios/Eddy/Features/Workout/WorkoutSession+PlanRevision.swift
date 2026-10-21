import Foundation
import SwiftData

/// A coach's change to the plan the workout came from, merged into the live workout (`PlanRevisionMerge`).
extension WorkoutSession {
    struct CoachChangeNotice: Equatable {
        var added: Int
        var removed: Int
    }

    enum PlanRefresh: Equatable {
        case unchanged
        /// Exercises came in or went; the untouched ones follow the new doc's order.
        case applied(added: Int, removed: Int)
        /// Only the order of the untouched exercises changed.
        case reordered
    }

    func dismissCoachChangeNotice() {
        guard coachChangeNotice != nil else { return }
        coachChangeNotice = nil
        revision += 1
    }

    func rememberPlan(rev: Int, doc: TemplateDoc) {
        defaults.set(rev, forKey: Self.planRevKey(workout.id))
        if let data = try? JSONEncoder().encode(doc) { defaults.set(data, forKey: Self.planDocKey(workout.id)) }
    }

    /// Looks at the linked plan (after a sync, or a local edit): when its rev or doc differs from what the workout was
    /// built from or last merged with, applies `PlanRevisionMerge`. Exercises with a ticked set, typed values, a note, a
    /// changed set count, set type, side, max-test mark, rest, superset, RIR or trend flag, or a running hold
    /// (`protecting` holds the hold timer's set ids), and the athlete's own, are kept; the other plan exercises follow
    /// the new doc and the new ones are marked "Coach changed". The baseline is remembered once the merge is saved, so a failed save is tried again.
    @discardableResult
    func refreshFromPlan(protecting protectedSetIds: Set<UUID> = []) throws -> PlanRefresh {
        guard workout.endedAt == nil, let planId = workout.plannedWorkoutId,
              let plan = try PlannedWorkout.find(id: planId, in: context), plan.deletedAt == nil,
              let newDoc = plan.templateDoc else { return .unchanged }
        // A workout from before this was tracked takes the plan as it is now.
        guard let appliedRev = defaults.object(forKey: Self.planRevKey(workout.id)) as? Int else {
            rememberPlan(rev: plan.docRev, doc: newDoc)
            return .unchanged
        }
        let previous = defaults.data(forKey: Self.planDocKey(workout.id))
            .flatMap { try? JSONDecoder().decode(TemplateDoc.self, from: $0) }
        guard plan.docRev != appliedRev || previous != newDoc else { return .unchanged }

        let current = exercises
        let live = liveItems(current, previous: previous, protecting: protectedSetIds)
        let steps = PlanRevisionMerge.apply(live: live, newDoc: newDoc, previousDoc: previous)
        guard PlanRevisionMerge.changes(steps, live: live) else {
            rememberPlan(rev: plan.docRev, doc: newDoc)
            return .unchanged
        }
        Breadcrumbs.add(.workout, "Coach changed the plan")

        let byId = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var removedSetIds = Set<UUID>()
        var removed = 0
        for case .remove(let id) in steps {
            guard let wex = byId[id] else { continue }
            for s in sets(for: wex) { removedSetIds.insert(s.id); context.delete(s) }
            context.delete(wex)
            removed += 1
        }
        try context.save()
        invalidate()
        var inserted: [UUID: WorkoutExercise] = [:]   // by the template item's local id
        for case .insert(let item, _, _) in steps {
            inserted[item.id] = try materialise(item, fromPlan: true)
        }
        for (i, place) in PlanRevisionMerge.order(of: steps).enumerated() {
            let wex: WorkoutExercise?
            switch place {
            case .live(let id): wex = byId[id]
            case .new(let item): wex = inserted[item.id]
            }
            if let wex, wex.sort != i {
                wex.sort = i
                wex.touch(at: clock())
            }
        }
        let notice = CoachChangeNotice(added: (coachChangeNotice?.added ?? 0) + inserted.count,
                                       removed: (coachChangeNotice?.removed ?? 0) + removed)
        try commit()
        // Saved: the new exercises are marked, the banner shows and the baseline moves on.
        coachChangedIds.formUnion(inserted.values.map(\.id))
        coachChangeNotice = notice
        invalidate()
        revision += 1
        rememberPlan(rev: plan.docRev, doc: newDoc)
        if !removedSetIds.isEmpty { onSetsRemoved?(removedSetIds) }
        return inserted.isEmpty && removed == 0 ? .reordered : .applied(added: inserted.count, removed: removed)
    }

    /// The live exercises as the merge reads them. An exercise is in progress when the athlete worked on it beyond the
    /// plan: values typed, a note, a running hold, RIR, the trend flag, or its set count, rest, superset or a set's
    /// type, side or max-test mark differing from the plan item it was built from.
    private func liveItems(_ current: [WorkoutExercise], previous: TemplateDoc?,
                           protecting protectedSetIds: Set<UUID>) -> [PlanRevisionMerge.LiveItem] {
        let old = previous?.allItems ?? []
        var oldUsed = Set<Int>()
        return current.map { wex in
            let sets = self.sets(for: wex)
            var source: TemplateItem?
            if wex.fromPlan, let i = old.indices.first(where: { !oldUsed.contains($0) && old[$0].exerciseId == wex.exerciseId }) {
                oldUsed.insert(i)
                source = old[i]
            }
            var inProgress = sets.contains { Self.hasInput($0) || protectedSetIds.contains($0.id) }
                || !(wex.notes ?? "").isEmpty || wex.excludeFromTrends
            if let source {
                let sides = Self.sides(for: exercise(for: wex)?.tracking ?? .weightReps)
                inProgress = inProgress || sets.count != source.sets.count * sides.count
                    || wex.restS != source.restS || wex.superset != source.superset
                    || Self.setsDiffer(sets, from: source, sides: sides)
            }
            return .init(id: wex.id, exerciseId: wex.exerciseId, fromPlan: wex.fromPlan,
                         hasCompletedSet: sets.contains(where: \.isCompleted), inProgress: inProgress,
                         superset: wex.superset)
        }
    }

    /// Whether the athlete changed a set's type, side or max-test mark from the plan item it was built from (`sets`
    /// in order, `sides` per template set as `materialise` lays them out).
    private static func setsDiffer(_ sets: [WorkoutSet], from source: TemplateItem, sides: [SetSide?]) -> Bool {
        guard !sides.isEmpty, sets.count == source.sets.count * sides.count else { return false }
        return sets.enumerated().contains { i, s in
            let t = source.sets[i / sides.count]
            return s.setType != t.type || s.setSide != sides[i % sides.count] || s.isMaxTest != (t.maxTest ?? false)
        }
    }

    /// A set the athlete has put values in, though not ticked yet.
    private static func hasInput(_ s: WorkoutSet) -> Bool {
        s.weightKg != nil || s.addedKg != nil || s.assistKg != nil || s.reps != nil || s.holdS != nil
            || s.durationS != nil || s.distanceM != nil || s.rir != nil
    }
}
