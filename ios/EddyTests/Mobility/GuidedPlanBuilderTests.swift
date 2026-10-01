import Foundation
import Testing
@testable import Eddy

func templateDoc(_ json: String) throws -> TemplateDoc {
    try JSONDecoder().decode(TemplateDoc.self, from: Data(json.utf8))
}

let stubExercises: [String: GuidedExerciseInfo] = [
    "pigeon-stretch": GuidedExerciseInfo(name: "Pigeon Stretch", category: "stretch", trackingType: "hold_per_side"),
    "deep-squat-hold": GuidedExerciseInfo(name: "Deep Squat Hold", category: "mobility", trackingType: "hold"),
    "cat-cow": GuidedExerciseInfo(name: "Cat-Cow", category: "mobility", trackingType: "duration"),
    "hip-cars": GuidedExerciseInfo(name: "Hip CARs", category: "mobility", trackingType: "reps_per_side"),
    "band-shoulder-dislocates": GuidedExerciseInfo(name: "Band Shoulder Dislocates", category: "mobility", trackingType: "bodyweight_reps"),
    "barbell-bench-press": GuidedExerciseInfo(name: "Bench Press", category: "strength", trackingType: "weight_reps"),
    "pushups": GuidedExerciseInfo(name: "Pushups", category: "calisthenics", trackingType: "bodyweight_reps"),
]
let stubLookup: @Sendable (String) -> GuidedExerciseInfo? = { stubExercises[$0] }

@Suite struct GuidedPlanBuilderTests {
    @Test func perSideHoldBecomesLeftSwitchRight() throws {
        let doc = try templateDoc(#"{"v":1,"guided":true,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":45}]}]}]}"#)
        let steps = GuidedPlanBuilder.build(doc, lookup: stubLookup)
        #expect(steps.map(\.kind) == [.prepare, .work, .switchSides, .work])
        #expect(steps.map(\.durationS) == [10, 45, 5, 45])
        #expect(steps.map(\.side) == [nil, .left, nil, .right])
        #expect(steps[0].nextName == "Pigeon Stretch")
        #expect(GuidedPlanBuilder.totalSeconds(steps) == 105)
    }

    @Test func transitionsUseRestClampedToFiveToThirtySeconds() throws {
        func transition(rest: String) throws -> Int {
            let doc = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"deep-squat-hold","#
                + rest + #""sets":[{"type":"normal","hold_s":60}]},{"exercise_id":"cat-cow","sets":[{"type":"normal","duration_s":45}]}]}]}"#)
            let steps = GuidedPlanBuilder.build(doc, lookup: stubLookup)
            #expect(steps.map(\.kind) == [.prepare, .work, .transition, .work])
            #expect(steps[2].nextName == "Cat-Cow")
            #expect(steps[2].itemIndex == 1)
            return steps[2].durationS
        }
        #expect(try transition(rest: "") == 10)
        #expect(try transition(rest: #""rest_s":90,"#) == 30)
        #expect(try transition(rest: #""rest_s":2,"#) == 5)
        #expect(try transition(rest: #""rest_s":8,"#) == 8)
    }

    @Test func skipsNonGuidableItemsButKeepsFlatItemIndex() throws {
        let doc = try templateDoc(#"{"v":1,"blocks":[{"kind":"warmup","items":[{"exercise_id":"cat-cow","sets":[{"type":"normal","duration_s":30}]}]},{"kind":"main","items":[{"exercise_id":"barbell-bench-press","sets":[{"type":"normal","reps_min":5,"weight_kg":80}]},{"exercise_id":"pushups","sets":[{"type":"normal","reps_min":10}]},{"exercise_id":"deep-squat-hold","sets":[{"type":"normal","hold_s":60}]}]}]}"#)
        let work = GuidedPlanBuilder.build(doc, lookup: stubLookup).filter { $0.kind == .work }
        #expect(work.map(\.exerciseId) == ["cat-cow", "deep-squat-hold"])
        #expect(work.map(\.itemIndex) == [0, 3])
    }

    @Test func repDrillsUseDurationElseThreeSecondsPerRep() throws {
        let doc = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"hip-cars","sets":[{"type":"normal","reps_min":5,"reps_max":5,"duration_s":30}]},{"exercise_id":"band-shoulder-dislocates","sets":[{"type":"normal","reps_min":10}]}]}]}"#)
        let work = GuidedPlanBuilder.build(doc, lookup: stubLookup).filter { $0.kind == .work }
        #expect(work.map(\.durationS) == [30, 30, 30])
        #expect(work.map(\.targetReps) == [5, 5, 10])
        #expect(work.map(\.side) == [.left, .right, nil])
    }

    @Test func multipleSetsGetARestBetweenThemAndCountSets() throws {
        let doc = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"deep-squat-hold","rest_s":12,"sets":[{"type":"normal","hold_s":30},{"type":"normal","hold_s":30}]}]}]}"#)
        let steps = GuidedPlanBuilder.build(doc, lookup: stubLookup)
        #expect(steps.map(\.kind) == [.prepare, .work, .transition, .work])
        #expect(steps[2].durationS == 12)
        #expect(steps[2].setIndex == 1)
        #expect(steps[3].setIndex == 1)
        #expect(steps[3].setCount == 2)
    }

    @Test func missingOrTinyTimesFallBackSafely() throws {
        let doc = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"deep-squat-hold","sets":[{"type":"normal"},{"type":"normal","hold_s":2}]}]}]}"#)
        let work = GuidedPlanBuilder.build(doc, lookup: stubLookup).filter { $0.kind == .work }
        #expect(work.map(\.durationS) == [30, 5])
    }

    @Test func emptyOrNonGuidableDocBuildsNothing() throws {
        let strengthOnly = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"barbell-bench-press","sets":[{"type":"normal","reps_min":5}]},{"exercise_id":"unknown-id","sets":[{"type":"normal","hold_s":30}]}]}]}"#)
        let empty = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[]}]}"#)
        #expect(GuidedPlanBuilder.build(strengthOnly, lookup: stubLookup).isEmpty)
        #expect(GuidedPlanBuilder.build(empty, lookup: stubLookup).isEmpty)
        #expect(!GuidedPlanBuilder.hasGuidableItems(strengthOnly, lookup: stubLookup))
        #expect(!GuidedPlanBuilder.hasGuidableItems(empty, lookup: stubLookup))
    }

    @Test func bundledTenMinuteRoutinesAreAboutTenMinutes() throws {
        struct RefExercise: Decodable { let id: String; let name: String; let category: String; let tracking_type: String }
        struct Ref: Decodable { let exercises: [RefExercise] }
        let url = try #require(Bundle.main.url(forResource: "reference", withExtension: "json"))
        let ref = try JSONDecoder().decode(Ref.self, from: Data(contentsOf: url))
        let info = Dictionary(uniqueKeysWithValues: ref.exercises.map {
            ($0.id, GuidedExerciseInfo(name: $0.name, category: $0.category, trackingType: $0.tracking_type))
        })
        let morning = try #require(RoutineTemplateCatalog.loadBundled().first { $0.id == "morning-10-min-mobility" })
        let steps = GuidedPlanBuilder.build(morning.doc, lookup: { info[$0] })
        #expect(GuidedPlanBuilder.totalSeconds(steps) == 634)
        #expect((540...720).contains(GuidedPlanBuilder.totalSeconds(steps)))
        let hips = try #require(RoutineTemplateCatalog.loadBundled().first { $0.id == "hip-opener-10-min" })
        #expect(GuidedPlanBuilder.totalSeconds(GuidedPlanBuilder.build(hips.doc, lookup: { info[$0] })) == 626)
        for template in RoutineTemplateCatalog.loadBundled() {
            let work = GuidedPlanBuilder.build(template.doc, lookup: { info[$0] }).filter { $0.kind == .work }
            #expect(!work.isEmpty, "\(template.id) builds no work steps")
        }
    }
}
