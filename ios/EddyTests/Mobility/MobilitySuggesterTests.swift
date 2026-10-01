import Foundation
import Testing
@testable import Eddy

@Suite struct MobilitySuggesterTests {
    let templates = RoutineTemplateCatalog.loadBundled()

    @Test func noGoalMusclesOrAllOnTargetMeansNoCard() {
        #expect(MobilitySuggester.suggest(stretchMinutes: [:], templates: templates) == nil)
        #expect(MobilitySuggester.suggest(stretchMinutes: ["hamstrings": 10, "adductors": 12.5], templates: templates) == nil)
    }

    @Test func picksTheTemplateThatCoversTheMostMissingMinutes() {
        let s = MobilitySuggester.suggest(stretchMinutes: ["hamstrings": 2, "adductors": 0, "abductors": 5], templates: templates)
        #expect(s?.templateId == "hips-hamstrings-splits-prep")
        #expect(s?.deficits.map(\.muscleId) == ["adductors", "hamstrings", "abductors"])
    }

    @Test func hipDeficitsPreferTheHipOpenerOnATie() {
        let s = MobilitySuggester.suggest(stretchMinutes: ["adductors": 4, "abductors": 0, "glutes": 6], templates: templates)
        #expect(s?.templateId == "hip-opener-10-min")
    }

    @Test func upperBodyDeficitPicksShouldersAndTSpine() {
        let s = MobilitySuggester.suggest(stretchMinutes: ["chest": 3, "lats": 9], templates: templates)
        #expect(s?.templateId == "shoulders-t-spine")
    }

    @Test func tiesGoToCatalogOrder() {
        #expect(MobilitySuggester.suggest(stretchMinutes: ["hamstrings": 0], templates: templates)?.templateId == "morning-10-min-mobility")
    }

    @Test func deficitNoTemplateCoversGivesNoCard() {
        #expect(MobilitySuggester.suggest(stretchMinutes: ["neck": 0], templates: templates) == nil)
    }

    @Test func dayKeyUsesTheLocalCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let lateUTC = ISO8601DateFormatter().date(from: "2026-09-30T20:00:00Z")!
        #expect(MobilitySuggester.dayKey(lateUTC, calendar: calendar) == "2026-10-01")
    }
}
