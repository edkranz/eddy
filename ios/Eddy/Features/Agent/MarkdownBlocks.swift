import Foundation

/// One block of Markdown: a heading, a paragraph, a list item, a quote, a code block or a rule. `text` keeps the inline
/// Markdown (bold, italics, code, links), which `AttributedString(markdown:)` renders line by line; it only handles
/// inline syntax, so `MarkdownBlocks.parse` reads the block structure itself.
struct MarkdownBlock: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        /// `#` to `######`.
        case heading(level: Int)
        case paragraph
        /// `-`, `*` or `+` (`number` nil), or `1.` / `1)` (`number` "1."). `depth` 0 is the outer list.
        case listItem(depth: Int, number: String?)
        /// `>` lines.
        case quote
        /// A fenced block (``` or ~~~); `text` is shown as written.
        case code
        /// `---`, `***` or `___`.
        case rule
    }

    var id: Int
    var kind: Kind
    var text: String
}

/// A run of blocks under one `#` or `##` heading (`title`), or the blocks before the first one (`title` nil).
struct MarkdownSection: Equatable, Sendable, Identifiable {
    var id: Int
    var title: String?
    var blocks: [MarkdownBlock]
}

/// The block structure of a Markdown document (the subset coach notes use): ATX headings, nested lists by indent,
/// blockquotes, fenced code, rules and paragraphs. Lines of one paragraph, quote or list item keep their line breaks.
enum MarkdownBlocks {
    /// Lists nest no deeper than this; deeper items show at this depth.
    static let maxDepth = 4

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        /// The indents of the open list levels, outermost first.
        var listIndents: [Int] = []
        /// A blank line since the last block's last line.
        var afterBlank = false
        var fence: (marker: String, lines: [String])?

        func append(_ kind: MarkdownBlock.Kind, _ text: String) {
            blocks.append(MarkdownBlock(id: blocks.count, kind: kind, text: text))
        }
        func extendLast(_ line: String) {
            blocks[blocks.count - 1].text += "\n" + line
        }

        for rawLine in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if let open = fence {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix(open.marker) {
                    append(.code, open.lines.joined(separator: "\n"))
                    fence = nil
                    afterBlank = false
                } else {
                    fence?.lines.append(line)
                }
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                afterBlank = true
                continue
            }
            let indent = indentWidth(line)
            defer { afterBlank = false }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = (String(trimmed.prefix(3)), [])
                listIndents = []
                continue
            }
            if let level = headingLevel(trimmed) {
                append(.heading(level: level), headingText(trimmed, level: level))
                listIndents = []
                continue
            }
            if isRule(trimmed) {
                append(.rule, "")
                listIndents = []
                continue
            }
            if let (number, text) = listItem(trimmed) {
                while let last = listIndents.last, last > indent { listIndents.removeLast() }
                if listIndents.last != indent { listIndents.append(indent) }
                append(.listItem(depth: min(listIndents.count - 1, maxDepth), number: number), text)
                continue
            }
            if trimmed.hasPrefix(">") {
                let text = quoteText(trimmed)
                listIndents = []
                if case .quote? = blocks.last?.kind, !afterBlank {
                    extendLast(text)   // a bare `>` keeps a blank line inside the quote
                } else if !text.isEmpty {
                    append(.quote, text)
                }
                continue
            }
            // Text: continues the list item or paragraph above, or starts a paragraph.
            switch blocks.last?.kind {
            case .listItem? where !afterBlank || indent >= 2:
                extendLast(trimmed)
            case .paragraph? where !afterBlank:
                extendLast(trimmed)
            default:
                listIndents = []
                append(.paragraph, trimmed)
            }
        }
        if let open = fence { append(.code, open.lines.joined(separator: "\n")) }
        for i in blocks.indices where blocks[i].kind == .quote {
            blocks[i].text = blocks[i].text.trimmingCharacters(in: .newlines)
        }
        return blocks
    }

    /// Groups blocks into sections: each `#` or `##` heading starts one and becomes its title.
    static func sections(_ blocks: [MarkdownBlock]) -> [MarkdownSection] {
        var sections: [MarkdownSection] = []
        for block in blocks {
            if case .heading(let level) = block.kind, level <= 2 {
                sections.append(MarkdownSection(id: sections.count, title: block.text, blocks: []))
            } else if sections.isEmpty {
                sections.append(MarkdownSection(id: 0, title: nil, blocks: [block]))
            } else {
                sections[sections.count - 1].blocks.append(block)
            }
        }
        return sections
    }

    // MARK: Lines

    /// Leading whitespace in columns; a tab runs to the next multiple of 4.
    static func indentWidth(_ line: String) -> Int {
        var width = 0
        for c in line {
            if c == " " { width += 1 } else if c == "\t" { width += 4 - width % 4 } else { break }
        }
        return width
    }

    private static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        return rest.isEmpty || rest.first == " " || rest.first == "\t" ? hashes : nil
    }

    private static func headingText(_ trimmed: String, level: Int) -> String {
        var text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
        // A closing run of #s (`## Title ##`) is not part of the title.
        let closing = text.reversed().prefix { $0 == "#" }.count
        if closing > 0, closing == text.count || text.dropLast(closing).last == " " {
            text = text.dropLast(closing).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let chars = trimmed.filter { $0 != " " && $0 != "\t" }
        guard chars.count >= 3, let first = chars.first, "-*_".contains(first) else { return false }
        return chars.allSatisfy { $0 == first }
    }

    /// `- text` / `* text` / `+ text` → (nil, text); `12. text` / `12) text` → ("12.", text).
    private static func listItem(_ trimmed: String) -> (String?, String)? {
        if let first = trimmed.first, "-*+".contains(first) {
            let rest = trimmed.dropFirst()
            guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
            return (nil, rest.trimmingCharacters(in: .whitespaces))
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(digits.count) else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard let delimiter = rest.first, delimiter == "." || delimiter == ")" else { return nil }
        let after = rest.dropFirst()
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        return (String(digits) + ".", after.trimmingCharacters(in: .whitespaces))
    }

    private static func quoteText(_ trimmed: String) -> String {
        var rest = Substring(trimmed)
        // `> > text`: nested quotes read as one.
        while rest.first == ">" {
            rest = rest.dropFirst()
            if rest.first == " " { rest = rest.dropFirst() }
        }
        return rest.trimmingCharacters(in: .whitespaces)
    }
}
