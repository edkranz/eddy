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
                      inProgress: Bool = false, superset: String? = nil) -> PlanRevisionMerge.LiveItem {
        .init(id: id, exerciseId: exerciseId, fromPlan: fromPlan, hasCompletedSet: done, inProgress: inProgress,
              superset: superset)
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
        #expect(steps.inserts.map(\.index) == [2, 3])      // the kept squat and curl stay in front, the inserts follow in the new doc's order
    }

    @Test func noChangeWhenTheDocIsTheSame() {
        let a = UUID(), b = UUID()
        let same = doc(item("squat"), item("press"))
        let items = [live(a, "squat"), live(b, "press")]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: same, previousDoc: same)
        #expect(steps == [.keep(a), .keep(b)])
        #expect(!PlanRevisionMerge.changes(steps, live: items))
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

    @Test func insertsFollowTheKeptExercisesInTheNewDocsOrder() {
        let squat = UUID(), curl = UUID(), press = UUID()
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat", done: true), live(curl, "curl", fromPlan: false), live(press, "press")],
            newDoc: doc(item("lunge"), item("squat"), item("dip")))
        #expect(steps.inserts.map(\.item.exerciseId) == ["lunge", "dip"])
        // The kept squat stays first (the athlete's), the manual curl after it; the inserts follow in the new doc's order.
        #expect(steps.inserts.map(\.index) == [2, 3])
        #expect(PlanRevisionMerge.order(of: steps).count == 4)
        #expect(PlanRevisionMerge.order(of: steps).first == .live(squat))
    }

    @Test func insertsKeepTheirPlaceWhenTheAthleteDeletedAnUntouchedExercise() {
        let a = UUID(), c = UUID()
        // The athlete deleted B. The coach left B alone, changed C and added D: B's slot is no hole in the order.
        let old = doc(item("a"), item("b"), item("c"))
        let new = doc(item("a"), item("b"), item("c", sets: 4), item("d"))
        let steps = PlanRevisionMerge.apply(live: [live(a, "a", done: true), live(c, "c")], newDoc: new, previousDoc: old)
        #expect(steps.removedIds == [c])
        let placed = PlanRevisionMerge.order(of: steps)
        #expect(placed.count == 3)
        #expect(placed[0] == .live(a))
        #expect(placed[1] == .new(steps.inserts[0].item) && steps.inserts[0].item.exerciseId == "c")
        #expect(placed[2] == .new(steps.inserts[1].item) && steps.inserts[1].item.exerciseId == "d")
        #expect(steps.inserts.map(\.index) == [1, 2])
    }

    @Test func aCoachReorderOfUntouchedExercisesIsApplied() {
        let a = UUID(), b = UUID(), c = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let items = [live(a, "squat"), live(b, "press"), live(c, "row")]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: doc(item("row"), item("squat"), item("press")),
                                            previousDoc: old)
        #expect(steps == [.keep(c), .keep(a), .keep(b)])
        #expect(PlanRevisionMerge.changes(steps, live: items))   // only positions changed
    }

    @Test func touchedAndManualExercisesKeepTheirRelativeOrderWhileUntouchedOnesFollowTheNewDoc() {
        let touched = UUID(), manual = UUID(), press = UUID(), row = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let steps = PlanRevisionMerge.apply(
            live: [live(touched, "squat", done: true), live(manual, "curl", fromPlan: false), live(press, "press"),
                   live(row, "row")],
            newDoc: doc(item("row"), item("press"), item("squat")), previousDoc: old)
        let order = PlanRevisionMerge.order(of: steps).compactMap { place -> UUID? in
            if case .live(let id) = place { id } else { nil }
        }
        #expect(order == [touched, manual, row, press])
        #expect(order.firstIndex(of: touched)! < order.firstIndex(of: manual)!)
    }

    // A kept exercise with no match in the new doc stays right after the exercise it followed in the live list.

    @Test func aSwappedExerciseMidListStaysPutUnderARevOnlyBump() {
        let squat = UUID(), dip = UUID(), row = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let items = [live(squat, "squat"), live(dip, "dip", fromPlan: false, done: true), live(row, "row")]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: old, previousDoc: old)
        #expect(steps == [.keep(squat), .keep(dip), .keep(row)])
        #expect(!PlanRevisionMerge.changes(steps, live: items))
    }

    @Test func aSwappedExerciseStaysAfterItsPredecessorWhenTheCoachChangesALaterOne() {
        let squat = UUID(), dip = UUID(), row = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat"), live(dip, "dip", fromPlan: false, done: true), live(row, "row")],
            newDoc: doc(item("squat"), item("press"), item("row", sets: 4)), previousDoc: old)
        #expect(steps.removedIds == [row])
        #expect(PlanRevisionMerge.order(of: steps).prefix(2) == [.live(squat), .live(dip)])
        #expect(steps.inserts.map(\.item.exerciseId) == ["row"])
        #expect(steps.inserts.map(\.index) == [2])
    }

    @Test func aTouchedExerciseTheCoachRemovedStaysWhereItWas() {
        let squat = UUID(), press = UUID(), row = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let items = [live(squat, "squat"), live(press, "press", done: true), live(row, "row")]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: doc(item("squat"), item("row")), previousDoc: old)
        #expect(steps == [.keep(squat), .keep(press), .keep(row)])
        #expect(!PlanRevisionMerge.changes(steps, live: items))
    }

    @Test func aManualExerciseMidListStaysPutWithAnUnchangedDoc() {
        let squat = UUID(), curl = UUID(), row = UUID()
        let same = doc(item("squat"), item("row"))
        let items = [live(squat, "squat"), live(curl, "curl", fromPlan: false), live(row, "row")]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: same, previousDoc: same)
        #expect(steps == [.keep(squat), .keep(curl), .keep(row)])
        #expect(!PlanRevisionMerge.changes(steps, live: items))
    }

    @Test func aKeptExerciseStaysAfterTheReplacementOfAChangedPredecessor() {
        let squat = UUID(), bench = UUID(), row = UUID(), curl = UUID()
        let old = doc(item("squat"), item("bench"), item("row"))
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat", done: true), live(bench, "bench"), live(row, "row"), live(curl, "curl", fromPlan: false)],
            newDoc: doc(item("squat"), item("bench"), item("row", sets: 4)), previousDoc: old)
        #expect(steps.removedIds == [row])
        let placed = PlanRevisionMerge.order(of: steps)
        #expect(placed.count == 4)
        #expect(placed[0] == .live(squat) && placed[1] == .live(bench))
        #expect(placed[2] == .new(steps.inserts[0].item) && steps.inserts[0].item.exerciseId == "row")
        #expect(placed[3] == .live(curl))
    }

    @Test func aKeptExerciseStaysAfterAnUntouchedPredecessorTheCoachChanged() {
        let squat = UUID(), dip = UUID(), row = UUID()
        let old = doc(item("squat"), item("press"), item("row"))
        let steps = PlanRevisionMerge.apply(
            live: [live(squat, "squat"), live(dip, "dip", fromPlan: false, done: true), live(row, "row")],
            newDoc: doc(item("squat", sets: 4), item("press"), item("row")), previousDoc: old)
        let placed = PlanRevisionMerge.order(of: steps)
        #expect(placed.count == 3)
        #expect(placed[0] == .new(steps.inserts[0].item) && steps.inserts[0].item.exerciseId == "squat")
        #expect(placed[1] == .live(dip) && placed[2] == .live(row))
    }

    @Test func twoPlanItemsOfOneExerciseKeepTheirOwnMatchOnARevOnlyBump() {
        let first = UUID(), second = UUID()
        let same = doc(item("squat", sets: 3), item("squat", sets: 5))   // working sets, then a back-off
        let items = [live(first, "squat"), live(second, "squat", done: true)]
        let steps = PlanRevisionMerge.apply(live: items, newDoc: same, previousDoc: same)
        #expect(steps == [.keep(first), .keep(second)])
        #expect(!PlanRevisionMerge.changes(steps, live: items))
    }

    @Test func aKeptFirstExerciseStaysFirst() {
        let curl = UUID(), squat = UUID()
        let same = doc(item("squat"))
        let steps = PlanRevisionMerge.apply(live: [live(curl, "curl", fromPlan: false), live(squat, "squat")],
                                            newDoc: doc(item("squat"), item("press")), previousDoc: same)
        #expect(PlanRevisionMerge.order(of: steps).first == .live(curl))
    }

    @Test func aSupersetLabelThatCollidesWithAnExistingOneIsRemapped() {
        let m1 = UUID(), m2 = UUID()
        let steps = PlanRevisionMerge.apply(
            live: [live(m1, "curl", fromPlan: false, superset: "A"), live(m2, "dip", fromPlan: false, superset: "A")],
            newDoc: doc(TemplateItem(exerciseId: "press", superset: "A", sets: item("press").sets),
                        TemplateItem(exerciseId: "row", superset: "A", sets: item("row").sets),
                        TemplateItem(exerciseId: "lunge", superset: "B", sets: item("lunge").sets)))
        let labels = steps.inserts.map(\.item.superset)
        #expect(labels[0] != "A" && labels[0] == labels[1])   // the pair stays a pair, under a free letter
        #expect(labels[2] != "A" && labels[2] != labels[0])
    }

    @Test func aSupersetLabelThePlansOwnKeptPartnerHoldsIsKept() {
        let squat = UUID()
        let old = doc(TemplateItem(exerciseId: "squat", superset: "A", sets: item("squat").sets),
                      TemplateItem(exerciseId: "lunge", superset: "A", sets: item("lunge").sets))
        let new = doc(TemplateItem(exerciseId: "squat", superset: "A", sets: item("squat").sets),
                      TemplateItem(exerciseId: "lunge", superset: "A", sets: item("lunge", sets: 5).sets))
        let steps = PlanRevisionMerge.apply(live: [live(squat, "squat", done: true, superset: "A")], newDoc: new,
                                            previousDoc: old)
        #expect(steps.inserts.map(\.item.superset) == ["A"])   // still pairs with the kept squat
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
        #expect(session.exercises[3].id == manual.id)   // stays after the replacement of the exercise it followed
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

    @Test func successiveRevisionsDoNotMoveAKeptExerciseUp() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press"), item("row")))
        try session.complete(session.sets(for: session.exercises[0])[0])
        try session.addExercise("curl")
        let order = ["squat", "press", "row", "curl"]
        for sets in [4, 5, 6] {
            plan.editDoc(doc(item("squat"), item("press"), item("row", sets: sets)))
            _ = try session.refreshFromPlan()
            #expect(session.exercises.map(\.exerciseId) == order, "after \(sets) sets")
            #expect(session.sets(for: session.exercises[2]).count == sets)
        }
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
        #expect(session.exercises.map(\.exerciseId) == ["squat", "press", "lunge"])
        #expect(session.sets(for: session.exercises[0])[0].weightKg == 90)
        #expect(session.sets(for: session.exercises[1]).contains { $0.id == holding.id })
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
        #expect(session.exercises.map(\.exerciseId) == ["squat", "row", "press"])   // the swapped row stays after the squat
    }

    @Test func draggingAnUntouchedExerciseMakesItTheAthletes() throws {
        let context = try seeded()
        let d = doc(item("squat"), item("press"), item("row"))
        let (session, plan) = try startPlan(context, d)
        try session.complete(session.sets(for: session.exercises[0])[0])   // the squat is logged
        try session.moveExercises(from: [2], to: 0)                          // the athlete does the row first
        let order = session.exercises.map(\.id)
        #expect(session.exercises.map(\.exerciseId) == ["row", "squat", "press"])
        #expect(!session.exercises[0].fromPlan)
        plan.editDoc(d)   // a rev-only bump: the coach changed only the name or rationale
        #expect(try session.refreshFromPlan() == .unchanged)
        #expect(session.exercises.map(\.id) == order)
        #expect(session.coachChangeNotice == nil)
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

    @Test func theDocDifferingFromTheBaselineAppliesEvenAtTheSameRev() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press")))
        plan.docData = try JSONEncoder().encode(doc(item("squat"), item("row")))   // rev stays 1
        #expect(try session.refreshFromPlan() == .applied(added: 1, removed: 1))
        #expect(session.exercises.map(\.exerciseId) == ["squat", "row"])
    }

    @Test func aCoachReorderMovesUntouchedExercises() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press"), item("row")))
        let ids = session.exercises.map(\.id)
        plan.editDoc(doc(item("row"), item("squat"), item("press")))
        #expect(try session.refreshFromPlan() == .reordered)
        #expect(session.exercises.map(\.id) == [ids[2], ids[0], ids[1]])
        #expect(session.exercises.map(\.sort) == [0, 1, 2])
        #expect(session.exercises.allSatisfy { !$0.coachChanged })
    }

    @Test func theBaselineIsRememberedOnlyAfterTheMergeIsSaved() throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press")))
        let defaults = UserDefaults.standard
        let revKey = WorkoutSession.planRevKey(session.workout.id)
        let oldRev = plan.docRev
        // commit() calls onChange right after its save: the baseline is still the old one then.
        var recorded: Int?
        session.onChange = { recorded = defaults.object(forKey: revKey) as? Int }
        plan.editDoc(doc(item("squat"), item("press", sets: 4)))
        _ = try session.refreshFromPlan()
        #expect(recorded == oldRev)
        #expect(defaults.integer(forKey: revKey) == plan.docRev && plan.docRev != oldRev)
        let stored = defaults.data(forKey: WorkoutSession.planDocKey(session.workout.id))
            .flatMap { try? JSONDecoder().decode(TemplateDoc.self, from: $0) }
        #expect(stored == plan.templateDoc)
    }

    @Test(arguments: ["rir", "setCount", "rest", "superset", "excluded", "setType", "side", "maxTest"])
    func anExerciseTheAthleteChangedIsKept(_ edit: String) throws {
        let context = try seeded()
        let (session, plan) = try startPlan(context, doc(item("squat"), item("press"), item("row")))
        let press = session.exercises[1]
        switch edit {
        case "rir": try session.update(session.sets(for: press)[0]) { $0.rir = 2 }
        case "setCount": try session.addSet(to: press)
        case "rest": try session.setRest(45, for: press)
        case "superset": try session.setSuperset(press, members: [session.exercises[2].id])
        case "setType": try session.update(session.sets(for: press)[1]) { $0.setType = .failure }
        case "side": try session.update(session.sets(for: press)[1]) { $0.setSide = .left }
        case "maxTest": try session.update(session.sets(for: press)[2]) { $0.isMaxTest = true }
        default: press.excludeFromTrends = true; try context.save()
        }
        plan.editDoc(doc(item("squat"), item("press", sets: 5), item("row", sets: 5)))
        _ = try session.refreshFromPlan()
        #expect(session.exercises.contains { $0.id == press.id }, "\(edit)")
        #expect(!(session.exercises.first { $0.id == press.id }?.coachChanged ?? true), "\(edit)")
        #expect(session.exercises.filter { $0.exerciseId == "press" }.count == 1, "\(edit)")
    }
}

private extension Array where Element == PlanRevisionMerge.MergeStep {
    var keptIds: [UUID] { compactMap { if case .keep(let id) = $0 { id } else { nil } } }
    var removedIds: [UUID] { compactMap { if case .remove(let id) = $0 { id } else { nil } } }
    var inserts: [(item: TemplateItem, index: Int, coachChanged: Bool)] {
        compactMap { if case .insert(let item, let at, let changed) = $0 { (item, at, changed) } else { nil } }
    }
}
