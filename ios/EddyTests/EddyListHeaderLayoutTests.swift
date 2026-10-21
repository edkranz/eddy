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

    // MARK: The real card

    /// The GTG card's section as `GTGTodayCard` builds it with two programs: `EddySection` (12 pt card margin and 12 pt
    /// padding, so the title row is 345 pt wide on a 393 pt screen), its status in the trailing slot. `fixed`: the status
    /// as the card first drew it (`.lineLimit(1).fixedSize()`), the shape that squeezed the title.
    private func gtgSection(_ status: String?, fixed: Bool = true) -> some View {
        EddySection("Grease the groove", content: {
            Text("Pullups")
            Text("Dips")
        }, trailing: {
            if let status {
                if fixed {
                    Text(status).eddyText(.label).foregroundStyle(.ink2).lineLimit(1).fixedSize()
                } else {
                    Text(status).eddyText(.label).foregroundStyle(.ink2)
                }
            }
        })
    }

    /// How much taller the card gets with the status than without it, against one label line (`line`).
    private func statusHeight(fixed: Bool, _ typeSize: DynamicTypeSize) -> (added: CGFloat, line: CGFloat) {
        let line = height(header(trailing: nil), typeSize)
        let without = height(gtgSection(nil, fixed: fixed), typeSize)
        let with = height(gtgSection(Self.status, fixed: fixed), typeSize)
        return (with - without, line)
    }

    /// Two programs and "Done for today · 3 of 5 planned": the title stays one line and the status adds at most one
    /// more, with the 4 pt between.
    @Test(arguments: [DynamicTypeSize.xLarge, .xxxLarge])
    func theGTGCardSectionKeepsItsHeaderUnderTwoLines(typeSize: DynamicTypeSize) {
        let (added, line) = statusHeight(fixed: true, typeSize)
        #expect(added > 0, "the status is shown")
        #expect(added <= line + 4.5, "the status adds \(added) pt, one label line is \(line) pt")
    }

    /// A status that may wrap (no fixed size) sits under the title as well, and at XL it is still one line.
    @Test func aWrappingStatusSitsUnderTheTitleAtXL() {
        let (added, line) = statusHeight(fixed: false, .xLarge)
        #expect(added > 0)
        #expect(added <= line + 4.5, "the status adds \(added) pt, one label line is \(line) pt")
    }

    /// The card as shipped (the status can wrap; no fixed size), with several programs' long status: the title keeps
    /// one line and the status sits below it: it adds at least a line and the 4 pt between (not beside the title), and
    /// at most two lines (a wrapped status), never a squeezed title column.
    @Test(arguments: [DynamicTypeSize.xLarge, .xxxLarge])
    func theShippedGTGHeaderKeepsTheTitleOnOneLineWithTheStatusBelow(typeSize: DynamicTypeSize) {
        let (added, line) = statusHeight(fixed: false, typeSize)
        #expect(added >= line + 4 - 0.5, "the status adds \(added) pt: it is beside the title, not below it")
        #expect(added <= 2 * line + 4.5, "the status adds \(added) pt, one label line is \(line) pt")
    }
}
