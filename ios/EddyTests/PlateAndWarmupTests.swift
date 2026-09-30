import Foundation
import SwiftData
import Testing
@testable import Eddy

struct PlateCalculatorTests {
    let gym = UserSettings.defaultPlates

    @Test func loadsHeaviestFirst() {
        let load = PlateCalculator.load(targetKg: 100, barKg: 20, plates: gym)
        #expect(load.perSide == [25, 15])
        #expect(load.totalKg == 100)
        #expect(load.isExact)
    }

    @Test func handlesFractionalPlates() {
        let load = PlateCalculator.load(targetKg: 62.5, barKg: 20, plates: gym)
        #expect(load.perSide == [20, 1.25])
        #expect(load.isExact)
    }

    @Test func respectsLimitedInventoryWhereGreedyFails() {
        // Greedy takes 25 and gets stuck at 25; 15 + 15 is exact.
        let plates = [PlateSpec(kg: 25, count: 1), PlateSpec(kg: 15, count: 2)]
        let load = PlateCalculator.load(targetKg: 80, barKg: 20, plates: plates)
        #expect(load.perSide == [15, 15])
        #expect(load.isExact)
    }

    @Test func reportsShortfallWhenUnreachable() {
        let load = PlateCalculator.load(targetKg: 101, barKg: 20, plates: gym)
        #expect(load.totalKg == 100)
        #expect(load.remainderKg == 1)
        #expect(!load.isExact)
    }

    @Test func belowOrAtBar() {
        #expect(PlateCalculator.load(targetKg: 20, barKg: 20, plates: gym) == PlateLoad(perSide: [], totalKg: 20, remainderKg: 0))
        #expect(PlateCalculator.load(targetKg: 15, barKg: 20, plates: gym).remainderKg == -5)
    }

    @Test func runsOutOfPlates() {
        let load = PlateCalculator.load(targetKg: 400, barKg: 20, plates: [PlateSpec(kg: 20, count: 2)])
        #expect(load.perSide == [20, 20])
        #expect(load.totalKg == 100)
    }
}

struct WarmupGeneratorTests {
    @Test func barbellRamp() {
        #expect(WarmupGenerator.generate(workingKg: 100, barKg: 20, incrementKg: 2.5) == [
            WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 40, reps: 5),
            WarmupSet(weightKg: 60, reps: 3), WarmupSet(weightKg: 80, reps: 2),
        ])
    }

    @Test func lightWorkingWeightSkipsDuplicateSteps() {
        #expect(WarmupGenerator.generate(workingKg: 40, barKg: 20, incrementKg: 2.5) == [
            WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 25, reps: 3), WarmupSet(weightKg: 32.5, reps: 2),
        ])
    }

    @Test func dumbbellsRoundToIncrementWithoutBar() {
        #expect(WarmupGenerator.generate(workingKg: 30, barKg: nil, incrementKg: 2) == [
            WarmupSet(weightKg: 12, reps: 5), WarmupSet(weightKg: 18, reps: 3), WarmupSet(weightKg: 24, reps: 2),
        ])
    }

    @Test func emptyBarOrNothingNeeded() {
        #expect(WarmupGenerator.generate(workingKg: 20, barKg: 20, incrementKg: 2.5).isEmpty)
        #expect(WarmupGenerator.generate(workingKg: 0, barKg: 20, incrementKg: 2.5).isEmpty)
    }

    @Test func incrementFromPlates() {
        #expect(WarmupGenerator.barbellIncrement(plates: UserSettings.defaultPlates) == 2.5)
        #expect(WarmupGenerator.barbellIncrement(plates: [PlateSpec(kg: 5, count: 2), PlateSpec(kg: 0.5, count: 0)]) == 10)
    }
}
