import Testing
@testable import Eddy

struct SwapListTests {
    let subs = [SubstituteDTO(exerciseId: "db-bench", name: "Dumbbell Bench", score: 0.9),
                SubstituteDTO(exerciseId: "push-up", name: "Push-up", score: 0.7)]

    @Test func suggestionsFirstThenTheRestOfTheLibraryWithoutTheCurrentExercise() {
        let list = SwapList.make(suggested: subs, matching: ["bench", "db-bench", "fly", "push-up"], current: "bench",
                                 searching: false)
        #expect(list.suggested.map(\.exerciseId) == ["db-bench", "push-up"])
        #expect(list.library == ["fly"])
    }

    @Test func searchFiltersSuggestionsToMatches() {
        let list = SwapList.make(suggested: subs, matching: ["db-bench"], current: "bench", searching: true)
        #expect(list.suggested.map(\.exerciseId) == ["db-bench"])
        #expect(list.library.isEmpty)
    }
}
