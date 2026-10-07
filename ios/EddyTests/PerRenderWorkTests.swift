import Foundation
import Testing
@testable import Eddy

/// perf: work views repeat on every redraw is done once.
@MainActor
struct PerRenderWorkTests {
    private let warningsJSON = Data(#"[{"code":"overlap","muscle_id":"chest","exercise_id":null,"message":"Chest is still recovering"}]"#.utf8)

    /// Today's plan card and "This week" read a plan's warnings on every redraw: decoded once per JSON.
    @Test func planWarningsDecodeOncePerJSON() {
        let plan = PlannedWorkout(date: "2026-10-07", name: "Push", docData: Data("{}".utf8), engineWarningsData: warningsJSON)
        #expect(plan.warnings.map(\.code) == ["overlap"])
        #expect(plan.warnings.count == 1)
        #expect(plan.warnings.first?.muscleId == "chest")
        #expect(plan.warningsDecodes == 1)

        plan.engineWarningsData = Data("[]".utf8)        // a sync brings new warnings
        #expect(plan.warnings.isEmpty)
        #expect(plan.warningsDecodes == 2)
        plan.engineWarningsData = Data("not json".utf8)
        #expect(plan.warnings.isEmpty)
        #expect(plan.warnings.isEmpty)
        #expect(plan.warningsDecodes == 3)
    }

    /// A view's `@Query` window built in `init` is the same instant all day (it was `now - n`, new every second).
    @Test func queryWindowsAreDayGranular() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let morning = GTGTestSupport.utc("2026-10-06T21:00:00Z")   // 08:00 Sydney
        let evening = GTGTestSupport.utc("2026-10-07T10:00:00Z")   // 21:00 Sydney
        let a = QueryWindow.since(daysBefore: 9, now: morning, calendar: calendar)
        #expect(a == QueryWindow.since(daysBefore: 9, now: evening, calendar: calendar))
        #expect(a == GTGTestSupport.utc("2026-09-27T14:00:00Z"))      // 28 Sep 00:00 Sydney
        #expect(evening.timeIntervalSince(QueryWindow.since(daysBefore: 2, now: evening, calendar: calendar)) >= 36 * 3600)
    }

    /// The protein totals keep their day boundaries with one calendar per summary.
    @Test func proteinDaysFollowTheTimeZone() {
        let tz = TimeZone(identifier: "Australia/Sydney")!
        let now = GTGTestSupport.utc("2026-10-07T01:00:00Z")          // 12:00 Sydney, 7 Oct
        let entries = [
            ProteinEntry(at: GTGTestSupport.utc("2026-10-06T13:30:00Z"), proteinG: 40),   // 00:30 7 Oct: today
            ProteinEntry(at: GTGTestSupport.utc("2026-10-06T12:30:00Z"), proteinG: 30),   // 23:30 6 Oct: yesterday
            ProteinEntry(at: GTGTestSupport.utc("2026-10-05T02:00:00Z"), proteinG: 50),   // 5 Oct
        ]
        let summary = ProteinMath.summary(entries: entries, now: now, timeZone: tz, gPerKg: 1.6, bodyweightKg: 80)
        #expect(summary.todayG == 40)
        #expect(summary.avg7dG == 40)
        #expect(ProteinMath.lastDays(3, entries: entries, now: now, timeZone: tz).map(\.totalG) == [50, 30, 40])
    }
}
