import SwiftUI

struct SaveMealSheet: View {
    let logs: [FoodLog]
    let onSave: (String, [FoodLog]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: Set<UUID>
    @State private var errorText: String?

    init(logs: [FoodLog], onSave: @escaping (String, [FoodLog]) throws -> Void) {
        self.logs = logs
        self.onSave = onSave
        _selected = State(initialValue: Set(logs.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection("Name") {
                    TextField("e.g. Usual breakfast", text: $name)
                }
                EddyListSection("Items") {
                    ForEach(logs) { log in
                        Toggle(isOn: binding(for: log.id)) {
                            VStack(alignment: .leading) {
                                Text(log.displayTitle)
                                Text("\(DecimalInput.format(log.proteinG)) g protein").font(.eddy(.caption)).foregroundStyle(.ink2)
                            }
                        }
                    }
                }
                if let errorText {
                    EddyListSection { EddyWarning(errorText, style: .caption) }
                }
            }
            .eddyForm()
            .navigationTitle("Save as meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try onSave(name, logs.filter { selected.contains($0.id) })
                            dismiss()
                        } catch let error as FuelError {
                            errorText = error.message
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                        .eddyBarKey(.primary)
                }.eddyBarKeys()
            }
        }
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { selected.contains(id) },
            set: { isOn in
                if isOn { selected.insert(id) } else { selected.remove(id) }
            }
        )
    }
}
