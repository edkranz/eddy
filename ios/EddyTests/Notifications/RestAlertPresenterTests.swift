import Foundation
import Testing
import UserNotifications
@testable import Eddy

/// The rest-over notification (spec §8.3) against a fake center.
@MainActor
@Suite struct RestAlertPresenterTests {
    func presenter(_ center: FakeGTGCenter, lead: Int = 0) -> SystemRestAlertPresenter {
        SystemRestAlertPresenter(center: center, config: { RestAlertConfig(leadSeconds: lead) })
    }

    func interval(_ center: FakeGTGCenter) -> TimeInterval? {
        (center.pending.first { $0.identifier == SystemRestAlertPresenter.notificationId }?.trigger as? UNTimeIntervalNotificationTrigger)?
            .timeInterval
    }

    /// A Live Activity button awaits `settle()` before its intent returns, so the alert is pending by then.
    @Test func showIsPendingOnceSettled() async {
        let center = FakeGTGCenter()
        center.yieldOnAdd = true
        let presenter = presenter(center)
        presenter.show(endsAt: .now.addingTimeInterval(90), workoutName: "Push", detail: "Next: Bench")
        await presenter.settle()
        #expect(center.pending.map(\.identifier) == [SystemRestAlertPresenter.notificationId])
    }

    /// Show then skip: the earlier show's add can't land after the cancel.
    @Test func aCancelIsNeverOvertakenByAnEarlierShow() async {
        let center = FakeGTGCenter()
        center.yieldOnAdd = true
        let presenter = presenter(center)
        presenter.show(endsAt: .now.addingTimeInterval(90), workoutName: "Push", detail: "")
        presenter.cancel()
        await presenter.settle()
        #expect(center.pending.isEmpty)
    }

    /// Finding: a rest shorter than the lead (or within 0.5 s of it) got no alert at all.
    @Test func aRestShorterThanTheLeadStillAlerts() async {
        #expect(SystemRestAlertPresenter.fireInterval(remaining: 90, leadSeconds: 10) == 80)
        #expect(SystemRestAlertPresenter.fireInterval(remaining: 8, leadSeconds: 10) == 1)
        #expect(SystemRestAlertPresenter.fireInterval(remaining: 10.3, leadSeconds: 10) == 1)
        #expect(SystemRestAlertPresenter.fireInterval(remaining: 0.8, leadSeconds: 0) == nil)

        let center = FakeGTGCenter()
        let presenter = presenter(center, lead: 15)
        presenter.show(endsAt: .now.addingTimeInterval(10), workoutName: "Push", detail: "")
        await presenter.settle()
        #expect(interval(center) == 1)
    }
}
