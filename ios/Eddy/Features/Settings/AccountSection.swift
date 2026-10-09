import SwiftUI
import UniformTypeIdentifiers

/// Settings › Account: export the account to a JSON file, import one, and delete the account (App Store guideline
/// 5.1.1(v)). docs/export-format.md describes the file and what each action does on the server.
/// Its file picker, share sheet and delete sheet are presented by `accountDataPresentations` on the whole Settings list:
/// a sheet attached to a section of a lazy list is attached per row and dismissed Settings itself.
struct AccountSection: View {
    let model: AccountDataModel

    var body: some View {
        EddyListSection {
            Button { Task { await model.export() } } label: {
                row("Export data", systemImage: "square.and.arrow.up", working: model.activity == .exporting)
            }
            .accessibilityIdentifier("exportData")
            Button { model.choosingFile = true } label: {
                row("Import data", systemImage: "square.and.arrow.down", working: isImporting)
            }
            .accessibilityIdentifier("importData")
            if case .importing(let part, let of) = model.activity, of > 1 {
                Text("Importing part \(part) of \(of)…").eddyText(.caption).foregroundStyle(.ink2)
            }
            if let message = model.importMessage {
                Text(message).eddyText(.caption).foregroundStyle(.ink2)
                    .accessibilityIdentifier("importSummary")
            }
            if let error = model.errorMessage {
                EddyWarning(error, style: .caption)
            }
            Button("Delete account", role: .destructive) { model.confirmingDelete = true }
                .foregroundStyle(.ink)
                .accessibilityIdentifier("deleteAccount")
        } header: {
            EddyListHeader("Account")
        } footer: {
            Text("Export saves everything in your account as a JSON file. Import adds a file's data to this account.")
        }
        .disabled(model.isWorking)
    }

    private var isImporting: Bool {
        if case .importing = model.activity { return true }
        return false
    }

    private func row(_ title: String, systemImage: String, working: Bool) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if working { ProgressView() }
        }
        .foregroundStyle(.ink)
    }
}

extension View {
    /// The Account card's file picker, export share sheet and delete sheet. `onDeleted` closes Settings.
    func accountDataPresentations(_ model: AccountDataModel?, onDeleted: @escaping () -> Void) -> some View {
        modifier(AccountDataPresentations(model: model, onDeleted: onDeleted))
    }
}

private struct AccountDataPresentations: ViewModifier {
    let model: AccountDataModel?
    let onDeleted: () -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: binding(\.choosingFile, false), allowedContentTypes: [.json]) { result in
                guard let model, case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else {
                    model.errorMessage = "Couldn't read that file."
                    return
                }
                Task { await model.importFile(data) }
            }
            .sheet(item: binding(\.exportedFile, nil)) { ActivityView(items: [$0.url]) }
            .sheet(isPresented: binding(\.confirmingDelete, false)) {
                if let model {
                    DeleteAccountSheet(model: model, onDeleted: onDeleted).presentationBackground(.paper)
                }
            }
    }

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AccountDataModel, T>, _ none: T) -> Binding<T> {
        Binding(get: { model?[keyPath: keyPath] ?? none }, set: { model?[keyPath: keyPath] = $0 })
    }
}

/// Delete account: says what goes, then asks for the word DELETE before the (ink, not red) delete row.
struct DeleteAccountSheet: View {
    let model: AccountDataModel
    let onDeleted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    static let confirmWord = "DELETE"

    static func confirms(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines) == confirmWord
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    Text("This permanently deletes your Eddy account and everything in it: workouts, routines, plans, measurements, food logs, skills, settings, API keys and agent connections. It can't be undone.")
                        .eddyText(.body)
                    Text("Export your data first if you want a copy. Changes on this iPhone that haven't synced are discarded. Strava is disconnected; activities already on Strava and workouts saved to Apple Health stay there.")
                        .eddyText(.caption)
                        .foregroundStyle(.ink2)
                }
                EddyListSection {
                    TextField(Self.confirmWord, text: $typed)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("deleteConfirmField")
                } header: {
                    EddyListHeader("Type \(Self.confirmWord) to confirm")
                }
                if let error = model.deleteError {
                    EddyListSection {
                        EddyWarning(error, style: .caption)
                    }
                }
                EddyListSection {
                    Button(role: .destructive) {
                        Task {
                            if await model.deleteAccount() {
                                dismiss()
                                onDeleted()
                            }
                        }
                    } label: {
                        HStack {
                            Text("Delete account permanently")
                            Spacer()
                            if model.activity == .deleting { ProgressView() }
                        }
                    }
                    .foregroundStyle(.ink)
                    .disabled(!Self.confirms(typed) || model.isWorking)
                    .accessibilityIdentifier("confirmDeleteAccount")
                }
            }
            .eddyForm()
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
            }
            .interactiveDismissDisabled(model.activity == .deleting)
        }
        .onAppear { model.clearDeleteError() }
    }
}
