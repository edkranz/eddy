import SwiftUI

// Ledger depth (docs/superpowers/specs/2026-10-06-redesign-design.md §14): the paper sits one step deeper, sections are
// lighter cards with a 1 pt edge, a 1 pt print edge and one soft shadow, and everything pressable is a "key" with a
// hard offset print shadow. Shared with the widget extension, so only API both have.

/// Corner radii: the ledger stays square-ish.
enum EddyRadius {
    /// Cards and tiles.
    static let card: CGFloat = 4
    /// Keys: buttons, chips, checkboxes.
    static let key: CGFloat = 3
    /// Status tags and the active tab.
    static let tag: CGFloat = 2
    /// The floating rest card.
    static let floating: CGFloat = 6
}

/// The square-ish shapes, for views outside the design layer (the design check keeps radii in here).
enum EddyShape {
    static let card = RoundedRectangle(cornerRadius: EddyRadius.card, style: .continuous)
    static let key = RoundedRectangle(cornerRadius: EddyRadius.key, style: .continuous)
    static let tag = RoundedRectangle(cornerRadius: EddyRadius.tag, style: .continuous)
}

/// Offsets and shadows. All static: no shadow animates, none is stacked on another.
enum EddyDepthMetrics {
    /// A key's hard offset shadow (buttons, the checkbox, top-bar keys).
    static let keyOffset: CGFloat = 2
    /// A chip's (lighter) offset shadow.
    static let chipOffset: CGFloat = 1.5
    /// The card's soft drop shadow.
    static let shadowRadius: CGFloat = 5
    static let shadowY: CGFloat = 3
    /// The floating rest card's stronger shadow.
    static let floatingRadius: CGFloat = 12
    static let floatingY: CGFloat = 8
    /// A key's border.
    static let keyBorder: CGFloat = 1.5
}

/// How a key reacts to a press: the face drops onto its shadow (the shadow collapses). Under Reduce Motion nothing
/// moves; the face darkens instead (`EddyKeyColors.pressedFace`).
enum EddyKeyPress {
    /// How far the face (and its label) moves right and down.
    static func faceOffset(isPressed: Bool, depth: CGFloat, reduceMotion: Bool) -> CGFloat {
        isPressed && !reduceMotion ? depth : 0
    }

    /// The offset shadow's distance, or nil when none is drawn: disabled keys are flat and a pressed key's shadow is
    /// covered by its face.
    static func shadowOffset(isPressed: Bool, depth: CGFloat, reduceMotion: Bool, isEnabled: Bool) -> CGFloat? {
        guard isEnabled, depth > 0 else { return nil }
        return isPressed && !reduceMotion ? nil : depth
    }

    /// Under Reduce Motion a pressed key darkens its face instead of moving.
    static func darkensFace(isPressed: Bool, reduceMotion: Bool) -> Bool {
        isPressed && reduceMotion
    }
}

/// A card's sheet: `card` fill, a 1 pt `cardEdge`, the `cardPrint` edge 1 pt under it and, when raised, one soft drop
/// shadow. Draw it as a background; the shadow is drawn once by the print shape, never by the content.
struct EddyCardSurface: View {
    var radius: CGFloat = EddyRadius.card
    var raised = true
    /// Floats over the page (the live workout's PR toast): the floating card's stronger shadow instead of the card's.
    var floating = false
    /// Overrides the `card` fill.
    var fill: Color?
    var edge: Color?
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if floating {
                shape.fill(palette.cardPrint).offset(y: 1)
                    .shadow(color: palette.floatingShadow, radius: EddyDepthMetrics.floatingRadius, x: 0,
                            y: EddyDepthMetrics.floatingY)
            } else if raised {
                shape.fill(palette.cardPrint).offset(y: 1)
                    .shadow(color: palette.cardShadow, radius: EddyDepthMetrics.shadowRadius, x: 0,
                            y: EddyDepthMetrics.shadowY)
            } else {
                shape.fill(palette.cardPrint).offset(y: 1)
            }
            shape.fill(fill ?? palette.card)
            shape.strokeBorder(edge ?? palette.cardEdge, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// A key's face, border and hard offset shadow, drawn behind its label. The label moves with the face
/// (`EddyKeyPress.faceOffset`).
struct EddyKeySurface: View {
    var face: Color
    var border: Color?
    var borderWidth: CGFloat = EddyDepthMetrics.keyBorder
    /// The offset shadow's colour.
    var shadow: Color?
    /// How far the shadow sits right and down; nil draws none.
    var shadowOffset: CGFloat?
    /// How far the face has moved (pressed).
    var faceOffset: CGFloat = 0
    var dashed = false
    var radius: CGFloat = EddyRadius.key

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if let shadow, let shadowOffset {
                shape.fill(shadow).offset(x: shadowOffset, y: shadowOffset)
            }
            ZStack {
                shape.fill(face)
                if let border {
                    if dashed {
                        shape.strokeBorder(border, style: StrokeStyle(lineWidth: borderWidth, dash: [4, 3]))
                    } else {
                        shape.strokeBorder(border, lineWidth: borderWidth)
                    }
                }
            }
            .offset(x: faceOffset, y: faceOffset)
        }
        .accessibilityHidden(true)
    }
}

/// A bar's sheet (the tab bar): the card fill, its edge on the side facing the screen and a soft shadow cast onto it.
struct EddyBarSurface: View {
    var edge: VerticalEdge = .top
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        palette.card
            .overlay(alignment: edge == .top ? .top : .bottom) { palette.cardEdge.frame(height: 1) }
            .shadow(color: palette.cardShadow, radius: EddyDepthMetrics.shadowRadius, x: 0, y: edge == .top ? -2 : 2)
            .accessibilityHidden(true)
    }
}

/// The floating rest card's sheet: an inverse (ink) card with a 6 pt radius, a 2 pt print edge and a stronger shadow.
struct EddyFloatingSurface: View {
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: EddyRadius.floating, style: .continuous)
        ZStack {
            shape.fill(palette.inverseKeyShadow).offset(y: 2)
                .shadow(color: palette.floatingShadow, radius: EddyDepthMetrics.floatingRadius, x: 0,
                        y: EddyDepthMetrics.floatingY)
            shape.fill(palette.inverseBg)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Content on a card: `cardPad` inside, the card sheet behind.
    func eddyCard(padding: CGFloat = EddyLayout.cardPad, raised: Bool = true) -> some View {
        self.padding(padding)
            .background { EddyCardSurface(raised: raised) }
    }
}
