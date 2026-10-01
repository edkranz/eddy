import Foundation
import Testing
@testable import Eddy

@MainActor
struct LiveWorkoutViewTests {
    func sets(_ types: [SetType]) -> [WorkoutSet] {
        let wex = UUID()
        return types.enumerated().map { WorkoutSet(workoutExerciseId: wex, sort: $0.offset, type: $0.element) }
    }

    @Test func labelsNumberNormalSetsAndLetterTheRest() {
        let s = sets([.warmup, .normal, .drop, .normal, .failure])
        #expect(s.map { LiveWorkoutView.label(for: $0, in: s) } == ["W", "1", "D", "2", "F"])
    }

    @Test func typeIndexSeparatesWarmupsFromWorkingSets() {
        let s = sets([.warmup, .warmup, .normal, .drop])
        #expect(s.map { LiveWorkoutView.typeIndex(of: $0, in: s) } == [0, 1, 0, 1])
    }
}
