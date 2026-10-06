import Testing
@testable import Eddy

struct TrainSegmentTests {
    @Test func sectionsAreRoutinesSkillsMobilityGTGLibrary() {
        #expect(TrainSegment.allCases.map(\.title) == ["Routines", "Skills", "Mobility", "GTG", "Library"])
    }
}
