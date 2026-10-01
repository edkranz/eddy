import Foundation
import Testing
@testable import Eddy

struct PhotoSelectionTests {
    let a = UUID(), b = UUID(), c = UUID()

    @Test func keepsAtMostTwoAndDropsTheOldestPick() {
        var selection: [UUID] = []
        selection = PhotoSelection.toggle(a, in: selection)
        selection = PhotoSelection.toggle(b, in: selection)
        #expect(selection == [a, b])
        selection = PhotoSelection.toggle(c, in: selection)
        #expect(selection == [b, c])
        selection = PhotoSelection.toggle(b, in: selection)
        #expect(selection == [c])
    }

    private struct Item { let id: UUID; let at: Date }

    @Test func ordersOlderFirst() {
        let early = Date(timeIntervalSince1970: 1), late = Date(timeIntervalSince1970: 2)
        let (older, newer) = PhotoSelection.ordered(Item(id: a, at: late), Item(id: b, at: early), by: \.at)
        #expect(older.id == b && newer.id == a)
    }

    @Test func posesMatchTheServerEnum() {
        #expect(PhotoPose.allCases.map(\.rawValue) == ["front", "side", "back", "other"])
    }
}
