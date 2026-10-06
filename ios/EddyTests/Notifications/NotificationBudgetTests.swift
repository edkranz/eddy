import Testing
@testable import Eddy

@Suite struct NotificationBudgetTests {
    @Test func remindersComeBeforeHoldNotesAndGTGGetsTheRest() {
        let b = NotificationBudget.allocate(pendingOutsideScheduler: 1, wantedReminders: 4, wantedHoldNotes: 2)
        #expect(b == NotificationBudget(reminders: 4, holdNotes: 2, gtgPrompts: 53))
        #expect(b.reminders + b.holdNotes + b.gtgPrompts + 1 <= NotificationBudget.maxPendingTotal)
    }

    @Test func capsEachCategory() {
        let b = NotificationBudget.allocate(pendingOutsideScheduler: 0, wantedReminders: 20, wantedHoldNotes: 20)
        #expect(b == NotificationBudget(reminders: 6, holdNotes: 3, gtgPrompts: 51))
        #expect(NotificationBudget.allocate(pendingOutsideScheduler: 0, wantedReminders: 0, wantedHoldNotes: 0).gtgPrompts == 56)
    }

    @Test func aFullCenterLeavesNothing() {
        #expect(NotificationBudget.allocate(pendingOutsideScheduler: 58, wantedReminders: 6) ==
                NotificationBudget(reminders: 2, holdNotes: 0, gtgPrompts: 0))
        #expect(NotificationBudget.allocate(pendingOutsideScheduler: 70) == NotificationBudget(reminders: 0, holdNotes: 0, gtgPrompts: 0))
    }

    @Test func guidedCuesAndRestOverCountFirst() {
        // Rest over (1) and 20 guided cues while a guided session plays.
        #expect(NotificationBudget.allocate(pendingOutsideScheduler: 21, wantedReminders: 0, wantedHoldNotes: 0).gtgPrompts == 39)
    }
}
