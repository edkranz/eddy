import SwiftUI
import UIKit

/// Whether the live workout keeps the screen on: while a rest (running or paused) or a hold is active, so the
/// countdown stays visible without touching the phone.
enum ScreenAwake {
    static func shouldStayAwake(rest: RestTimerState, hold: HoldTimerState, now: Date) -> Bool {
        rest.isActive(at: now) || hold.isActive
    }

    /// When a running rest ends on its own, so the decision is re-made then. Nil when nothing expires by itself.
    static func recheckDate(rest: RestTimerState, hold: HoldTimerState, now: Date) -> Date? {
        guard !hold.isActive, !rest.isPaused, rest.isRunning(at: now) else { return nil }
        return now.addingTimeInterval(rest.remaining(at: now))
    }
}

private struct KeepsScreenAwake: ViewModifier {
    let rest: RestTimerState
    let hold: HoldTimerState

    func body(content: Content) -> some View {
        content
            .task(id: Key(rest: rest, hold: hold)) {
                let now = Date.now
                UIApplication.shared.isIdleTimerDisabled = ScreenAwake.shouldStayAwake(rest: rest, hold: hold, now: now)
                guard let end = ScreenAwake.recheckDate(rest: rest, hold: hold, now: now) else { return }
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 0.1))
                guard !Task.isCancelled else { return }
                UIApplication.shared.isIdleTimerDisabled = ScreenAwake.shouldStayAwake(rest: rest, hold: hold, now: .now)
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private struct Key: Equatable {
        let rest: RestTimerState
        let hold: HoldTimerState
    }
}

extension View {
    /// Keeps the screen on while `rest` or `hold` is active; auto-lock returns when they end or the view goes away.
    func keepsScreenAwake(rest: RestTimerState, hold: HoldTimerState) -> some View {
        modifier(KeepsScreenAwake(rest: rest, hold: hold))
    }
}
