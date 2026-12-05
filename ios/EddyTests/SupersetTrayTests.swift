import Testing
@testable import Eddy

/// A superset is drawn as one tray holding its exercises' cards (the live workout, the routine editor) or a tray of
/// rows (Today's plan card): which exercises share a tray, which pieces each row draws and the tray's sheet.
struct SupersetTrayTests {
    @Test func neighboursSharingALabelAreOneSegment() {
        #expect(SupersetGrouping.segments([nil, "A", "A", nil, "B", "B", "B"]) == [0..<1, 1..<3, 3..<4, 4..<7])
        #expect(SupersetGrouping.segments([]) == [])
        #expect(SupersetGrouping.segments([nil, nil]) == [0..<1, 1..<2])
    }

    /// Members moved apart (Reorder) are two runs, each its own tray.
    @Test func membersMovedApartAreTwoRuns() {
        #expect(SupersetGrouping.segments(["A", nil, "A"]) == [0..<1, 1..<2, 2..<3])
        #expect(SupersetGrouping.segments(["A", "B"]) == [0..<1, 1..<2])
    }

    @Test func draggingASupersetMemberMovesTheWholeRun() {
        let labels: [String?] = [nil, "A", "A", "A", nil]
        let t = SupersetGrouping.moveTarget(labels, from: [2], to: 0)
        #expect(t.source == [1, 2, 3] && t.destination == 0)
        var ids = ["x", "a1", "a2", "a3", "y"]
        ids.move(fromOffsets: t.source, toOffset: t.destination)
        #expect(ids == ["a1", "a2", "a3", "x", "y"])
    }

    @Test func droppingInsideAnotherSupersetLandsAtItsEdge() {
        let labels: [String?] = [nil, "A", "A", nil]
        #expect(SupersetGrouping.moveTarget(labels, from: [3], to: 2).destination == 1)
        #expect(SupersetGrouping.moveTarget(labels, from: [0], to: 2).destination == 3)
        #expect(SupersetGrouping.moveTarget(labels, from: [0], to: 1).destination == 1)
    }

    @Test func runsKnowTheirFirstLastAndCount() {
        let runs = SupersetGrouping.runs([nil, "A", "A", "A", nil])
        #expect(runs[0] == nil && runs[4] == nil)
        #expect(runs[1] == SupersetRun(label: "A", count: 3, isFirst: true, isLast: false))
        #expect(runs[2] == SupersetRun(label: "A", count: 3, isFirst: false, isLast: false))
        #expect(runs[3] == SupersetRun(label: "A", count: 3, isFirst: false, isLast: true))
    }

    @Test func titleSaysHowTheSupersetRuns() {
        #expect(SupersetTitle.detail(count: 2) == "2 exercises · rest after last")
        #expect(SupersetTitle.detail(count: 1) == "1 exercise")
        #expect(SupersetTitle.detail(count: 3, showsRest: false) == "3 exercises")
    }

    /// A card group on a tray keeps the tray open under it, except under the last card's closing row.
    @Test func onlyTheLastCardClosesTheTray() {
        #expect(EddyTrayPlace.member.trayPiece(closingRow: false) == .middle)
        #expect(EddyTrayPlace.member.trayPiece(closingRow: true) == .middle)
        #expect(EddyTrayPlace.last.trayPiece(closingRow: false) == .middle)
        #expect(EddyTrayPlace.last.trayPiece(closingRow: true) == .bottom)
    }

    /// The tray opens a card gap under the card before; the cards on it leave the tray's own gaps.
    @Test func cardsOnATrayHaveNoGapOfTheirOwn() {
        #expect(LiveWorkoutView.cardGap(exIndex: 0, onTray: false) == 4)
        #expect(LiveWorkoutView.cardGap(exIndex: 2, onTray: false) == EddyLayout.cardGap + 4)
        #expect(LiveWorkoutView.cardGap(exIndex: 2, onTray: true) == 0)
    }

    /// Both steps show: the tray on the paper and the cards on the tray. Deeper than the paper on Book and Light;
    /// lighter than the card on Dark, where a deeper tray would vanish into the near-black paper.
    @Test func trayStandsOffThePaperAndTheCardsOffIt() {
        for palette in [EddyPalette.book, .light, .dark] {
            let t = palette.tokens, tray = t.depth.tray
            if palette.theme == .dark {
                #expect(tray.luminance > t.depth.card.luminance)
            } else {
                #expect(tray.luminance < t.paper.luminance, "\(palette.theme)")
            }
            #expect(tray.contrast(with: t.paper) >= 1.1, "\(palette.theme) tray on the paper")
            #expect(tray.contrast(with: t.depth.card) >= 1.1, "\(palette.theme) card on the tray")
            #expect(palette.resolved(.tray) == tray)
            // Its title stays AA, as on the paper and the card.
            #expect(t.ink2.contrast(with: tray) >= 4.5, "\(palette.theme)")
        }
    }
}
