import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Eddy

/// Settings › Agent › Coach notes: the Markdown block parser, the inline styling, the synced preference write and the
/// changed-while-editing check.
struct MarkdownBlocksTests {
    private func kinds(_ source: String) -> [MarkdownBlock.Kind] { MarkdownBlocks.parse(source).map(\.kind) }
    private func texts(_ source: String) -> [String] { MarkdownBlocks.parse(source).map(\.text) }

    @Test func headings() {
        let blocks = MarkdownBlocks.parse("# Title\n## Section ##\n### Sub\n####### seven\n#hashtag")
        #expect(blocks.map(\.kind) == [.heading(level: 1), .heading(level: 2), .heading(level: 3), .paragraph])
        #expect(blocks.map(\.text) == ["Title", "Section", "Sub", "####### seven\n#hashtag"])
    }

    @Test func nestedBulletsByIndent() {
        let source = """
            - a
              - b
                - c
              - d
            - e
            \t- tab
            * star
            + plus
            """
        #expect(kinds(source) == [
            .listItem(depth: 0, number: nil), .listItem(depth: 1, number: nil), .listItem(depth: 2, number: nil),
            .listItem(depth: 1, number: nil), .listItem(depth: 0, number: nil), .listItem(depth: 1, number: nil),
            .listItem(depth: 0, number: nil), .listItem(depth: 0, number: nil),
        ])
        #expect(texts(source) == ["a", "b", "c", "d", "e", "tab", "star", "plus"])
    }

    @Test func oddIndentsAndDepthCap() {
        // 3 spaces nest under 0; a later 2-space item sits between them and still nests one level.
        #expect(kinds("- a\n   - b\n  - c") == [
            .listItem(depth: 0, number: nil), .listItem(depth: 1, number: nil), .listItem(depth: 1, number: nil),
        ])
        let deep = (0..<8).map { String(repeating: "  ", count: $0) + "- l\($0)" }.joined(separator: "\n")
        #expect(MarkdownBlocks.parse(deep).last?.kind == .listItem(depth: MarkdownBlocks.maxDepth, number: nil))
    }

    @Test func orderedItems() {
        let blocks = MarkdownBlocks.parse("1. one\n2) two\n   10. ten\n3.no space")
        #expect(blocks.map(\.kind) == [
            .listItem(depth: 0, number: "1."), .listItem(depth: 0, number: "2."), .listItem(depth: 1, number: "10."),
        ])
        // "3.no space" is not an item: it continues the item above.
        #expect(blocks.last?.text == "ten\n3.no space")
    }

    @Test func itemContinuationLines() {
        let blocks = MarkdownBlocks.parse("- first line\n  wraps here\n\n  after a blank, indented\n\nNew paragraph")
        #expect(blocks.map(\.kind) == [.listItem(depth: 0, number: nil), .paragraph])
        #expect(blocks[0].text == "first line\nwraps here\nafter a blank, indented")
        #expect(blocks[1].text == "New paragraph")
    }

    @Test func boldStaysInline() {
        let blocks = MarkdownBlocks.parse("- **Bench** 95 kg\nSome *light* and **bold** text")
        #expect(blocks.map(\.text) == ["**Bench** 95 kg\nSome *light* and **bold** text"])
        #expect(MarkdownBlocks.parse("**Bold** paragraph").first?.kind == .paragraph)
        #expect(MarkdownBlocks.parse("*not a bullet*").first?.kind == .paragraph)
    }

    @Test func blockquotes() {
        let blocks = MarkdownBlocks.parse("> one\n> two\n>\n> three\n\n> separate\n>> nested")
        #expect(blocks.map(\.kind) == [.quote, .quote])
        #expect(blocks[0].text == "one\ntwo\n\nthree")
        #expect(blocks[1].text == "separate\nnested")
    }

    @Test func blankLinesSplitParagraphs() {
        let blocks = MarkdownBlocks.parse("\n\none\ntwo\n\n\n\nthree   \n\n")
        #expect(blocks.map(\.kind) == [.paragraph, .paragraph])
        #expect(blocks.map(\.text) == ["one\ntwo", "three"])
        #expect(MarkdownBlocks.parse("").isEmpty)
        #expect(MarkdownBlocks.parse("  \n\t\n").isEmpty)
        // CRLF line ends read the same.
        #expect(texts("one\r\ntwo\r\n\r\nthree") == ["one\ntwo", "three"])
    }

    @Test func blankLineEndsAList() {
        #expect(kinds("- a\n\nafter") == [.listItem(depth: 0, number: nil), .paragraph])
        #expect(kinds("text\n- item") == [.paragraph, .listItem(depth: 0, number: nil)])
    }

    @Test func rulesAndCode() {
        let source = "a\n---\n* * *\n```swift\n- not a bullet\n  # nor a heading\n```\nb\n~~~\nopen"
        let blocks = MarkdownBlocks.parse(source)
        #expect(blocks.map(\.kind) == [.paragraph, .rule, .rule, .code, .paragraph, .code])
        #expect(blocks[3].text == "- not a bullet\n  # nor a heading")
        #expect(blocks[5].text == "open")
    }

    @Test func idsAreIndices() {
        #expect(MarkdownBlocks.parse("# a\n- b\nc\n\nd").map(\.id) == [0, 1, 2])
    }

    @Test func sectionsSplitAtTopHeadings() {
        let sections = MarkdownBlocks.sections(MarkdownBlocks.parse("intro\n## One\n- a\n### Sub\nx\n# Two\ny"))
        #expect(sections.map(\.title) == [nil, "One", "Two"])
        #expect(sections.map { $0.blocks.map(\.text) } == [["intro"], ["a", "Sub", "x"], ["y"]])
        #expect(sections.map(\.id) == [0, 1, 2])
    }

    @Test func seededNotesParse() {
        let sections = MarkdownBlocks.sections(MarkdownBlocks.parse(UITestSeeder.coachNotes))
        #expect(sections.map(\.title) == [nil, "Athlete profile", "Standing decisions"])
        #expect(sections[1].blocks.map(\.kind).contains(.listItem(depth: 1, number: nil)))
        #expect(sections[2].blocks.map(\.kind).contains(.quote))
    }

    /// The largest notes the server accepts parse and style well inside a frame budget.
    @Test func longInputIsFast() {
        let chunk = """
            ## Week block
            - **Bench** 4 × 6 @ RIR 2, then *back-off* sets
              - Keep the bar path `vertical`
            > Shoulder check before overhead work.
            Plain paragraph text that runs on for a little while to fill the line.

            """
        var source = ""
        // Notes stored before the 3,000-character write cap can be this long, so the render budget keeps 20,000.
        while source.utf16.count + chunk.utf16.count <= 20_000 { source += chunk }
        let clock = ContinuousClock()
        var rendering: CoachNotesRendering?
        let elapsed = clock.measure { rendering = CoachNotesRendering(source) }
        #expect(rendering?.sections.count ?? 0 > 50)
        #expect(elapsed < .seconds(1), "parsing and styling 20,000 characters took \(elapsed)")
        // Pathological input: one 20,000-character line, and 20,000 newlines.
        #expect(clock.measure { _ = MarkdownBlocks.parse(String(repeating: "*", count: 20_000)) } < .seconds(1))
        #expect(clock.measure { _ = MarkdownBlocks.parse(String(repeating: "\n", count: 20_000)) } < .seconds(1))
    }
}

struct CoachNotesInlineTests {
    @Test func boldRunsGetTheBoldFace() {
        let text = CoachNotesInline.render("Keep **pressing** light", style: .body)
        #expect(String(text.characters) == "Keep pressing light")
        let bold = text.runs.first { String(text[$0.range].characters) == "pressing" }
        #expect(bold?.font == Font.eddy(.body, weight: .bold))
        #expect(text.runs.first?.font == Font.eddy(.body))
    }

    @Test func plainTitlesDropMarkup() {
        #expect(CoachNotesInline.plain("**Athlete** `profile`") == "Athlete profile")
    }

    @Test func codeBlocksStayVerbatim() {
        let block = MarkdownBlock(id: 0, kind: .code, text: "**not bold**")
        #expect(String(CoachNotesInline.render(block).characters) == "**not bold**")
    }

    @Test func lastUpdatedLine() {
        #expect(CoachNotesView.lastUpdated(Date(timeIntervalSince1970: 0), now: t0) == nil)
        #expect(CoachNotesView.lastUpdated(t0.addingTimeInterval(-20), now: t0) == "Last updated just now")
        #expect(CoachNotesView.lastUpdated(t0.addingTimeInterval(-2 * 86_400), now: t0)?.hasPrefix("Last updated ") == true)
    }
}

@MainActor
struct CoachNotesPreferenceTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000c")!

    @Test func writeKeepsOtherKeysAndMarksDirty() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.preferences = Data(#"{"coach_notes":"old","days_per_week":4,"future_key":{"a":[1,2]}}"#.utf8) }
        try store.update { $0.needsSync = false }
        try store.setCoachNotes("## New\n- **notes**")
        let s = try store.settings()
        #expect(s.coachNotes == "## New\n- **notes**")
        #expect(s.needsSync)
        #expect(s.updatedAt == t0)
        #expect(s.toRow()["preferences"] == .object([
            "coach_notes": .string("## New\n- **notes**"), "days_per_week": .number(4),
            "future_key": .object(["a": .array([.number(1), .number(2)])]),
        ]))
    }

    @Test func blankNotesRemoveTheKey() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.preferences = Data(#"{"coach_notes":"old","track_rir":true}"#.utf8) }
        try store.setCoachNotes("  \n ")
        let s = try store.settings()
        #expect(s.coachNotes == nil)
        #expect(s.toRow()["preferences"] == .object(["track_rir": .bool(true)]))
    }

    @Test func enforcesTheServerLimit() throws {
        #expect(CoachNotes.maxLength == 3_000)
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.setCoachNotes("kept")
        let atLimit = String(repeating: "a", count: CoachNotes.maxLength)
        try store.setCoachNotes(atLimit)
        #expect(try store.settings().coachNotes == atLimit)
        #expect(throws: CoachNotesError.tooLong(length: CoachNotes.maxLength + 1)) {
            try store.setCoachNotes(atLimit + "b")
        }
        #expect(try store.settings().coachNotes == atLimit)
        // Counted like the server's JavaScript length: an emoji is two UTF-16 units.
        let emoji = String(repeating: "💪", count: CoachNotes.maxLength / 2 + 1)
        #expect(CoachNotes.length(emoji) == CoachNotes.maxLength + 2)
        #expect(throws: CoachNotesError.self) { try store.setCoachNotes(emoji) }
    }

    /// Old notes longer than the cap still load; trimming them saves, growing them past the cap doesn't.
    @Test func overCapNotesSaveWhenShortenedAndNotWhenGrown() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        let old = String(repeating: "a", count: CoachNotes.maxLength + 500)
        try store.update { $0.preferences = Data(#"{"coach_notes":"\#(old)"}"#.utf8) }
        let opened = try store.settings().coachNotes
        #expect(opened == old)
        #expect(CoachNotes.fits(old, openedWith: opened))                              // as long as it was
        #expect(CoachNotes.fits(String(old.dropLast(10)), openedWith: opened))         // trimmed, still over the cap
        #expect(!CoachNotes.fits(old + "b", openedWith: opened))                       // grew past the cap
        #expect(!CoachNotes.fits(old + "b"))                                           // no baseline: the cap
        let trimmed = String(old.dropLast(10))
        try store.setCoachNotes(trimmed, openedWith: opened)
        #expect(try store.settings().coachNotes == trimmed)
        #expect(throws: CoachNotesError.tooLong(length: old.utf16.count + 1)) {
            try store.setCoachNotes(old + "b", openedWith: opened)
        }
        #expect(try store.settings().coachNotes == trimmed)
    }

    /// Trimmed notes that are still over the cap save, but the coach can't write them back until they fit: say so.
    @Test func notesStillOverTheCapGetACaption() {
        let old = String(repeating: "a", count: CoachNotes.maxLength + 500)
        let caption = "Still over 3,000: your coach can't save these notes until they fit."
        #expect(CoachNotes.stillOverCaption(String(old.dropLast(10)), openedWith: old) == caption)
        #expect(CoachNotes.stillOverCaption(old) == caption)                                   // saved notes, read back
        #expect(CoachNotes.stillOverCaption(String(repeating: "a", count: CoachNotes.maxLength)) == nil)
        #expect(CoachNotes.stillOverCaption(old + "b", openedWith: old) == nil)                // can't save: the warning says so
    }

    @Test func readsOnlyStringNotes() {
        #expect(CoachNotes.read(fromPreferences: Data("{}".utf8)) == nil)
        #expect(CoachNotes.read(fromPreferences: Data(#"{"coach_notes":42}"#.utf8)) == nil)
        #expect(CoachNotes.read(fromPreferences: Data(#"{"coach_notes":" \n"}"#.utf8)) == nil)
        #expect(CoachNotes.read(fromPreferences: Data("not json".utf8)) == nil)
        #expect(CoachNotes.read(fromPreferences: Data(##"{"coach_notes":"# Hi"}"##.utf8)) == "# Hi")
    }

    @Test func pulledNotesShowUp() throws {
        let context = try makeContext()
        let row: Row = [
            "id": .string(userId.wireString), "updated_at": .string(iso(t0)), "created_at": .string(iso(t0)),
            "deleted_at": .null, "server_seq": .number(3),
            "preferences": .object(["coach_notes": .string("## From the agent"), "goals": .array([.string("lever")])]),
        ]
        try UserSettings.apply(row: row, in: context)
        #expect(try UserSettings.find(id: userId, in: context)?.coachNotes == "## From the agent")
    }
}

struct CoachNotesConflictTests {
    @Test func changedWhileEditing() {
        #expect(!CoachNotes.changedWhileEditing(startedFrom: "a", current: "a"))
        #expect(!CoachNotes.changedWhileEditing(startedFrom: nil, current: nil))
        #expect(CoachNotes.changedWhileEditing(startedFrom: "a", current: "b"))
        #expect(CoachNotes.changedWhileEditing(startedFrom: nil, current: "b"))
        #expect(CoachNotes.changedWhileEditing(startedFrom: "a", current: nil))
    }

    @Test func saveAction() {
        // Nobody else wrote: save.
        #expect(CoachNotes.saveAction(draft: "mine", startedFrom: "a", current: "a") == .save)
        #expect(CoachNotes.saveAction(draft: "mine", startedFrom: nil, current: nil) == .save)
        // The agent wrote while the sheet was open: ask.
        #expect(CoachNotes.saveAction(draft: "mine", startedFrom: "a", current: "agent's") == .confirmOverwrite)
        #expect(CoachNotes.saveAction(draft: "mine", startedFrom: nil, current: "agent's") == .confirmOverwrite)
        // No edits, or the draft already matches what's stored: nothing to write (and never the old text back).
        #expect(CoachNotes.saveAction(draft: "a", startedFrom: "a", current: "agent's") == .unchanged)
        #expect(CoachNotes.saveAction(draft: "same", startedFrom: "a", current: "same") == .unchanged)
        #expect(CoachNotes.saveAction(draft: "", startedFrom: nil, current: nil) == .unchanged)
    }
}
