import SwiftUI
import Testing
@testable import Eddy

/// The shared rows (Core/Design/EddyRows.swift): a card's rows are padded and divided like a List card group's.
@MainActor
struct EddyRowsTests {
    private static let rowHeight: CGFloat = 20

    private func stack(rows count: Int) -> some View {
        EddyRowStack(Array(0..<count), id: \.self) { _ in
            Color.clear.frame(height: Self.rowHeight)
        }
    }

    private func height(_ view: some View) -> CGFloat {
        LargeTextLayoutTests.size(view, width: 335).height
    }

    @Test func oneRowHasItsPaddingAndNoSeparator() {
        #expect(height(stack(rows: 1)) == Self.rowHeight + 2 * EddyLayout.rowPad)
    }

    /// Separators between rows only: none above the first or under the last (the card's edges close it).
    @Test func separatorsSitOnlyBetweenRows() {
        let rows = 3 * (Self.rowHeight + 2 * EddyLayout.rowPad)
        let total = height(stack(rows: 3))
        #expect(total > rows)
        // Two hairlines of at most 1 pt each.
        #expect(total <= rows + 2)
    }

    /// Static rows and a ForEach's rows lay out alike; an absent `if` row leaves no separator behind.
    @Test func staticRowsAndAbsentRows() {
        let showsMiddle = false
        let view = EddyRowStack {
            Color.clear.frame(height: Self.rowHeight)
            if showsMiddle { Color.clear.frame(height: Self.rowHeight) }
            Color.clear.frame(height: Self.rowHeight)
        }
        let rows = 2 * (Self.rowHeight + 2 * EddyLayout.rowPad)
        #expect(height(view) > rows)
        #expect(height(view) <= rows + 1)
    }

    /// A one-line link row in a card is a 44 pt target with the stack's padding, not 44 pt plus padding.
    @Test func aLinkRowIsATapTargetTall() {
        #expect(height(EddyRowStack { Button("This week") {}.buttonStyle(.eddyLink()) }) == EddyLayout.minTap)
    }

    @Test func aSelectRowIsATapTargetTall() {
        #expect(height(EddyRowStack { EddySelectRow("Book", isSelected: true) {} }) == EddyLayout.minTap)
    }

    /// Any tappable row (`eddyRowTapArea()`) is a 44 pt target with the stack's padding, however short its content.
    @Test func aTappableRowIsATapTargetTall() {
        #expect(height(EddyRowStack { Color.clear.frame(height: 4).eddyRowTapArea() }) == EddyLayout.minTap)
    }
}
