import SwiftUI
import UIKit

struct APIKeysView: View {
    @Environment(AppModel.self) private var app
    @State private var model: APIKeysViewModel
    @State private var isNaming = false
    @State private var newName = "My agent"
    @State private var pendingRevoke: APIKeySummary?

    init(service: any APIKeysService) {
        _model = State(initialValue: APIKeysViewModel(service: service))
    }

    var body: some View {
        List {
            EddyListSection("Active") {
                if model.activeKeys.isEmpty {
                    Text("No active keys").foregroundStyle(.ink2)
                }
                ForEach(model.activeKeys) { key in
                    APIKeyRow(key: key)
                        .swipeActions {
                            Button("Revoke", role: .destructive) { pendingRevoke = key }.eddySwipeTint()
                        }
                }
            } footer: {
                Text("A key can read and change your training data.")
            }
            if !model.revokedKeys.isEmpty {
                EddyListSection("Revoked") {
                    ForEach(model.revokedKeys) { APIKeyRow(key: $0) }
                }
            }
            EddyListSection("Connect an agent") {
                NavigationLink {
                    AgentSetupView(model: .live(app: app))
                } label: {
                    Label("Setup guide", systemImage: "link")
                }
                .accessibilityIdentifier("agentSetupGuide")
            }
        }
        .eddyList()
        .navigationTitle("API keys")
        .toolbar {
            EddyBarItem("New key", systemImage: "plus") { isNaming = true }
        }
        .overlay { if model.isLoading && model.keys.isEmpty { ProgressView() } }
        .task { await model.load() }
        .refreshable { await model.load() }
        .alert("New API key", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Create") { Task { await model.create(name: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Revoke this key?",
            isPresented: Binding(get: { pendingRevoke != nil }, set: { if !$0 { pendingRevoke = nil } }),
            presenting: pendingRevoke
        ) { key in
            Button("Revoke \(key.name)", role: .destructive) { Task { await model.revoke(key) } }
        } message: { key in
            Text("Anything using \(key.prefix)… stops working.")
        }
        .sheet(item: Binding(get: { model.newKey }, set: { if $0 == nil { model.dismissNewKey() } })) { key in
            NewAPIKeySheet(key: key) { model.dismissNewKey() }
                .presentationBackground(.paper)
        }
        .eddyErrorAlert("Something went wrong", message: $model.errorMessage)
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
            Text(key.name).font(.eddy(.headline))
            Text("\(key.prefix)…").font(.eddy(.caption)).foregroundStyle(.ink2)
            Group {
                if let revoked = Self.display(key.revokedAt) {
                    Text("Revoked \(revoked)")
                } else if let used = Self.display(key.lastUsedAt) {
                    Text("Last used \(used)")
                } else {
                    Text("Never used")
                }
            }
            .font(.eddy(.caption))
            .foregroundStyle(.ink2)
        }
    }
}

private struct NewAPIKeySheet: View {
    @Environment(AppModel.self) private var app
    let key: CreatedAPIKey
    let onDone: () -> Void
    /// What was copied last ("key" or "command"): its Copy key reads "Copied" for a moment, as in Connect an agent.
    @State private var copied: String?
    @State private var copyCount = 0

    private var command: String {
        #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer \#(key.key)""#
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    EddyCodeBlock(key.key, style: .body, isCopied: copied == "key") { copy(key.key, id: "key") }
                        .padding(.vertical, 4)
                } footer: {
                    Text("Shown once. Copy it now.")
                }
                EddyListSection("Connect an agent") {
                    EddyCodeBlock(command, isCopied: copied == "command") { copy(command, id: "command") }
                        .padding(.vertical, 4)
                    NavigationLink {
                        AgentSetupView(model: .live(app: app, initialKey: key))
                    } label: {
                        Label("Other agents", systemImage: "link")
                    }
                    .accessibilityIdentifier("agentSetup")
                } footer: {
                    Text("The command is for Claude Code. Other agents use the same key in an Authorization header.")
                }
            }
            .eddyList()
            .navigationTitle(key.name)
            .toolbar {
                EddyConfirmItem("Done", action: onDone)
            }
        }
        .interactiveDismissDisabled()
        .loggedHaptic(trigger: copyCount)
        .task(id: copyCount) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: AgentSetupModel.copiedFor) } catch { return }
            copied = nil
        }
    }

    private func copy(_ text: String, id: String) {
        UIPasteboard.general.string = text
        copied = id
        copyCount += 1
    }
}
