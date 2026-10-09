import Foundation
import Testing
@testable import Eddy

/// The run card's planned and matched lines (rest-and-run spec §5): pace maths and the user's units.
struct RunFormatTests {
    let easy = RunDoc(type: .easy, distanceKm: 8, durationMin: 45, pace: .init(from: "5:15", to: "5:30"))
    /// 8.2 km in 42:10.
    let ran = RunActuals(distanceM: 8_200, durationS: 2_530, hrAvg: 151.6)

    @Test func targetsOnOneLine() {
        #expect(RunFormat.targets(easy, units: .metric) == "8 km · 45 min · 5:15–5:30/km")
        #expect(RunFormat.targets(RunDoc(type: .easy, distanceKm: 8, hrZone: 2), units: .metric) == "8 km · Zone 2")
        #expect(RunFormat.targets(RunDoc(type: .long, distanceKm: 21.1), units: .metric) == "21.1 km")
        #expect(RunFormat.targets(RunDoc(type: .tempo, pace: .init(from: "4:30", to: "4:30")), units: .metric) == "4:30/km")
        #expect(RunFormat.targets(RunDoc(type: .intervals, description: "6 × 800 m"), units: .metric) == nil)
    }

    @Test func theMatchedLineSetsEachActualFigureAgainstItsTarget() {
        #expect(RunFormat.comparison(easy, run: ran, units: .metric)
            == "Planned 8 km · 45 min · 5:15–5:30/km → Ran 8.2 km · 42:10 · 5:08/km")
        let zone = RunDoc(type: .easy, durationMin: 45, hrZone: 2)
        #expect(RunFormat.comparison(zone, run: ran, units: .metric) == "Planned 45 min · Zone 2 → Ran 8.2 km · 42:10 · 5:08/km · 152 bpm")
        // No targets (a description only): just the run.
        #expect(RunFormat.comparison(RunDoc(type: .intervals, description: "6 × 800 m"), run: ran, units: .metric)
            == "Ran 8.2 km · 42:10 · 5:08/km")
        // No distance from Health (a treadmill run without one): the time only.
        #expect(RunFormat.actual(RunActuals(distanceM: nil, durationS: 1_800, hrAvg: nil), doc: easy, units: .metric) == "Ran 30:00")
    }

    @Test func paceIsWholeSecondsRoundedDown() {
        let metric = UnitFormatter(system: .metric)
        #expect(metric.pace(secondsPerKm: 2_530 / 8.2) == "5:08/km")   // 308.54 s/km
        #expect(metric.pace(secondsPerKm: 300) == "5:00/km")
        #expect(metric.pace(secondsPerKm: 359.99) == "5:59/km")
        #expect(TimeText.longClock(2_530.0) == "42:10")
        #expect(TimeText.longClock(3_730.0) == "1:02:10")
    }

    @Test func distancesKeepUpToTwoDecimalsAndLongPlansReadInHours() {
        #expect(RunFormat.targets(RunDoc(type: .long, distanceKm: 21.0975), units: .metric) == "21.1 km")
        #expect(RunFormat.targets(RunDoc(type: .easy, distanceKm: 5.25), units: .metric) == "5.25 km")
        #expect(RunFormat.targets(RunDoc(type: .long, durationMin: 90), units: .metric) == "1 h 30 min")
    }

    @Test func imperialUsersSeeMilesAndPacePerMile() {
        #expect(RunFormat.targets(easy, units: .imperial) == "4.97 mi · 45 min · 8:26–8:51/mi")
        #expect(RunFormat.actual(ran, doc: easy, units: .imperial) == "Ran 5.1 mi · 42:10 · 8:16/mi")
    }

    @Test func badPaceStringsAreLeftOut() {
        #expect(RunFormat.seconds("5:15") == 315)
        #expect(RunFormat.seconds("5:75") == nil)
        #expect(RunFormat.seconds("fast") == nil)
        #expect(RunFormat.targets(RunDoc(type: .easy, distanceKm: 5, pace: .init(from: "x", to: "5:30")), units: .metric) == "5 km")
    }
}
