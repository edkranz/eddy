import SwiftUI

/// A superset's title, on top of the tray that holds its exercises' cards (the live workout, the routine editor) or
/// over its group on Today's plan card: "SUPERSET A · 2 EXERCISES · REST AFTER LAST", the letter in ink and the
/// rest in `ink2`. Says how a superset runs, so nothing else on the screen has to.
struct SupersetTitle: View {
    let label: String
    /// The exercises in the run (`SupersetRun.count`).
    let count: Int
    /// Off inside Today's plan card, where the title shares the card's narrower width and nothing is timed yet.
    var showsRest = true

    var body: some View {
        let detail = Self.detail(count: count, showsRest: showsRest)
        let name = Text("Superset \(label)").foregroundStyle(.ink)
        let rest = Text(verbatim: " · " + detail).foregroundStyle(.ink2)
        Text("\(name)\(rest)")
            .eddyText(.label)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Superset \(label), \(detail)")
            .accessibilityIdentifier("superset-\(label)")
    }

    /// "2 exercises · rest after last"; a run of one (its partners were moved apart) just "1 exercise".
    static func detail(count: Int, showsRest: Bool = true) -> String {
        count == 1 ? "1 exercise" : "\(count) exercises" + (showsRest ? " · rest after last" : "")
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
                        EddySelectRow(c.name, isSelected: selected.contains(c.id)) {
                            if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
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
                EddyCancelItem { dismiss() }
                EddyConfirmItem("Done", identifier: "supersetDone") {
                    onDone(selected)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
