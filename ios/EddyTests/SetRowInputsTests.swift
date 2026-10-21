import Foundation
import Testing
@testable import Eddy

/// Which input columns a set row has for a tracking type (spec §8): holds, carries and timed sets get an optional kg
/// field when the exercise has equipment, the set's target has a weight, or the previous set had one.
@MainActor
struct SetRowInputsTests {
    let kg = UnitFormatter(system: .metric)

    @Test func holdPerSideWithDumbbellShowsKg() {
        #expect(SetTable.showsWeight(tracking: .holdPerSide, exerciseEquipment: ["dumbbell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: ["kettlebell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .distanceDuration, exerciseEquipment: ["kettlebell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .duration, exerciseEquipment: ["sled"], target: SetTargets(), previous: nil))
        #expect(SetTable.inputHeaders(.holdPerSide, weightUnit: "kg", distanceUnit: "km", showsWeight: true) == ["kg", "Sec"])
    }

    @Test func bodyweightPlankHasNoKg() {
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(holdS: 60), previous: nil))
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(),
                                      previous: SetSnapshot(holdS: 60)))
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(weightKg: 0), previous: nil))
        #expect(SetTable.inputHeaders(.hold, weightUnit: "kg", distanceUnit: "km", showsWeight: false) == ["Sec"])
    }

    @Test func aTargetOrPreviousWeightShowsKgWithoutEquipment() {
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(weightKg: 10), previous: nil))
        #expect(SetTable.showsWeight(tracking: .duration, exerciseEquipment: [], target: SetTargets(),
                                     previous: SetSnapshot(weightKg: 12, durationS: 60)))
    }

    @Test func repsSetsKeepTheirOwnColumns() {
        #expect(SetTable.showsWeight(tracking: .weightReps, exerciseEquipment: [], target: SetTargets(), previous: nil))
        #expect(!SetTable.showsWeight(tracking: .bodyweightReps, exerciseEquipment: ["pull_up_bar"], target: SetTargets(), previous: nil))
        #expect(SetTable.inputHeaders(.weightReps, weightUnit: "kg", distanceUnit: "km", showsWeight: true) == ["kg", "Reps"])
        #expect(SetTable.inputHeaders(.bodyweightReps, weightUnit: "kg", distanceUnit: "km", showsWeight: false) == ["Load", "Reps"])
    }

    @Test func aCarryHeaderPutsKgBeforeDistanceAndTime() {
        #expect(SetTable.inputHeaders(.distanceDuration, weightUnit: "kg", distanceUnit: "km", showsWeight: true)
                == ["kg", "km", "Sec"])
        #expect(SetTable.inputHeaders(.distanceDuration, weightUnit: "kg", distanceUnit: "km", showsWeight: false)
                == ["km", "Sec"])
    }

    @Test func loadedHoldsAndCarriesDescribeTheirWeight() {
        #expect(PreviousPerformance.describe(SetSnapshot(side: .left, weightKg: 16, holdS: 45), tracking: .holdPerSide,
                                             formatter: kg) == "L 16 kg · 45 s")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 20, holdS: 30), tracking: .hold, formatter: kg) == "20 kg · 30 s")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 24, durationS: 90), tracking: .duration, formatter: kg) == "24 kg · 1:30")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 24, durationS: 60, distanceM: 5000), tracking: .distanceDuration,
                                             formatter: kg) == "24 kg · 5 km · 1:00")
        // A bodyweight hold reads as before.
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 0, holdS: 45), tracking: .hold, formatter: kg) == "45 s")
    }
}
