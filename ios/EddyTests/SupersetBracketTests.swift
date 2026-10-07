import SwiftUI
import Testing
@testable import Eddy

/// The superset bracket stays visible on the current set's inverse row.
@MainActor
struct SupersetBracketTests {
    @Test func bracketIsInkOnPaperAndPaperOnInk() {
        for palette in [EddyPalette.book, .light, .dark] {
            #expect(SupersetRowBackground.bracket(palette, onInverse: false) == palette.ink)
            #expect(SupersetRowBackground.bracket(palette, onInverse: true) == palette.inverseFg)
        }
    }
}
