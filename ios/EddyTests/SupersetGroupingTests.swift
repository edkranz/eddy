import Foundation
import Testing
@testable import Eddy

struct SupersetGroupingTests {
    typealias M = SupersetMember<String>

    func list(_ pairs: [(String, String?)]) -> [M] { pairs.map { M(id: $0.0, label: $0.1) } }

    @Test func groupsPickedExercisesAndMovesThemNextToTheAnchor() {
        let start = list([("a", nil), ("b", nil), ("c", nil), ("d", nil)])
        let out = SupersetGrouping.setGroup(start, anchor: "b", members: ["d"])
        #expect(out == list([("a", nil), ("b", "A"), ("d", "A"), ("c", nil)]))
    }

    @Test func groupStartsAtTheFirstMember() {
        let start = list([("a", nil), ("b", nil), ("c", nil)])
        let out = SupersetGrouping.setGroup(start, anchor: "c", members: ["a"])
        #expect(out == list([("a", "A"), ("c", "A"), ("b", nil)]))
    }

    @Test func editingAGroupKeepsItsLabelAndDropsUnpickedMembers() {
        let start = list([("a", "B"), ("b", "B"), ("c", "B"), ("d", nil)])
        let out = SupersetGrouping.setGroup(start, anchor: "a", members: ["c", "d"])
        #expect(out == list([("a", "B"), ("c", "B"), ("d", "B"), ("b", nil)]))
    }

    @Test func pickingAMemberOfAnotherGroupMovesItAndDissolvesTheLeftover() {
        let start = list([("a", nil), ("b", "A"), ("c", "A"), ("d", nil)])
        let out = SupersetGrouping.setGroup(start, anchor: "d", members: ["c"])
        #expect(out == list([("a", nil), ("b", nil), ("c", "B"), ("d", "B")]))
    }

    @Test func pickingNothingRemovesTheAnchor() {
        let start = list([("a", "A"), ("b", "A"), ("c", "A")])
        #expect(SupersetGrouping.setGroup(start, anchor: "a", members: []) == list([("a", nil), ("b", "A"), ("c", "A")]))
    }

    @Test func removingLeavesNoSupersetOfOne() {
        let start = list([("a", "A"), ("b", "A"), ("c", nil)])
        #expect(SupersetGrouping.remove(start, id: "a") == list([("a", nil), ("b", nil), ("c", nil)]))
    }

    @Test func membersOfAGroup() {
        let start = list([("a", "A"), ("b", nil), ("c", "A")])
        #expect(SupersetGrouping.members(of: "a", in: start) == ["c"])
        #expect(SupersetGrouping.members(of: "b", in: start) == [])
    }
}

struct SupersetPieceMoveTests {
    // Pieces: a | b c (superset A) | d
    let labels: [String?] = [nil, "A", "A", nil]

    @Test func draggingASupersetPieceMovesBothExercises() {
        let move = SupersetGrouping.expandMove(labels, fromPieces: [1], toPiece: 2)
        #expect(move.source == IndexSet([1, 2]))
        #expect(move.destination == 3)
    }

    @Test func droppingAtTheEndMeansAfterTheLastExercise() {
        let move = SupersetGrouping.expandMove(labels, fromPieces: [0], toPiece: 3)
        #expect(move.source == IndexSet([0]))
        #expect(move.destination == 4)
    }

    @Test func droppingBeforeASupersetLandsAtItsFirstExercise() {
        let move = SupersetGrouping.expandMove(labels, fromPieces: [2], toPiece: 1)
        #expect(move.source == IndexSet([3]))
        #expect(move.destination == 1)
    }
}
