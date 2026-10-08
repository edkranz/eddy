import SwiftUI

// Ledger depth (docs/superpowers/specs/2026-10-06-redesign-design.md §14): the paper sits one step deeper, sections are
// lighter cards with a 1 pt edge, a 1 pt print edge and one soft shadow, and everything pressable is a "key" with a
// hard offset print shadow. Shared with the widget extension, so only API both have.

/// Corner radii: pieces of card, cut almost square. Every card, card group and key takes its corners from here.
enum EddyRadius {
    /// Cards, tiles and List card groups.
    static let card: CGFloat = 2
    /// Keys: buttons, chips, checkboxes, top-bar keys. As square as the card: the border and the hard offset shadow
    /// make a key a key.
    static let key: CGFloat = 2
    /// Status tags and the active tab.
    static let tag: CGFloat = 1
    /// The floating rest card and the PR toast.
    static let floating: CGFloat = 3
}

/// Which part of a card a view draws: a whole card, or one piece of a card drawn across List rows (the top piece
/// closes the top, middle pieces only have sides, the bottom piece closes the bottom and prints under it).
enum EddyCardPosition: Sendable {
    case single, top, middle, bottom

    var closesTop: Bool { self == .single || self == .top }
    var closesBottom: Bool { self == .single || self == .bottom }
}

/// The square-ish shapes, for views outside the design layer (the design check keeps radii in here).
enum EddyShape {
    static let card = RoundedRectangle(cornerRadius: EddyRadius.card, style: .continuous)
    static let key = RoundedRectangle(cornerRadius: EddyRadius.key, style: .continuous)
    static let tag = RoundedRectangle(cornerRadius: EddyRadius.tag, style: .continuous)

    /// A card's outline, or a piece of it: rounded only at the ends the piece closes.
    static func cardPiece(_ position: EddyCardPosition, radius: CGFloat = EddyRadius.card) -> UnevenRoundedRectangle {
        let top = position.closesTop ? radius : 0
        let bottom = position.closesBottom ? radius : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom,
                                      topTrailingRadius: top, style: .continuous)
    }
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
    /// How much narrower a note under a card (`EddyNoteSurface`) is than the card, on each side.
    static let noteInset: CGFloat = 6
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
///
/// The one card surface: Today's cards and tiles draw it whole (`.single`); List card groups draw it in pieces, one
/// per row (`EddyCardPiece`), so both have the same fill, edges, print, radius and shadow.
struct EddyCardSurface: View {
    var position: EddyCardPosition = .single
    var radius: CGFloat = EddyRadius.card
    var raised = true
    /// Floats over the page (the live workout's PR toast): the floating card's stronger shadow instead of the card's.
    var floating = false
    /// Overrides the `card` fill.
    var fill: Color?
    var edge: Color?
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let shape = EddyShape.cardPiece(position, radius: radius)
        ZStack {
            if position == .single {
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
            } else if position == .bottom {
                // A piece is one row and can't cast the whole card's shadow: the bottom piece prints the edge and
                // lays the shadow's visible part under the card, outside the row (nothing else draws there).
                shape.fill(palette.cardPrint).offset(y: 1)
                if raised {
                    LinearGradient(colors: [palette.cardShadow, palette.cardShadow.opacity(0)], startPoint: .top,
                                   endPoint: .bottom)
                        .frame(height: EddyDepthMetrics.shadowRadius)
                        .padding(.horizontal, radius)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .offset(y: EddyDepthMetrics.shadowRadius + 1)
                }
            }
            shape.fill(fill ?? palette.card)
            if position == .single {
                shape.strokeBorder(edge ?? palette.cardEdge, lineWidth: 1)
            } else {
                // A full outline stretched past the open ends and clipped, so only the closed sides show.
                Color.clear
                    .overlay {
                        shape.strokeBorder(edge ?? palette.cardEdge, lineWidth: 1)
                            .padding(.top, position.closesTop ? 0 : -2)
                            .padding(.bottom, position.closesBottom ? 0 : -2)
                    }
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// A note tucked under a card (a List card group's footer, e.g. what "Pause until tomorrow" does): half a card's lift,
/// so it reads as part of the card above but lower than it. The card fill at half strength on the paper (between the
/// two in every theme), the card's edge on its sides and bottom, no print and no shadow; it is `noteInset` narrower
/// than the card on each side and its top runs under the card's bottom, which overhangs it and casts its shadow on it.
struct EddyNoteSurface: View {
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        let shape = EddyShape.cardPiece(.bottom)
        ZStack {
            shape.fill(palette.card.opacity(0.5))
            // The outline stretched past the open top and clipped, so only the sides and bottom show.
            Color.clear
                .overlay { shape.strokeBorder(palette.cardEdge, lineWidth: 1).padding(.top, -2) }
                .clipped()
        }
        .padding(.horizontal, EddyDepthMetrics.noteInset)
        .accessibilityHidden(true)
    }
}

/// A card drawn across List rows, one piece per row (List card groups, the live workout's exercise cards): the card
/// surface's piece, with clear space above a top piece, an optional superset rule and an optional inset block. Rows
/// sit in the list's card column (`eddyCardColumn`), so a piece fills its row.
struct EddyCardPiece: View {
    var position: EddyCardPosition
    /// Clear space above the card (top and single pieces): the gap to the card before.
    var gapAbove: CGFloat = 0
    /// The superset's 3 pt ink rule down the leading edge.
    var accent = false
    /// Paints an inset block (the current set's inverse row).
    var fill: Color?
    /// Overrides the whole piece's `card` fill (the current skill step).
    var face: Color?
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            if position.closesTop && gapAbove > 0 { Color.clear.frame(height: gapAbove) }
            ZStack {
                EddyCardSurface(position: position, fill: face)
                if let fill {
                    EddyShape.key.fill(fill).padding(.horizontal, 4).padding(.vertical, 1)
                }
                if accent {
                    palette.ink.frame(width: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .clipShape(EddyShape.cardPiece(position))
                }
            }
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

/// The floating rest card's sheet: an inverse (ink) card with the floating radius, a 2 pt print edge and a stronger shadow.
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
