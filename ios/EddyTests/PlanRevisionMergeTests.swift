import Foundation
import SwiftData
import Testing
@testable import Eddy

/// A coach's change to a started plan reaches the live workout (spec §13): the merge keeps every exercise the athlete
/// touched or added by hand, replaces the untouched plan exercises with the new doc's, and never duplicates one.
@MainActor
struct PlanRevisionMergeTests {
    private func item(_ id: String, sets: Int = 3, reps: Int = 8, notes: String? = nil) -> TemplateItem {
        TemplateItem(exerciseId: id, notes: notes,
                     sets: (0..<sets).map { _ in TemplateSet(type: .normal, repsMin: reps, repsMax: reps, weightKg: 50) })
    }

    private func doc(_ items: TemplateItem...) -> TemplateDoc {
        TemplateDoc(blocks: [TemplateBlock(kind: .main, items: items)])
    }

    private func live(_ id: UUID = UUID(), _ exerciseId: String, fromPlan: Bool = true, done: Bool = false,
                      inProgress: Bool = false) -> PlanRevisionMerge.LiveItem {
        .init(id: id, exerciseId: exerciseId, fromPlan: fromPlan, hasCompletedSet: done, inProgress: inProgress)
    }

    // MARK: - The pure merge

    @Test func keepsTouchedAndManualExercisesAndReplacesUntouchedOnes() {
        let squat = UUID(), curl = UUID(), press = UUID(), row = UUID()
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat", done: true),          // the athlete logged a set: stays
                   live(curl, "curl", fromPlan: false),       // added by hand: stays
                   live(press, "press"),                      // untouched plan exercise: replaced
                   live(row, "row")],                         // untouched and gone from the new doc: removed
            newDoc: doc(item("squat", sets: 5), item("lunge"), item("press", sets: 4)))
        #expect(Set(steps.keptIds) == [squat, curl])
        #expect(Set(steps.removedIds) == [press, row])
        // The new doc's squat matches the kept squat, so it is not inserted again; lunge and the changed press are.
        #expect(steps.inserts.map(\.item.exerciseId) == ["lunge", "press"])
        #expect(steps.inserts.allSatisfy { $0.coachChanged })
        #expect(steps.inserts.map(\.index) == [1, 2])      // their place in the new doc
    }

    @Test func noChangeWhenTheDocIsTheSame() {
        let a = UUID(), b = UUID()
        let same = doc(item("squat"), item("press"))
        let steps = PlanRevisionMerge.apply(live: [live(a, "squat"), live(b, "press")], newDoc: same, previousDoc: same)
        #expect(steps == [.keep(a), .keep(b)])
        #expect(!PlanRevisionMerge.changes(steps))
    }

    @Test func aRemovedUntouchedExerciseGoes() {
        let a = UUID(), b = UUID()
        let old = doc(item("squat"), item("press"))
        let steps = PlanRevisionMerge.apply(live: [live(a, "squat"), live(b, "press")],
                                            newDoc: doc(item("squat")), previousDoc: old)
        #expect(steps.keptIds == [a])
        #expect(steps.removedIds == [b])
        #expect(steps.inserts.isEmpty)
    }

    @Test func aTouchedExerciseIsNeverDuplicated() {
        let a = UUID()
        // The coach changed the squat's sets, but the athlete has logged one: the live squat stays as it is.
        let steps = PlanRevisionMerge.apply(live: [live(a, "squat", done: true)], newDoc: doc(item("squat", sets: 5)),
                                            previousDoc: doc(item("squat")))
        #expect(steps == [.keep(a)])
        // An exercise in progress (typed values, a running hold) counts as touched too.
        let typing = PlanRevisionMerge.apply(live: [live(a, "squat", inProgress: true)], newDoc: doc(item("squat", sets: 5)),
                                             previousDoc: doc(item("squat")))
        #expect(typing == [.keep(a)])
        // The same lift twice in the new doc: one matches the kept one, the other is inserted.
        let twice = PlanRevisionMerge.apply(live: [live(a, "squat", done: true)],
                                            newDoc: doc(item("squat"), item("squat", sets: 2)))
        #expect(twice.inserts.count == 1)
    }

    @Test func aManualExerciseTheCoachAlsoAddedIsNotDuplicated() {
        let m = UUID()
        let steps = PlanRevisionMerge.apply(live: [live(m, "curl", fromPlan: false)], newDoc: doc(item("curl"), item("press")))
        #expect(steps.keptIds == [m])
        #expect(steps.inserts.map(\.item.exerciseId) == ["press"])
    }

    @Test func anExerciseTheAthleteRemovedStaysRemovedWhenTheCoachDidNotChangeIt() {
        let a = UUID()
        let old = doc(item("squat"), item("press"))
        // The athlete deleted the untouched press. The coach changed only the squat.
        let steps = PlanRevisionMerge.apply(live: [live(a, "squat")], newDoc: doc(item("squat", sets: 4), item("press")),
                                            previousDoc: old)
        #expect(steps.removedIds == [a])
        #expect(steps.inserts.map(\.item.exerciseId) == ["squat"])
    }

    @Test func insertsLandAtTheirNewDocPlaceAmongTheKeptOnes() {
        let squat = UUID(), curl = UUID(), press = UUID()
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat", done: true), live(curl, "curl", fromPlan: false), live(press, "press")],
            newDoc: doc(item("lunge"), item("squat"), item("dip")))
        #expect(steps.inserts.map(\.item.exerciseId) == ["lunge", "dip"])
        #expect(steps.inserts.map(\.index) == [0, 2])
        #expect(PlanRevisionMerge.order(of: steps, kept: [squat, curl]).count == 4)
    }

    // MARK: - On the live workout

    private func seeded() throws -> ModelContext {
        let context = try makeContext()
        for (id, name) in [("squat", "Squat"), ("press", "Press"), ("row", "Row"), ("lunge", "Lunge"), ("curl", "Curl")] {
            context.insert(Exercise(id: id, name: name, equipment: ["barbell"], trackingType: .weightReps,
                                    muscles: [.init(muscleId: "quads", role: .primary)]))
        }
        try context.save()
        return context
    }

    private func startPlan(_ context: ModelContext, _ d: TemplateDoc) throws -> (WorkoutSession, PlannedWorkout) {
        let plan = PlannedWorkout(date: "2026-10-21", name: "Legs", createdBy: "claude",
                                  docData: try JSONEncoder().encode(d))
        plan.docRev = 1
        context.insert(plan)
        try context.save()
        let session = try WorkoutSession.start(template: d, name: plan.name, plannedWorkoutId: plan.id, defaultRestS: 120,
                                               in: context, clock: { t0 })
        return (session, plan)
    }

    @Test func aCoachChangeReplacesUntouchedExercisesAndKeepsLoggedSets() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press"), item("row")))
        let squat = session.exercises[0]
        let set = session.sets(for: squat)[0]
        try session.update(set) { $0.weightKg = 100; $0.reps = 5 }
        try session.complete(set)
        let manual = try session.addExercise("curl")

        plan.editDoc(doc(item("squat", sets: 5), item("lunge", notes: "slow"), item("press", sets: 4)))
        #expect(try session.refreshFromPlan() == .applied(added: 2, removed: 2))

        #expect(session.exercises.map(\.exerciseId) == ["squat", "lunge", "press", "curl"])
        // The squat keeps its three sets and the logged one.
        #expect(session.exercises[0].id == squat.id)
        #expect(session.sets(for: squat).count == 3)
        #expect(session.sets(for: squat)[0].isCompleted && session.sets(for: squat)[0].weightKg == 100)
        #expect(session.exercises.last?.id == manual.id)
        // The inserted exercises carry the new doc's sets and cue, are marked, and are plan exercises.
        let lunge = session.exercises[1]
        #expect(lunge.planNotes == "slow" && lunge.fromPlan && lunge.coachChanged)
        #expect(session.sets(for: lunge).count == 3)
        #expect(session.exercises[2].coachChanged && session.sets(for: session.exercises[2]).count == 4)
        #expect(!squat.coachChanged && !manual.coachChanged)
        #expect(session.exercises.map(\.sort) == [0, 1, 2, 3])
        #expect(session.coachChangeNotice == .init(added: 2, removed: 2))
        // The row exercise had no sets logged and went; nothing is left of it.
        #expect(try WorkoutExercise.forWorkout(session.workout.id, in: context).map(\.exerciseId) == ["squat", "lunge", "press", "curl"])
    }

    @Test func theSameRevisionIsNotAppliedTwice() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press")))
        #expect(try session.refreshFromPlan() == .unchanged)
        plan.editDoc(doc(item("squat"), item("press", sets: 4)))
        #expect(try session.refreshFromPlan() == .applied(added: 1, removed: 1))
        let ids = session.exercises.map(\.id)
        #expect(try session.refreshFromPlan() == .unchanged)
        #expect(session.exercises.map(\.id) == ids)
    }

    @Test func aBumpWithTheSameExercisesChangesNothing() throws {
        let context = try seeded()
        let d = doc(item("squat"), item("press"))
        let (session, plan) = try startPlan(context, d)
        let ids = session.exercises.map(\.id)
        plan.editDoc(d)   // only the name or rationale moved on the server
        #expect(try session.refreshFromPlan() == .unchanged)
        #expect(session.exercises.map(\.id) == ids)
        #expect(session.coachChangeNotice == nil)
        #expect(session.exercises.allSatisfy { !$0.coachChanged })
    }

    @Test func anExerciseWithTypedValuesOrARunningHoldIsLeftAlone() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press"), item("row")))
        let typed = session.sets(for: session.exercises[0])[0]
        session.stage(typed) { $0.weightKg = 90 }                        // typed, not ticked
        let holding = session.sets(for: session.exercises[1])[1]         // a hold in progress on this set
        plan.editDoc(doc(item("lunge")))
        #expect(try session.refreshFromPlan(protecting: [holding.id]) == .applied(added: 1, removed: 1))
        #expect(session.exercises.map(\.exerciseId) == ["lunge", "squat", "press"])
        #expect(session.sets(for: session.exercises[1])[0].weightKg == 90)
        #expect(session.sets(for: session.exercises[2]).contains { $0.id == holding.id })
    }

    @Test func removedSetsReportToTheTimers() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press")))
        let pressSets = Set(session.sets(for: session.exercises[1]).map(\.id))
        var removed: Set<UUID> = []
        session.onSetsRemoved = { removed.formUnion($0) }
        plan.editDoc(doc(item("squat")))
        _ = try session.refreshFromPlan()
        #expect(removed == pressSets)
    }

    @Test func swappingAnUntouchedExerciseMakesItTheAthletes() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press")))
        try session.swapExercise(session.exercises[1], to: "row")
        plan.editDoc(doc(item("squat"), item("press", sets: 5)))
        _ = try session.refreshFromPlan()
        #expect(session.exercises.map(\.exerciseId) == ["squat", "press", "row"])
    }

    @Test func aRoutineWorkoutIsNotAPlanAndDismissingClearsTheNotice() throws {
        let context = try seeded()
        let session = try WorkoutSession.start(template: doc(item("squat")), name: "R", defaultRestS: 120, in: context,
                                               clock: { t0 })
        #expect(session.exercises.allSatisfy { !$0.fromPlan })
        #expect(try session.refreshFromPlan() == .unchanged)
        let (planned, plan) = try startPlan(context, doc(item("squat")))
        plan.editDoc(doc(item("lunge")))
        _ = try planned.refreshFromPlan()
        #expect(planned.coachChangeNotice != nil)
        planned.dismissCoachChangeNotice()
        #expect(planned.coachChangeNotice == nil)
    }

    @Test func tickingASetClearsTheMarker() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat")))
        plan.editDoc(doc(item("lunge")))
        _ = try session.refreshFromPlan()
        let lunge = session.exercises[0]
        #expect(lunge.coachChanged)
        try session.complete(session.sets(for: lunge)[0])
        #expect(!session.exercises[0].coachChanged)
    }
}

private extension Array where Element == PlanRevisionMerge.MergeStep {
    var keptIds: [UUID] { compactMap { if case .keep(let id) = $0 { id } else { nil } } }
    var removedIds: [UUID] { compactMap { if case .remove(let id) = $0 { id } else { nil } } }
    var inserts: [(item: TemplateItem, index: Int, coachChanged: Bool)] {
        compactMap { if case .insert(let item, let at, let changed) = $0 { (item, at, changed) } else { nil } }
    }
}
