import SwiftUI

/// A List row background on paper (Grey Ledger: no hue): a superset's members carry a 2 pt ink bracket on the leading
/// edge; `fill` paints the row (the current set's inverse block); `topRule` draws the full-bleed section rule above an
/// exercise.
struct SupersetRowBackground: View {
    let label: String?
    var fill: Color?
    var topRule = false
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        ZStack(alignment: .leading) {
            palette.paper
            if let fill { fill }
            if label != nil { palette.ink.frame(width: 2) }
        }
        .overlay(alignment: .top) {
            if topRule { EddyRule(.rule) }
        }
    }
}

/// "SUPERSET A": the letter with a bracket glyph, for section headers.
struct SupersetLabel: View {
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            Text("┌").eddyText(.label).accessibilityHidden(true)
            Text("Superset \(label)").eddyText(.label)
        }
        .foregroundStyle(.ink)
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }
}

/// "Add to superset…": pick the other exercises that run back to back with this one.
struct SupersetPickerSheet: View {
    struct Candidate: Identifiable {
        let id: UUID
        let name: String
        let label: String?
    }

    let candidates: [Candidate]
    let onDone: (Set<UUID>) -> Void
    @State private var selected: Set<UUID>
    @Environment(\.dismiss) private var dismiss

    init(candidates: [Candidate], selected: Set<UUID>, onDone: @escaping (Set<UUID>) -> Void) {
        self.candidates = candidates
        self.onDone = onDone
        _selected = State(initialValue: selected)
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    ForEach(candidates) { c in
                        Button {
                            if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                        } label: {
                            HStack {
                                Text(c.name).foregroundStyle(.ink)
                                Spacer()
                                if selected.contains(c.id) {
                                    Image(systemName: "checkmark").foregroundStyle(.ink).fontWeight(.semibold)
                                }
                            }
                        }
                        .accessibilityIdentifier("supersetPick-\(c.name)")
                    }
                } footer: {
                    Text("Done back to back. Rest after the last one.")
                }
            }
            .eddyList()
            .navigationTitle("Superset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(selected)
                        dismiss()
                    }
                    .accessibilityIdentifier("supersetDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension EddyPalette {
    /// Swipe-action buttons draw a white label on their tint: ink on Book and Light; on Dark the ink is near-white, so
    /// `muted` keeps the label readable. No system red (Grey Ledger: colour only for intensity and the checkbox).
    var swipeTint: Color { theme == .dark ? muted : ink }
}

/// A swipe action's button in the palette's `swipeTint` instead of the system red or grey.
struct EddySwipeTint: ViewModifier {
    @Environment(\.eddyPalette) private var palette

    func body(content: Content) -> some View {
        content.tint(palette.swipeTint)
    }
}

extension View {
    /// Tints a swipe action's button ink (see `EddyPalette.swipeTint`).
    func eddySwipeTint() -> some View {
        modifier(EddySwipeTint())
    }
}
