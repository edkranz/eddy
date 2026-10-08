import SwiftUI

/// Settings › Agent › Coach notes: the agent's Markdown notes (`preferences.coach_notes`), one card per `#`/`##`
/// section, with an Edit sheet.
struct CoachNotesView: View {
    let store: SettingsStore
    let settings: UserSettings
    @Environment(AppModel.self) private var app
    @State private var rendered: CoachNotesRendering?
    @State private var isEditing = false

    var body: some View {
        let notes = settings.coachNotes
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if notes != nil {
                    if let updated = Self.lastUpdated(settings.updatedAt) {
                        Text(updated)
                            .eddyText(.caption)
                            .foregroundStyle(.ink2)
                            .padding(.horizontal, EddyLayout.gutter)
                            .padding(.bottom, EddyLayout.sectionGap)
                            .accessibilityIdentifier("coachNotesUpdated")
                    }
                    if let rendered, rendered.source == notes {
                        ForEach(rendered.sections) { section in
                            EddySection(section.title) {
                                ForEach(section.blocks) { CoachNotesBlockView(block: $0) }
                            }
                        }
                    }
                } else {
                    emptyState
                }
            }
            .padding(.top, EddyLayout.sectionTop)
            .textSelection(.enabled)
        }
        .eddyScreen()
        .accessibilityIdentifier("coachNotesScreen")
        .navigationTitle("Coach notes")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { isEditing = true }
                    .eddyBarKey()
                    .accessibilityIdentifier("editCoachNotes")
            }
            .eddyBarKeys()
        }
        .task(id: notes) {
            guard let notes else { rendered = nil; return }
            let rendering = await Task.detached(priority: .userInitiated) { CoachNotesRendering(notes) }.value
            if !Task.isCancelled { rendered = rendering }
        }
        .sheet(isPresented: $isEditing) {
            CoachNotesEditor(store: store, settings: settings) { app.requestSync() }
                .presentationBackground(.paper)
        }
    }

    private var emptyState: some View {
        EddySection {
            VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
                Text("No coach notes yet. Your agent writes these as it coaches you.")
                    .eddyText(.body)
                    .foregroundStyle(.ink2)
                    .accessibilityIdentifier("coachNotesEmpty")
                AgentSetupLink {
                    HStack {
                        Text("Set up your agent").eddyText(.body).foregroundStyle(.ink)
                        Spacer(minLength: 8)
                        Text("›").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
                    }
                    .frame(minHeight: EddyLayout.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("coachNotesAgentSetup")
            }
        }
    }

    /// "Last updated 3 days ago", from the settings row's `updated_at`; nil for a row never edited (stamped at the epoch).
    static func lastUpdated(_ date: Date, now: Date = .now) -> String? {
        guard date.timeIntervalSince1970 > 0 else { return nil }
        if now.timeIntervalSince(date) < 60 { return "Last updated just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last updated " + formatter.localizedString(for: date, relativeTo: now)
    }
}

/// Parsed and styled notes, built off the main actor once per change of the text.
struct CoachNotesRendering: Sendable {
    struct Block: Identifiable, Sendable {
        let id: Int
        let kind: MarkdownBlock.Kind
        let text: AttributedString
    }

    struct Section: Identifiable, Sendable {
        let id: Int
        let title: String?
        let blocks: [Block]
    }

    let source: String
    let sections: [Section]

    init(_ source: String) {
        self.source = source
        sections = MarkdownBlocks.sections(MarkdownBlocks.parse(source)).map { section in
            Section(id: section.id, title: section.title.map(CoachNotesInline.plain),
                    blocks: section.blocks.map { Block(id: $0.id, kind: $0.kind, text: CoachNotesInline.render($0)) })
        }
    }
}

/// Inline Markdown (bold, italics, code, links, strikethrough) in Grey Ledger type.
enum CoachNotesInline {
    static func style(_ kind: MarkdownBlock.Kind) -> (EddyTextStyle, EddyWeight?) {
        switch kind {
        case .heading(let level): level <= 3 ? (.headline, nil) : (.body, .semibold)
        case .code: (.caption, nil)
        case .paragraph, .listItem, .quote, .rule: (.body, nil)
        }
    }

    static func render(_ block: MarkdownBlock) -> AttributedString {
        let (style, weight) = style(block.kind)
        if block.kind == .code {
            var text = AttributedString(block.text)
            text.font = .eddy(style, weight: weight)
            return text
        }
        return render(block.text, style: style, weight: weight)
    }

    static func render(_ markdown: String, style: EddyTextStyle, weight: EddyWeight? = nil) -> AttributedString {
        var text = parse(markdown)
        let base = weight ?? style.weight
        let runs = text.runs.map { ($0.range, $0.inlinePresentationIntent ?? [], $0.link != nil) }
        for (range, intent, isLink) in runs {
            var face = base
            if intent.contains(.stronglyEmphasized) {
                face = base == .bold ? .extraBold : .bold
            } else if intent.contains(.code) || intent.contains(.emphasized) {
                face = .medium   // JetBrains Mono ships no italic face: emphasis steps up a weight
            }
            text[range].font = Font.eddy(style, weight: face)
            if intent.contains(.strikethrough) { text[range].strikethroughStyle = Text.LineStyle.single }
            if isLink { text[range].underlineStyle = Text.LineStyle.single }
        }
        return text
    }

    /// The text without its Markdown (section titles).
    static func plain(_ markdown: String) -> String {
        String(parse(markdown).characters)
    }

    private static func parse(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

/// One block of the notes.
struct CoachNotesBlockView: View {
    let block: CoachNotesRendering.Block

    /// Indent per list level.
    @ScaledMetric(relativeTo: .body) private var levelIndent: CGFloat = 18

    var body: some View {
        let (style, weight) = CoachNotesInline.style(block.kind)
        switch block.kind {
        case .heading:
            Text(block.text)
                .eddyText(style, weight: weight)
                .foregroundStyle(.ink)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .paragraph:
            Text(block.text).eddyText(style).foregroundStyle(.ink)
        case .listItem(let depth, let number):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(number ?? Self.bullet(depth))
                    .eddyText(style, weight: number == nil ? .bold : nil)
                    .foregroundStyle(.ink2)
                    .accessibilityHidden(number == nil)
                Text(block.text).eddyText(style).foregroundStyle(.ink)
            }
            .padding(.leading, CGFloat(depth) * levelIndent)
            .accessibilityElement(children: .combine)
        case .quote:
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(.ink2).frame(width: 2).accessibilityHidden(true)
                Text(block.text).eddyText(style).foregroundStyle(.ink2)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code:
            Text(block.text)
                .eddyText(style)
                .foregroundStyle(.ink)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.cell)
        case .rule:
            EddyRule(.hairline).padding(.vertical, 4)
        }
    }

    static func bullet(_ depth: Int) -> String {
        switch depth {
        case 0: "•"
        case 1: "–"
        default: "·"
        }
    }
}

/// Coach notes › Edit: the raw Markdown in a plain monospaced editor. Last write wins; if the stored notes changed
/// while the sheet was open (the agent wrote them, or a sync pulled them), Save asks before overwriting.
struct CoachNotesEditor: View {
    let store: SettingsStore
    let settings: UserSettings
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.eddyPalette) private var palette
    /// The notes the editor opened with.
    private let original: String?
    @State private var draft: String
    @State private var confirmOverwrite = false
    @State private var saveError: String?
    @FocusState private var isFocused: Bool

    init(store: SettingsStore, settings: UserSettings, onSave: @escaping () -> Void) {
        self.store = store
        self.settings = settings
        self.onSave = onSave
        original = settings.coachNotes
        _draft = State(initialValue: settings.coachNotes ?? "")
    }

    private var length: Int { CoachNotes.length(draft) }
    private var isOver: Bool { length > CoachNotes.maxLength }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: EddyLayout.sectionGap) {
                TextEditor(text: $draft)
                    .font(.eddy(.body))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(palette.field)
                    .overlay { Rectangle().strokeBorder(palette.hairline, lineWidth: 1) }
                    .accessibilityLabel("Coach notes")
                    .accessibilityIdentifier("coachNotesEditor")
                    .focused($isFocused)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Your agent reads and rewrites these notes.")
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                    Spacer(minLength: 8)
                    Text("\(length.formatted()) / \(CoachNotes.maxLength.formatted())")
                        .eddyText(.caption, weight: isOver ? .bold : nil)
                        .foregroundStyle(isOver ? .ink : .ink2)
                        .accessibilityLabel("\(length) of \(CoachNotes.maxLength) characters")
                        .accessibilityIdentifier("coachNotesCount")
                }
                if isOver {
                    EddyWarning("\((length - CoachNotes.maxLength).formatted()) characters over the limit", style: .caption)
                }
                if let saveError { EddyWarning(saveError, style: .caption) }
            }
            .padding(.horizontal, EddyLayout.gutter)
            .padding(.vertical, EddyLayout.sectionGap)
            .eddyScreen()
            .navigationTitle("Edit coach notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.eddyBarKey().accessibilityIdentifier("cancelCoachNotes")
                }
                .eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { trySave() }
                        .eddyBarKey(.primary)
                        .disabled(isOver)
                        .accessibilityIdentifier("saveCoachNotes")
                }
                .eddyBarKeys()
            }
            .interactiveDismissDisabled(draft != (original ?? ""))
            .onAppear { isFocused = true }   // the cursor starts after the last line
            .confirmationDialog("Notes changed while you were editing. Overwrite?", isPresented: $confirmOverwrite,
                                titleVisibility: .visible) {
                Button("Overwrite", role: .destructive) { save() }
                Button("Discard my edits") { dismiss() }
            }
        }
    }

    private func trySave() {
        switch CoachNotes.saveAction(draft: draft, startedFrom: original, current: settings.coachNotes) {
        case .unchanged: dismiss()
        case .save: save()
        case .confirmOverwrite: confirmOverwrite = true
        }
    }

    private func save() {
        do {
            try store.setCoachNotes(draft)
            onSave()
            dismiss()
        } catch {
            saveError = "Couldn't save the notes. Try again."
        }
    }
}
