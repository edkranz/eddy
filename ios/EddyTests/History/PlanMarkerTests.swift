import Foundation
import Testing
@testable import Eddy

/// The History calendar's and "This week"'s run (●) and rest (–) markers (rest-and-run spec §5).
@MainActor
struct PlanMarkerTests {
    let calendar = EddyCalendar.calendar(timeZoneId: "Australia/Sydney")
    /// Some instant in October 2026.
    let october = GTGTestSupport.utc("2026-10-15T02:00:00Z")

    @Test func runsAndRestDaysAreMarkedForTheShownMonth() {
        let markers = HistoryIndex.planMarkers([
            ("2026-10-05", .run, .planned),
            ("2026-10-06", .run, .done),        // matched or marked done
            ("2026-10-07", .rest, .planned),
            ("2026-10-08", .run, .skipped),     // skipped: nothing
            ("2026-10-09", .strength, .done),   // strength shows as a logged workout instead
            ("2026-11-02", .run, .planned),     // another month
            ("2026-10-10", nil, .planned),      // an unknown kind
        ], month: october, calendar: calendar)
        #expect(markers == [
            "2026-10-05": PlanDayMarker(run: .planned),
            "2026-10-06": PlanDayMarker(run: .done),
            "2026-10-07": PlanDayMarker(rest: true),
        ])
        #expect(markers["2026-10-06"]?.spoken == ["Run done"])
        #expect(markers["2026-10-07"]?.spoken == ["Rest day"])
    }

    @Test func aDayWithADoneRunAmongSeveralShowsItDone() {
        let markers = HistoryIndex.planMarkers([("2026-10-05", .run, .done), ("2026-10-05", .run, .planned)],
                                               month: october, calendar: calendar)
        #expect(markers["2026-10-05"]?.run == .done)
    }

    @Test func thisWeekTitlesAndGlyphs() {
        #expect(PlanKindMarker.glyph(.run) == "●")
        #expect(PlanKindMarker.glyph(.rest) == "–")
        #expect(PlanKindMarker.glyph(.strength) == nil)
        let run = PlannedWorkout(date: "2026-10-05", name: "Claude's name", docData: Data(#"{"type":"tempo"}"#.utf8), kind: .run)
        #expect(PlanKindMarker.title(run) == "Tempo run")
        let rest = PlannedWorkout(date: "2026-10-05", name: "Rest", docData: Data("{}".utf8), kind: .rest)
        #expect(PlanKindMarker.title(rest) == "Rest")
        let push = PlannedWorkout(date: "2026-10-05", name: "Push A", docData: Data("{}".utf8))
        #expect(PlanKindMarker.title(push) == "Push A")
    }
}
