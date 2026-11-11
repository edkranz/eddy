import Foundation
import Testing
@testable import Eddy

struct ScreenAwakeTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func idleAllowsAutoLock() {
        #expect(!ScreenAwake.shouldStayAwake(rest: .idle, hold: .idle, now: t0))
        #expect(ScreenAwake.recheckDate(rest: .idle, hold: .idle, now: t0) == nil)
    }

    @Test func runningRestKeepsAwakeUntilItEnds() {
        var rest = RestTimerState.idle
        rest.start(seconds: 60, now: t0)
        #expect(ScreenAwake.shouldStayAwake(rest: rest, hold: .idle, now: t0.addingTimeInterval(59)))
        #expect(!ScreenAwake.shouldStayAwake(rest: rest, hold: .idle, now: t0.addingTimeInterval(60)))
        #expect(ScreenAwake.recheckDate(rest: rest, hold: .idle, now: t0) == t0.addingTimeInterval(60))
    }

    @Test func pausedRestKeepsAwakeWithNoRecheck() {
        var rest = RestTimerState.idle
        rest.start(seconds: 60, now: t0)
        rest.pause(now: t0.addingTimeInterval(10))
        #expect(ScreenAwake.shouldStayAwake(rest: rest, hold: .idle, now: t0.addingTimeInterval(500)))
        #expect(ScreenAwake.recheckDate(rest: rest, hold: .idle, now: t0.addingTimeInterval(500)) == nil)
    }

    @Test func activeHoldKeepsAwake() {
        var hold = HoldTimerState.idle
        hold.start([HoldSegment(setId: UUID(), side: nil, targetSeconds: 30)], now: t0)
        #expect(ScreenAwake.shouldStayAwake(rest: .idle, hold: hold, now: t0.addingTimeInterval(5)))
    }
}
