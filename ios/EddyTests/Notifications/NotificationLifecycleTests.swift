import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct NotificationLifecycleTests {
    /// Finding: the signature hashed the prefs JSON, and `Data`'s hash only reads its length and first 80 bytes, so
    /// a synced change further into the ~600-byte object (e.g. the GTG horizon) never triggered a reschedule.
    @Test func aChangeAnywhereInTheNotificationPrefsChangesTheSignature() {
        let json = #"{"v":1,"enabled":true,"workout_reminders":{"enabled":true,"snooze_min":15},"gtg":{"horizon_h":HH}}"#
        let before = UserSettings(id: UUID())
        before.notifications = Data(json.replacingOccurrences(of: "HH", with: "72").utf8)
        let after = UserSettings(id: before.id)
        after.notifications = Data(json.replacingOccurrences(of: "HH", with: "48").utf8)
        #expect(before.notifications.count == after.notifications.count)
        #expect(before.notifications.prefix(80) == after.notifications.prefix(80))

        #expect(NotificationLifecycleModifier.settingsSignature([before]) != NotificationLifecycleModifier.settingsSignature([after]))
    }

    /// perf LOW: the memo answers what the full signature answers, recomputing only when the raw bytes or zone change.
    @Test func theMemoDetectsEveryChange() {
        let json = #"{"v":1,"enabled":true,"gtg":{"horizon_h":HH}}"#
        let row = UserSettings(id: UUID())
        row.notifications = Data(json.replacingOccurrences(of: "HH", with: "72").utf8)
        let memo = NotificationLifecycleModifier.SettingsSignatureMemo()
        let first = memo.signature([row])
        #expect(first == NotificationLifecycleModifier.settingsSignature([row]))
        #expect(memo.signature([row]) == first)
        row.notifications = Data(json.replacingOccurrences(of: "HH", with: "48").utf8)
        #expect(memo.signature([row]) != first)
        #expect(memo.signature([row]) == NotificationLifecycleModifier.settingsSignature([row]))
        row.timezone = "Europe/London"
        #expect(memo.signature([row]) == NotificationLifecycleModifier.settingsSignature([row]))
    }

    /// #16 - Max test reminders: the Saturday reminder reads plans out to the coming Sunday (up to 8 days), so a coach
    /// plan with a max-test set dated 5 to 8 days ahead must change the signature, or the coverage skip goes stale.
    @Test func aPlanForTheComingWeekendChangesThePlanSignature() {
        let today = "2026-10-21"   // Wednesday: Saturday is 3 days out, the Sunday after it 4. Next Sunday is 7 away.
        let later = PlannedWorkout(date: "2026-10-28", name: "Test", createdBy: "claude", docData: Data())
        let signature = NotificationLifecycleModifier.planSignature(of: [later], today: today)
        #expect(signature.count == 1)
        // The furthest Sunday the reminder can read: 8 days ahead.
        let edge = PlannedWorkout(date: "2026-10-29", name: "Test", createdBy: "claude", docData: Data())
        #expect(NotificationLifecycleModifier.planSignature(of: [edge], today: today).count == 1)
        let beyond = PlannedWorkout(date: "2026-10-30", name: "Test", createdBy: "claude", docData: Data())
        #expect(NotificationLifecycleModifier.planSignature(of: [beyond], today: today).isEmpty)
        // A change to the plan's doc (updatedAt) moves it.
        let before = NotificationLifecycleModifier.planSignature(of: [later], today: today)
        later.updatedAt = later.updatedAt.addingTimeInterval(60)
        #expect(NotificationLifecycleModifier.planSignature(of: [later], today: today) != before)
    }

    /// A max-test set edited in a finished workout, a workout pulled by sync, or an exercise left out of trends moves
    /// the max-test signature.
    @Test func editingAMaxTestSetOrItsExerciseChangesTheMaxTestSignature() {
        let wex = WorkoutExercise(workoutId: UUID(), exerciseId: "squat", sort: 0)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, type: .failure, reps: 3, completedAt: .now)
        set.isMaxTest = true
        let base = NotificationLifecycleModifier.maxTestSignature(sets: [set], excluded: [])
        #expect(NotificationLifecycleModifier.maxTestSignature(sets: [], excluded: []) != base)
        set.completedAt = set.completedAt?.addingTimeInterval(-86_400)
        let moved = NotificationLifecycleModifier.maxTestSignature(sets: [set], excluded: [])
        #expect(moved != base)
        set.updatedAt = set.updatedAt.addingTimeInterval(60)
        #expect(NotificationLifecycleModifier.maxTestSignature(sets: [set], excluded: []) != moved)
        wex.excludeFromTrends = true
        #expect(NotificationLifecycleModifier.maxTestSignature(sets: [set], excluded: [wex])
                != NotificationLifecycleModifier.maxTestSignature(sets: [set], excluded: []))
    }
}
