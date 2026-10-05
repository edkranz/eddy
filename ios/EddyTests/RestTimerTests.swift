import Foundation
import SwiftData
import Testing
@testable import Eddy

struct RestTimerStateTests {
    @Test func countsDown() {
        var s = RestTimerState.idle
        s.start(seconds: 90, now: t0)
        #expect(s.isRunning(at: t0.addingTimeInterval(89)))
        #expect(s.remaining(at: t0.addingTimeInterval(30)) == 60)
        #expect(!s.isRunning(at: t0.addingTimeInterval(90)))
        #expect(s.remaining(at: t0.addingTimeInterval(200)) == 0)
        #expect(s.progress(at: t0.addingTimeInterval(45)) == 0.5)
    }

    @Test func adjustAndSkip() {
        var s = RestTimerState.idle
        s.start(seconds: 60, now: t0)
        s.adjust(by: 15, now: t0.addingTimeInterval(10))
        #expect(s.remaining(at: t0.addingTimeInterval(10)) == 65)
        s.adjust(by: -100, now: t0.addingTimeInterval(10))
        #expect(s == .idle)
        s.start(seconds: 60, now: t0)
        s.skip()
        #expect(!s.isRunning(at: t0))
    }

    @Test func zeroSecondsMeansNoTimer() {
        var s = RestTimerState.idle
        s.start(seconds: 0, now: t0)
        #expect(s == .idle)
    }
}

@MainActor
final class RecordingPresenter: RestAlertPresenting {
    var events: [String] = []
    func show(endsAt: Date, workoutName: String, detail: String) { events.append("show \(Int(endsAt.timeIntervalSince(t0))) \(detail)") }
    func cancel() { events.append("cancel") }
}

@MainActor
struct RestTimerControllerTests {
    @Test func drivesLiveActivityAndNotification() {
        let presenter = RecordingPresenter()
        var now = t0
        let timer = RestTimerController(presenter: presenter, clock: { now })
        timer.start(seconds: 90, detail: "Bench · set 1 of 3")
        now = t0.addingTimeInterval(10)
        timer.adjust(by: 30)
        timer.skip()
        #expect(presenter.events == ["show 90 Bench · set 1 of 3", "show 120 Bench · set 1 of 3", "cancel"])
        #expect(!timer.isRunning)
    }

    @Test func alertsOnceWhenTheRestEnds() {
        let presenter = RecordingPresenter()
        let alert = RecordingEndAlert()
        var now = t0
        let timer = RestTimerController(presenter: presenter, endAlert: alert, clock: { now })
        timer.start(seconds: 60, detail: "Bench")
        now = t0.addingTimeInterval(59)
        timer.checkEnded()
        #expect(alert.count == 0)
        now = t0.addingTimeInterval(60.2)
        timer.checkEnded()
        timer.checkEnded()
        #expect(alert.count == 1)
        #expect(!timer.isRunning)
        #expect(presenter.events.last == "cancel")   // the Live Activity ends with the rest
    }

    @Test func skippedOrLongOverdueRestsDoNotAlert() {
        let alert = RecordingEndAlert()
        var now = t0
        let timer = RestTimerController(presenter: RecordingPresenter(), endAlert: alert, clock: { now })
        timer.start(seconds: 60, detail: "")
        timer.skip()
        now = t0.addingTimeInterval(61)
        timer.checkEnded()
        #expect(alert.count == 0)
        // Back from the background long after the end: the notification already played, so no late beep.
        timer.start(seconds: 60, detail: "")
        now = now.addingTimeInterval(300)
        timer.checkEnded()
        #expect(alert.count == 0)
    }

    @Test func restNotificationIsSilentInTheForegroundBecauseTheAppAlerts() {
        #expect(GTGNotificationDelegate.foregroundOptions(identifier: SystemRestAlertPresenter.notificationId,
                                                          category: "") == [])
        #expect(GTGNotificationDelegate.foregroundOptions(identifier: "gtg.1", category: GTGNotificationContent.categoryID)
                == [.banner, .list, .sound])
    }
}

@MainActor
final class RecordingEndAlert: RestEndAlerting {
    var count = 0
    func restEnded() { count += 1 }
}
