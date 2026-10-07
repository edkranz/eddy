import SwiftUI

/// A List row background in a card group (Grey Ledger: no hue): a superset's members carry a 2 pt ink bracket on the
/// leading edge (`inverseFg` on a filled row); `fill` paints the row; `topRule` draws the card's edge above an exercise.
struct SupersetRowBackground: View {
    let label: String?
    var fill: Color?
    var topRule = false
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        ZStack(alignment: .leading) {
            EddyCardRowFill()
            if let fill { fill }
            if label != nil { Self.bracket(palette, onInverse: fill != nil).frame(width: 2) }
        }
        .overlay(alignment: .top) {
            if topRule { palette.cardEdge.frame(height: 1) }
        }
    }

    /// Ink on paper; `inverseFg` on the current set's inverse block, where ink would vanish.
    static func bracket(_ palette: EddyPalette, onInverse: Bool) -> Color {
        onInverse ? palette.inverseFg : palette.ink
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .eddyHeaderBackground()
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(selected)
                        dismiss()
                    }
                    .accessibilityIdentifier("supersetDone")
                    .eddyBarKey(.primary)
                }.eddyBarKeys()
            }
        }
        .presentationDetents([.medium, .large])
    }
}
