import SwiftUI

/// Superset colours: each label gets its own, shared by the label text and the side bracket.
enum SupersetStyle {
    static let palette: [Color] = [.blue, .orange, .purple, .green, .pink, .teal]

    static func color(for label: String) -> Color {
        let index = label.unicodeScalars.first.map { Int($0.value) } ?? 0
        return palette[index % palette.count]
    }
}

/// A List row background with the superset's side bracket on the leading edge.
struct SupersetRowBackground: View {
    let label: String?
    var fill: Color?

    var body: some View {
        ZStack(alignment: .leading) {
            Color(.secondarySystemGroupedBackground)
            if let fill { fill }
            if let label { SupersetStyle.color(for: label).frame(width: 4) }
        }
    }
}

/// "Superset A" in the superset's colour, for section headers.
struct SupersetLabel: View {
    let label: String

    var body: some View {
        Label("Superset \(label)", systemImage: "link")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(SupersetStyle.color(for: label))
            .textCase(nil)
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
                Section {
                    ForEach(candidates) { c in
                        Button {
                            if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                        } label: {
                            HStack {
                                Text(c.name).foregroundStyle(.primary)
                                Spacer()
                                if selected.contains(c.id) {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                                }
                            }
                        }
                        .tint(.primary)
                        .accessibilityIdentifier("supersetPick-\(c.name)")
                    }
                } footer: {
                    Text("Done back to back. Rest after the last one.")
                }
            }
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
