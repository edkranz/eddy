import SwiftUI
import WidgetKit

// Grey Ledger for the Live Activities (spec §7.12): JetBrains Mono roles, square ink blocks, no recovery colours.
// The lock screen draws in the paper chosen in the app when the App Group shares it (Book stays warm on a dark lock
// screen); otherwise, and with System, it follows the lock screen's light or dark look. The Dynamic Island is always
// dark, so it uses the Dark tokens.

/// The lock screen presentation: resolves the palette, injects it, and tints the activity's background and system
/// buttons to match.
struct LiveActivityLockScreen<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content

    var body: some View {
        let shared = EddySharedAppearance.read(from: LiveActivityGroupDefaults.shared)
        let palette = EddySharedAppearance.liveActivityPalette(shared: shared, lockScreen: colorScheme)
            .withIncreasedContrast(contrast == .increased)
        content
            .environment(\.eddyPalette, palette)
            .foregroundStyle(palette.ink)
            .tint(palette.ink)
            .font(.eddy(.body))
            // A lock screen Live Activity gets at most 160 pt: past xLarge its lines would be cut off.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            // The activity is a card sheet (Ledger depth): the lighter surface the app's cards use.
            .activityBackgroundTint(palette.card)
            .activitySystemActionForegroundColor(palette.ink)
    }
}

/// The App Group's defaults, looked up once per process: the lookup checks the group container on disk, and the lock
/// screen view ran it on every render. The value read from it stays live.
private enum LiveActivityGroupDefaults {
    nonisolated(unsafe) static let shared = EddySharedAppearance.groupDefaults()   // UserDefaults is thread-safe
}

extension View {
    /// A Dynamic Island region: Dark tokens on the island's black.
    func islandStyle() -> some View {
        environment(\.eddyPalette, .dark)
            .foregroundStyle(EddyPalette.dark.ink)
            .tint(EddyPalette.dark.ink)
            .font(.eddy(.body))
    }
}

/// Secondary text in the Live Activities: the injected palette's `ink2` as a plain `Color`. The widget extension's
/// views are archived and drawn by the system, so they stick to concrete colours rather than the app's environment-
/// resolved `EddyToken` style.
struct ActivitySecondaryStyle: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content.foregroundStyle(palette.ink2)
    }
}

extension View {
    /// `ink2` from the palette the lock screen or island injected.
    func activitySecondary() -> some View {
        modifier(ActivitySecondaryStyle())
    }
}

/// The small uppercase eyebrow in `micro` `ink2`.
struct ActivityEyebrow: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .eddyText(.micro)
            .activitySecondary()
            .lineLimit(1)
    }
}

/// The tick: a check on an inverse key (the one primary action) with its offset print shadow inside the same square,
/// and an optional caption ("+5").
/// `filled: false` is the finished workout's static state: the green checked box (§7.3).
struct TickBlock: View {
    var side: CGFloat = 60
    var caption: String?
    var filled = true
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        if filled {
            VStack(spacing: 2) {
                Image(systemName: "checkmark")
                    .font(.eddyIcon(size: side * 0.34, weight: .bold))
                if let caption {
                    Text(caption).font(.eddyFixed(size: max(10, side * 0.2), weight: .extraBold)).lineLimit(1)
                }
            }
            .frame(width: side - EddyDepthMetrics.keyOffset, height: side - EddyDepthMetrics.keyOffset)
            .foregroundStyle(palette.inverseFg)
            .background {
                EddyKeySurface(face: palette.inverseBg, shadow: palette.keyShadow,
                               shadowOffset: EddyDepthMetrics.keyOffset)
            }
            .padding(.trailing, EddyDepthMetrics.keyOffset)
            .padding(.bottom, EddyDepthMetrics.keyOffset)
            .contentShape(Rectangle())
        } else {
            CheckedBox(side: side * 0.6)
                .frame(width: side, height: side)
        }
    }
}

/// The green checked checkbox: `check` fill with the `checkMark` tick.
struct CheckedBox: View {
    var side: CGFloat = 36
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        ZStack {
            EddyKeySurface(face: palette.check, shadow: palette.checkShadow, shadowOffset: EddyDepthMetrics.keyOffset)
            EddyCheckShape()
                .stroke(palette.checkMark, style: StrokeStyle(lineWidth: max(2.6, side * 0.06), lineCap: .square,
                                                              lineJoin: .miter))
                .padding(side * 0.18)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// A secondary action: a key (`cell` face, ink border, offset print shadow) with an icon or short text.
struct OutlineBlock<Content: View>: View {
    var height: CGFloat = 36
    @ViewBuilder var content: Content
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        content
            .font(.eddy(.button))
            .textCase(.uppercase)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: height, minHeight: height)
            .background {
                EddyKeySurface(face: palette.cell, border: palette.keyEdge, shadow: palette.keyEdge,
                               shadowOffset: EddyDepthMetrics.keyOffset)
            }
            .contentShape(Rectangle())
    }
}

/// The rest countdown's progress: a linear ink bar over a `cell` track (no ring).
struct RestProgressBar: View {
    let range: ClosedRange<Date>
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        ProgressView(timerInterval: range, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .tint(palette.ink)
    }
}
