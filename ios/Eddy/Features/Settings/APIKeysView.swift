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
            EddyListSection {
                if model.activeKeys.isEmpty {
                    Text("No active keys").foregroundStyle(.ink2)
                }
                ForEach(model.activeKeys) { key in
                    APIKeyRow(key: key)
                        .swipeActions {
                            Button("Revoke", role: .destructive) { pendingRevoke = key }.eddySwipeTint()
                        }
                }
            } header: {
                EddyListHeader("Active")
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
            ToolbarItem(placement: .topBarTrailing) {
                Button { isNaming = true } label: { Label("New key", systemImage: "plus") }.eddyBarKey()
            }
            .eddyBarKeys()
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

    private var command: String {
        #"claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer \#(key.key)""#
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    Text(key.key)
                        .font(.eddy(.body))
                        .textSelection(.enabled)
                    Button("Copy key", systemImage: "doc.on.doc") { UIPasteboard.general.string = key.key }
                } footer: {
                    Text("Shown once. Copy it now.")
                }
                EddyListSection {
                    Text(command)
                        .font(.eddy(.caption))
                        .textSelection(.enabled)
                    Button("Copy command", systemImage: "terminal") { UIPasteboard.general.string = command }
                    NavigationLink {
                        AgentSetupView(model: .live(app: app, initialKey: key))
                    } label: {
                        Label("Other agents", systemImage: "link")
                    }
                    .accessibilityIdentifier("agentSetup")
                } header: {
                    EddyListHeader("Connect an agent")
                } footer: {
                    Text("The command is for Claude Code. Other agents use the same key in an Authorization header.")
                }
            }
            .eddyList()
            .navigationTitle(key.name)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone).eddyBarKey(.primary) }
                    .eddyBarKeys()
            }
        }
        .interactiveDismissDisabled()
    }
}
