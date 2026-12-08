import Foundation
import Testing
@testable import Eddy

/// Which input columns a set row has for a tracking type (spec §8): holds and carries get an optional kg field when the
/// exercise has load equipment, the set's target has a weight, or the previous set had one. Timed sets (rower, bike)
/// never do: the server takes no weight there.
@MainActor
struct SetRowInputsTests {
    let kg = UnitFormatter(system: .metric)

    @Test func holdPerSideWithDumbbellShowsKg() {
        #expect(SetTable.showsWeight(tracking: .holdPerSide, exerciseEquipment: ["dumbbell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: ["kettlebell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .distanceDuration, exerciseEquipment: ["kettlebell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: ["sled", "other"], target: SetTargets(), previous: nil))
        #expect(SetTable.inputHeaders(.holdPerSide, weightUnit: "kg", distanceUnit: "km", showsWeight: true) == ["kg", "Sec"])
    }

    @Test func bodyweightPlankHasNoKg() {
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(holdS: 60), previous: nil))
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(),
                                      previous: SetSnapshot(holdS: 60)))
        #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(weightKg: 0), previous: nil))
        #expect(SetTable.inputHeaders(.hold, weightUnit: "kg", distanceUnit: "km", showsWeight: false) == ["Sec"])
    }

    /// The engine's load implements (`LOAD_EQUIPMENT`), not "any equipment": a dead hang or a ring hold is bodyweight.
    @Test func onlyLoadEquipmentOpensTheKgField() {
        for item in ["barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "trap_bar", "landmine", "sled"] {
            #expect(SetTable.showsWeight(tracking: .holdPerSide, exerciseEquipment: [item], target: nil, previous: nil), "\(item)")
        }
        for item in ["pull_up_bar", "rings", "parallettes", "dip_bars", "bench", "bands", "box", "other"] {
            #expect(!SetTable.showsWeight(tracking: .hold, exerciseEquipment: [item], target: nil, previous: nil), "\(item)")
        }
        // A weight in the plan or last time still opens it.
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: ["rings"], target: SetTargets(weightKg: 10), previous: nil))
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: ["pull_up_bar"], target: nil,
                                     previous: SetSnapshot(weightKg: 12, holdS: 20)))
    }

    /// A timed `duration` set takes an optional kg (a suitcase carry for time); a rower or bike alone never grows one.
    @Test func timedDurationSetsShowKgForALoad() {
        #expect(SetTable.showsWeight(tracking: .duration, exerciseEquipment: ["dumbbell"], target: SetTargets(), previous: nil))
        #expect(SetTable.showsWeight(tracking: .duration, exerciseEquipment: [], target: SetTargets(weightKg: 10), previous: nil))
        #expect(SetTable.showsWeight(tracking: .duration, exerciseEquipment: [], target: nil,
                                     previous: SetSnapshot(weightKg: 12, durationS: 60)))
        #expect(!SetTable.showsWeight(tracking: .duration, exerciseEquipment: ["machine"], target: SetTargets(), previous: nil))
        #expect(SetTable.inputHeaders(.duration, weightUnit: "kg", distanceUnit: "km", showsWeight: true) == ["kg", "Sec"])
        #expect(SetTable.inputHeaders(.duration, weightUnit: "kg", distanceUnit: "km") == ["Sec"])
    }

    @Test func aTargetOrPreviousWeightShowsKgWithoutEquipment() {
        #expect(SetTable.showsWeight(tracking: .hold, exerciseEquipment: [], target: SetTargets(weightKg: 10), previous: nil))
        #expect(SetTable.showsWeight(tracking: .distanceDuration, exerciseEquipment: [], target: SetTargets(),
                                     previous: SetSnapshot(weightKg: 12, durationS: 60)))
    }

    /// The exercise decides for all its rows: any set that qualifies, or already has a weight, opens the column.
    @Test func theExerciseShowsKgWhenAnySetQualifies() {
        let wex = UUID()
        func set(_ i: Int, weight: Double? = nil, target: Double? = nil) -> WorkoutSet {
            let s = WorkoutSet(workoutExerciseId: wex, sort: i, weightKg: weight)
            s.targets = SetTargets(weightKg: target)
            return s
        }
        let plain = [set(0), set(1)]
        #expect(!LiveWorkoutView.showsWeight(tracking: .hold, equipment: [], sets: plain, previous: []))
        #expect(LiveWorkoutView.showsWeight(tracking: .hold, equipment: ["kettlebell"], sets: plain, previous: []))
        #expect(LiveWorkoutView.showsWeight(tracking: .hold, equipment: [], sets: [set(0), set(1, target: 8)], previous: []))
        #expect(LiveWorkoutView.showsWeight(tracking: .hold, equipment: [], sets: [set(0), set(1, weight: 5)], previous: []))
        // Last time's matching row: the second set had a weight.
        #expect(LiveWorkoutView.showsWeight(tracking: .hold, equipment: [], sets: plain,
                                            previous: [SetSnapshot(holdS: 30), SetSnapshot(weightKg: 6, holdS: 30)]))
        #expect(!LiveWorkoutView.showsWeight(tracking: .duration, equipment: ["machine"], sets: [set(0)], previous: []))
        #expect(LiveWorkoutView.showsWeight(tracking: .duration, equipment: ["machine"], sets: [set(0, weight: 5)], previous: []))
    }

    /// 362 pt of row against a 375 pt phone's 335: a weighted carry gives up its RIR column, nothing else does.
    @Test func aWeightedCarryHasNoRIRColumn() {
        #expect(!SetTable.showsRIR(.distanceDuration, showsWeight: true, setting: true))
        #expect(SetTable.showsRIR(.distanceDuration, showsWeight: false, setting: true))
        #expect(SetTable.showsRIR(.holdPerSide, showsWeight: true, setting: true))
        #expect(!SetTable.showsRIR(.hold, showsWeight: true, setting: false))
        // Previous keeps its 64 pt unless a hold row has both kg and RIR.
        #expect(SetTable.previousMin(.hold, showsWeight: true, showRIR: false) == 64)
        #expect(SetTable.previousMin(.distanceDuration, showsWeight: true, showRIR: false) == 64)
        #expect(SetTable.previousMin(.hold, showsWeight: true, showRIR: true) == 52)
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
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 24, durationS: 90), tracking: .duration, formatter: kg) == "1:30")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 24, durationS: 60, distanceM: 5000), tracking: .distanceDuration,
                                             formatter: kg) == "24 kg · 5 km · 1:00")
        // A bodyweight hold reads as before.
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 0, holdS: 45), tracking: .hold, formatter: kg) == "45 s")
    }
}
