import SwiftUI
import UIKit

struct APIKeysView: View {
    @State private var model: APIKeysViewModel
    @State private var isNaming = false
    @State private var newName = "Claude Code"
    @State private var pendingRevoke: APIKeySummary?

    init(service: any APIKeysService) {
        _model = State(initialValue: APIKeysViewModel(service: service))
    }

    var body: some View {
        List {
            Section {
                Text("Claude Code and scheduled routines use API keys to reach Eddy's MCP server at https://api.eddy.au/mcp. A key can read and change your training data. Revoke any key you no longer use. For claude.ai, add Eddy as a connector instead; it signs in with Apple.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Active") {
                if model.activeKeys.isEmpty {
                    Text("No active keys").foregroundStyle(.secondary)
                }
                ForEach(model.activeKeys) { key in
                    APIKeyRow(key: key)
                        .swipeActions {
                            Button("Revoke", role: .destructive) { pendingRevoke = key }
                        }
                }
            }
            if !model.revokedKeys.isEmpty {
                Section("Revoked") {
                    ForEach(model.revokedKeys) { APIKeyRow(key: $0) }
                }
            }
        }
        .navigationTitle("Claude & API keys")
        .toolbar {
            Button { isNaming = true } label: { Label("New key", systemImage: "plus") }
        }
        .overlay { if model.isLoading && model.keys.isEmpty { ProgressView() } }
        .task { await model.load() }
        .refreshable { await model.load() }
        .alert("New API key", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Create") { Task { await model.create(name: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name the key after where you'll use it.")
        }
        .confirmationDialog(
            "Revoke this key?",
            isPresented: Binding(get: { pendingRevoke != nil }, set: { if !$0 { pendingRevoke = nil } }),
            presenting: pendingRevoke
        ) { key in
            Button("Revoke \(key.name)", role: .destructive) { Task { await model.revoke(key) } }
        } message: { key in
            Text("Anything using \(key.prefix)… stops working immediately.")
        }
        .sheet(item: Binding(get: { model.newKey }, set: { if $0 == nil { model.dismissNewKey() } })) { key in
            NewAPIKeySheet(key: key) { model.dismissNewKey() }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

private struct APIKeyRow: View {
    let key: APIKeySummary

    private static func display(_ iso: String?) -> String? {
        guard let iso, let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso) else { return nil }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key.name).font(.headline)
            Text("\(key.prefix)…").font(.caption.monospaced()).foregroundStyle(.secondary)
            Group {
                if let revoked = Self.display(key.revokedAt) {
                    Text("Revoked \(revoked)")
                } else if let used = Self.display(key.lastUsedAt) {
                    Text("Last used \(used)")
                } else {
                    Text("Never used")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct NewAPIKeySheet: View {
    let key: CreatedAPIKey
    let onDone: () -> Void

    private var command: String {
        #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer \#(key.key)""#
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(key.key)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Button("Copy key", systemImage: "doc.on.doc") { UIPasteboard.general.string = key.key }
                } footer: {
                    Text("This is the only time Eddy shows this key. Store it in your password manager or Claude Code config now.")
                }
                Section("Add to Claude Code") {
                    Text(command)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Button("Copy command", systemImage: "terminal") { UIPasteboard.general.string = command }
                }
            }
            .navigationTitle(key.name)
            .toolbar { Button("Done", action: onDone) }
        }
        .interactiveDismissDisabled()
    }
}
