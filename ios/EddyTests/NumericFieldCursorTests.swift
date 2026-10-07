import SwiftUI
import Testing
@testable import Eddy

/// Tapping a number field puts the cursor after what is there, wherever the tap landed, so a digit typed next
/// extends the value ("62.5" → "62.50") instead of landing in the middle ("620.5").
@Suite @MainActor struct NumericFieldCursorTests {
    @Test func focusPutsTheCursorAfterTheLastCharacter() {
        for text in ["", "8", "62.5", "102,5"] {
            let selection = NumericField.cursorAtEnd(of: text)
            guard case .selection(let range) = selection.indices else {
                Issue.record("\(text): not a single range")
                continue
            }
            #expect(range.isEmpty, "\(text)")
            #expect(range.lowerBound == text.endIndex, "\(text)")
        }
    }
}
