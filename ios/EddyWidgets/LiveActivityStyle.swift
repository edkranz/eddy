import SwiftUI
import WidgetKit

/// The Live Activities' monochrome pieces: a small monospaced eyebrow, the inverse tick block (the one primary
/// action), and fine-line outlined blocks for the secondary actions. Primary-coloured, so a light lock screen gets a
/// black block and the Dynamic Island a white one.
struct ActivityEyebrow: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption2.monospaced().weight(.semibold))
            .tracking(1)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// The tick: a check in an inverse block, with an optional caption ("+5"). `filled: false` draws the outline only
/// (the finished workout's static check).
struct TickBlock: View {
    var side: CGFloat = 60
    var caption: String?
    var filled = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(spacing: 1) {
            Image(systemName: "checkmark")
                .font(.system(size: side * 0.36, weight: .bold))
            if let caption {
                Text(caption).font(.system(size: max(10, side * 0.2), weight: .semibold, design: .monospaced)).lineLimit(1)
            }
        }
        .frame(width: side, height: side)
        .foregroundStyle(filled ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
        .background {
            if filled {
                shape.fill(.primary)
            } else {
                shape.strokeBorder(.primary, lineWidth: 1)
            }
        }
        .contentShape(shape)
    }
}

/// A secondary action: a fine-line outlined block with an icon or short text.
struct OutlineBlock<Content: View>: View {
    var height: CGFloat = 36
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.caption.monospaced().weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: height, minHeight: height)
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.secondary, lineWidth: 1)
            }
            .contentShape(Rectangle())
    }
}
