import Foundation
import Testing
@testable import Eddy

@Suite struct ActivityPresentationTests {
    func activity(type: String, minutes: Double, meters: Double?) -> ImportedActivity {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        return ImportedActivity(
            id: UUID(), hkUuid: "hk", type: type, startedAt: start, endedAt: start.addingTimeInterval(minutes * 60),
            distanceM: meters, hrAvg: 165, hrMax: 182, ascentM: 120, descentM: nil
        )
    }

    @Test func formatsARun() {
        let p = ActivityPresentation(activity(type: "run", minutes: 50, meters: 10_000))
        #expect(p.title == "Run")
        #expect(p.symbol == "figure.run")
        #expect(p.duration == "50 min")
        #expect(p.distance == "10 km")
        #expect(p.pace == "5:00/km")
        #expect(p.heartRate == "165 avg · 182 max bpm")
        #expect(p.elevation == "↑ 120 m")
        #expect(p.intensity == "Auto")
    }

    @Test func formatsImperialPace() {
        // 3000 s / 10000 m x 1609.344 = 482.8 s -> 8:02/mi (whole seconds, rounded down, as on the run card)
        let p = ActivityPresentation(activity(type: "run", minutes: 50, meters: 10_000), imperial: true)
        #expect(p.pace == "8:02/mi")
        #expect(p.distance == "6.21 mi")
    }

    @Test func ridesHaveNoPaceAndLongDurationsShowHours() {
        let p = ActivityPresentation(activity(type: "cycle", minutes: 92, meters: 30_000))
        #expect(p.title == "Ride")
        #expect(p.pace == nil)
        #expect(p.duration == "1 h 32 min")
    }

    @Test func unknownTypesFallBackToWorkout() {
        #expect(ActivityPresentation(activity(type: "kitesurf", minutes: 30, meters: nil)).title == "Workout")
    }

    @Test func elevationText() {
        #expect(ActivityPresentation.elevationText(ascent: nil, descent: nil) == nil)
        #expect(ActivityPresentation.elevationText(ascent: 10, descent: 250.4) == "↑ 10 m · ↓ 250 m")
    }

    @Test func showsTheOverride() {
        let a = activity(type: "run", minutes: 30, meters: 5_000)
        a.setIntensityOverride(.hard)
        #expect(ActivityPresentation(a).intensity == "Hard")
    }

    @Test func decodesActivities7dInTheTrainingState() throws {
        let json = TrainingStateTests.json.replacingOccurrences(
            of: #""activities_7d": null"#,
            with: #""activities_7d": {"run_km": 15, "run_min": 80, "last_hard_run_at": "2026-09-28T08:00:00.000Z"}"#
        )
        let state = try TrainingState.decode(Data(json.utf8))
        let summary = try #require(state.activities7d)
        #expect(summary.runKm == 15)
        #expect(summary.runMin == 80)
        #expect(summary.lastHardRunAt == ISO8601.date(from: "2026-09-28T08:00:00.000Z"))
        let none = try TrainingState.decode(Data(json.replacingOccurrences(of: #""2026-09-28T08:00:00.000Z""#, with: "null").utf8))
        #expect(none.activities7d?.lastHardRunAt == nil)
    }
}
