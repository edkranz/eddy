import Foundation
import Testing
@testable import Eddy

struct PRDetectorTests {
    let day1 = try! RepoFixtures.isoDate("2026-09-01T22:00:00.000Z")
    let day8 = try! RepoFixtures.isoDate("2026-09-08T22:00:00.000Z")

    private func set(_ id: String, _ workout: String, _ at: Date, _ type: String = "normal", kg: Double, reps: Int, rir: Int = 2) -> ProgressSetInput {
        ProgressSetInput(setId: id, workoutId: workout, startedAt: at, type: type, weightKg: kg, reps: reps, rir: rir)
    }

    private func detect(history: [ProgressSetInput], current: [ProgressSetInput]) -> [PRKind] {
        PRDetector.detect(trackingType: "weight_reps", bwFactor: nil, timeZoneId: "Australia/Sydney", bodyweights: [],
                          history: history, current: current).map(\.kind)
    }

    @Test func firstSessionHasNoPRs() {
        #expect(detect(history: [], current: [set("c1", "w2", day8, kg: 100, reps: 5)]).isEmpty)
    }

    @Test func heavierSetBeatsEveryLoadRecord() {
        let kinds = detect(history: [set("h1", "w1", day1, kg: 100, reps: 5)], current: [set("c1", "w2", day8, kg: 105, reps: 5)])
        #expect(kinds == [.heaviestWeight, .bestE1RM, .bestVolumeSet, .mostRepsAtWeight])
    }

    @Test func equallingARecordIsNotAPR() {
        #expect(detect(history: [set("h1", "w1", day1, kg: 100, reps: 5)], current: [set("c1", "w2", day8, kg: 100, reps: 5)]).isEmpty)
    }

    @Test func moreRepsAtALighterWeightIsARepAndVolumePR() {
        let kinds = detect(history: [set("h1", "w1", day1, kg: 100, reps: 5)], current: [set("c1", "w2", day8, kg: 80, reps: 8, rir: 4)])
        #expect(kinds == [.bestVolumeSet, .mostRepsAtWeight])
    }

    @Test func warmUpsNeverSetPRs() {
        #expect(detect(history: [set("h1", "w1", day1, kg: 100, reps: 5)], current: [set("c1", "w2", day8, "warmup", kg: 120, reps: 5)]).isEmpty)
    }
}

struct PRFormatterTests {
    private func pr(_ kind: PRKind, _ value: Double, key: Double? = nil) -> PRRecord {
        PRRecord(kind: kind, value: value, at: .now, workoutId: "w", setId: "s", weightKg: key, reps: nil, holdS: nil)
    }

    @Test func formatsLoadRecordsInTheUserUnits() {
        #expect(PRFormatter.label(pr(.heaviestWeight, 105, key: 105), trackingType: "weight_reps", imperial: false) == "Heaviest weight: 105 kg")
        #expect(PRFormatter.value(pr(.heaviestWeight, 105), imperial: true) == "231.5 lb")
        #expect(PRFormatter.label(pr(.bestE1RM, 126), trackingType: "weight_reps", imperial: false) == "Best e1RM: 126 kg")
        #expect(PRFormatter.title(pr(.heaviestWeight, 10, key: 10), trackingType: "bodyweight_reps", imperial: false) == "Heaviest added weight")
    }

    @Test func formatsRepAndHoldRecords() {
        #expect(PRFormatter.label(pr(.mostRepsAtWeight, 8, key: 0), trackingType: "bodyweight_reps", imperial: false) == "Most reps at bodyweight: 8 reps")
        #expect(PRFormatter.title(pr(.mostRepsAtWeight, 5, key: 10), trackingType: "bodyweight_reps", imperial: false) == "Most reps at BW +10 kg")
        #expect(PRFormatter.title(pr(.mostRepsAtWeight, 6, key: -20), trackingType: "bodyweight_reps", imperial: false) == "Most reps at BW −20 kg")
        #expect(PRFormatter.title(pr(.mostRepsAtWeight, 5, key: 100), trackingType: "weight_reps", imperial: false) == "Most reps at 100 kg")
        #expect(PRFormatter.label(pr(.longestHold, 45), trackingType: "hold", imperial: false) == "Longest hold: 45 s")
        // A hold reads as the set did (`TimeText.short`): a tenth under a minute, a clock from one.
        #expect(PRFormatter.value(pr(.longestHold, 12.5), imperial: false) == "12.5 s")
        #expect(PRFormatter.value(pr(.longestHold, 90), imperial: false) == "1:30")
    }
}
