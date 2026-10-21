import SwiftUI
import Testing
import UIKit
@testable import Eddy

/// A card's title row (`EddyListHeader`): a long status on the right moves under the title instead of squeezing the
/// title into a column (#26 - GTG card gap, "Done for today · 3 of 5 planned" at Dynamic Type XL).
@MainActor
struct EddyListHeaderLayoutTests {
    private static let width: CGFloat = 393
    private static let status = "Done for today · 3 of 5 planned"

    private func header(trailing: String?) -> some View {
        Group {
            if let trailing {
                EddyListHeader("Grease the groove") {
                    Text(trailing).eddyText(.label).foregroundStyle(.ink2).fixedSize()
                }
            } else {
                EddyListHeader("Grease the groove")
            }
        }
    }

    private func height(_ view: some View, _ typeSize: DynamicTypeSize) -> CGFloat {
        LargeTextLayoutTests.size(view, width: Self.width, typeSize: typeSize).height
    }

    private func check(_ typeSize: DynamicTypeSize) {
        let line = height(header(trailing: nil), typeSize)
        let long = height(header(trailing: Self.status), typeSize)
        #expect(line > 0)
        // The title keeps one line and the status sits under it: two label lines and the 4 pt between them.
        #expect(long <= 2 * line + 4, "header is \(long) pt, one line is \(line) pt")
        #expect(long > line, "the status is shown")
    }

    @Test func headerWithLongTrailingStaysUnderTwoLinesAtXL() { check(.xLarge) }

    @Test func headerWithLongTrailingStaysUnderTwoLinesAtXXXL() { check(.xxxLarge) }

    /// A header that already fits on one line stays one line (title and trailing side by side).
    @Test func aShortTrailingStaysOnTheTitleLine() {
        let line = height(header(trailing: nil), .large)
        #expect(height(header(trailing: "Next 29:04"), .large) <= line + 1)
    }
}
