import SwiftUI

/// A surface that floats above the page (the live workout's PR toast): paper, a 1 pt ink frame, square corners and a
/// soft drop shadow. The one place outside the page's flat ink-on-paper that uses depth; restyle it here.
struct EddyRaisedSurface: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content
            .background(palette.paper)
            .overlay { Rectangle().strokeBorder(palette.ink, lineWidth: EddyStroke.frame) }
            .shadow(color: shadow, radius: 12, x: 0, y: 6)
    }

    /// Ink casts no shadow on dark paper (dark ink is light), so the dark theme uses black.
    private var shadow: Color {
        palette.theme == .dark ? Color.black.opacity(0.55) : palette.ink.opacity(0.22)
    }
}

extension View {
    /// `EddyRaisedSurface`: paper, an ink frame and a drop shadow.
    func eddyRaised() -> some View {
        modifier(EddyRaisedSurface())
    }
}
