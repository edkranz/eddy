import SwiftUI

/// A timed set's running hold, as an inverse block on the exercise's card under the set (Grey Ledger §7.10's rest card,
/// set into the card): "Hold · left", the `timer` with its target, a thin progress bar, then [STOP]. Before the first
/// side it says "Get ready" and counts the countdown down, and between the sides of a single-side hold "Switch sides"
/// and the switch, each with [START NOW]. × drops the hold without logging it.
///
/// Like the rest card the clock and the bar are drawn by the system from the hold's dates (`Text(timerInterval:)`,
/// `ProgressView(timerInterval:)`); the body runs when the hold starts, switches, stops or ends.
struct HoldTimerPanel: View {
    let timer: HoldTimerController
    /// The exercise is in a superset: the panel's piece of the card sits on the superset's tray too.
    var onTray = false
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let now = Date.now   // one read: two could straddle a clock step and make an invalid range (a trap)
        if let phase = timer.state.phase { panel(phase, now: now) }
    }

    private func panel(_ phase: HoldTimerState.Phase, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(Self.title(phase)).eddyText(.label).lineLimit(1)
                Spacer(minLength: 0)
                Button { timer.cancel() } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.eddy(.secondary, size: .small))
                .accessibilityLabel("Cancel hold")
                .accessibilityIdentifier("cancelHold")
            }
            clock(phase, now: now)
            switch phase {
            case .holding:
                EddyButton("Stop") { timer.stop() }
                    .accessibilityIdentifier("stopHold")
            case .countdown:
                HStack(spacing: 8) {
                    Button("−5 s") { timer.adjustCountdown(by: -HoldTimerState.countdownStep) }
                        .buttonStyle(.eddy(.secondary, size: .small))
                        .accessibilityLabel("Shorten countdown by 5 seconds")
                        .accessibilityIdentifier("holdCountdownLess")
                    Button("+5 s") { timer.adjustCountdown(by: HoldTimerState.countdownStep) }
                        .buttonStyle(.eddy(.secondary, size: .small))
                        .accessibilityLabel("Lengthen countdown by 5 seconds")
                        .accessibilityIdentifier("holdCountdownMore")
                }
                EddyButton("Start now") { timer.startNext() }
                    .accessibilityIdentifier("startHoldNow")
            case .switching:
                EddyButton("Start now") { timer.startNext() }
                    .accessibilityIdentifier("startNextSide")
            }
        }
        .foregroundStyle(palette.inverseFg)
        .environment(\.eddyOnInverse, true)
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .listRowBackground(EddyCardPiece(position: .middle, tray: onTray ? .middle : nil, fill: palette.inverseBg))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("holdTimer")
    }

    /// The countdown (or, without a target, the time so far) and its bar.
    @ViewBuilder
    private func clock(_ phase: HoldTimerState.Phase, now: Date) -> some View {
        switch phase {
        case .holding(let segment, _, let endsAt?):
            countdown(RestTimerBar.Clock(end: endsAt, total: segment.targetSeconds ?? 0, now: now),
                      total: segment.targetSeconds)
        case .holding(_, let startedAt, nil):
            let up = Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
            Text("0\(up)")
                .eddyText(.timer)
                .monospacedDigit()
                .accessibilityLabel("Hold time")
                .accessibilityValue(up)
                .accessibilityIdentifier("holdElapsed")
        case .countdown(_, let endsAt, let seconds):
            countdown(RestTimerBar.Clock(end: endsAt, total: seconds, now: now), total: nil)
        case .switching(_, let endsAt):
            countdown(RestTimerBar.Clock(end: endsAt, total: HoldTimerState.switchSeconds, now: now), total: nil)
        }
    }

    private func countdown(_ clock: RestTimerBar.Clock, total: TimeInterval?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                clock.countdown
                    .eddyText(.timer)
                    .monospacedDigit()
                    .accessibilityLabel("Hold remaining")
                    .accessibilityValue(clock.countdown)
                    .accessibilityIdentifier("holdRemaining")
                if let total {
                    Text("/ " + TimeText.paddedClock(total, rounding: .up)).eddyText(.caption).foregroundStyle(palette.inverseFg.opacity(0.7))
                }
                Spacer(minLength: 0)
            }
            RestProgressLine(clock: clock)
                .padding(.bottom, 6)
        }
    }

    /// "Get ready", "Get ready · left", "Hold", "Hold · left", "Switch sides · right next".
    static func title(_ phase: HoldTimerState.Phase) -> String {
        switch phase {
        case .countdown(let segment, _, _):
            return segment.side.map { "Get ready · \($0 == .left ? "left" : "right")" } ?? "Get ready"
        case .holding(let segment, _, _):
            return segment.side.map { "Hold · \($0 == .left ? "left" : "right")" } ?? "Hold"
        case .switching(let segment, _):
            return "Switch sides" + (segment.side.map { " · \($0 == .left ? "left" : "right") next" } ?? "")
        }
    }
}
