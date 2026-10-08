import SwiftUI

/// "Connect an agent": the server URL, the recommended sign-in, per-agent steps with copyable snippets, an API key made
/// in place, and a first thing to ask. Content comes from GET /v1/agent-setup (cached; the same content as the web
/// page, which "Full guide" opens).
struct AgentSetupView: View {
    @State private var model: AgentSetupModel
    @State private var expanded: Set<String> = []

    init(model: @autoclosure () -> AgentSetupModel) {
        _model = State(initialValue: model())
    }

    var body: some View {
        List {
            if let content = model.content {
                sections(content)
            } else if model.isUnavailable {
                EddyListSection {
                    EddyWarning("Couldn't load the setup steps. Check your connection, or open the full guide.")
                        .accessibilityIdentifier("agentSetupUnavailable")
                    Button("Try again") { Task { await model.refresh() } }
                        .foregroundStyle(.ink)
                }
            }
            if model.content != nil || model.isUnavailable {
                EddyListSection {
                    AgentSetupLink {
                        HStack {
                            Text("Full guide").eddyText(.body).foregroundStyle(.ink)
                            Spacer(minLength: 8)
                            Text("›").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agentSetupFullGuide")
                }
            }
        }
        .eddyList()
        .navigationTitle("Connect an agent")
        .overlay { if model.content == nil && !model.isUnavailable { ProgressView() } }
        .onAppear { model.loadCached() }
        .task { await model.refresh() }
        .refreshable { await model.refresh() }
        .loggedHaptic(trigger: model.copyCount)
        .successHaptic(trigger: model.createdKey?.id) { _, new in new != nil }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func sections(_ content: AgentSetupContent) -> some View {
        EddyListSection {
            Text(AgentSetupContent.inline(content.tagline)).eddyText(.body).foregroundStyle(.ink)
        }
        EddyListSection("Server URL") {
            AgentSnippet(id: "url", text: content.mcpUrl, model: model)
        }
        if let signIn = content.recommendedMethod {
            EddyListSection {
                Text(AgentSetupContent.inline(signIn.summary)).eddyText(.body).foregroundStyle(.ink)
                    .accessibilityIdentifier("agentSetupSignIn")
            } header: {
                AgentMethodHeader(method: signIn, recommendedLabel: content.recommendedLabel)
            }
        }
        EddyListSection("Pick your agent") {
            ForEach(content.clients) { client in
                AgentClientRow(client: client, isExpanded: expanded.contains(client.id)) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if expanded.contains(client.id) { expanded.remove(client.id) } else { expanded.insert(client.id) }
                    }
                }
                if expanded.contains(client.id) {
                    AgentClientSteps(client: client, content: content, model: model)
                }
            }
        }
        if let keyMethod = content.apiKeyMethod {
            apiKeySection(keyMethod, content: content)
        }
        if let prompt = content.firstPrompts.first {
            EddyListSection("First thing to ask") {
                AgentSnippet(id: "firstPrompt", text: prompt, model: model)
            }
        }
    }

    private func apiKeySection(_ method: AgentSetupContent.Method, content: AgentSetupContent) -> some View {
        EddyListSection {
            Text(AgentSetupContent.inline(method.summary)).eddyText(.body).foregroundStyle(.ink)
            if let key = model.createdKey {
                AgentSnippet(id: "apiKey", text: key.key, model: model)
                ForEach(Array(method.blocks.enumerated()), id: \.offset) { _, block in
                    AgentBlockView(block: block, model: model)
                }
            } else {
                EddyButton("Create key", kind: .secondary) { Task { await model.createKey() } }
                    .disabled(model.isCreatingKey)
                    .accessibilityIdentifier("agentSetupCreateKey")
            }
        } header: {
            AgentMethodHeader(method: method, recommendedLabel: content.recommendedLabel)
        } footer: {
            if model.createdKey != nil {
                Text("Shown once: copy it now. It is filled into the snippets above. Manage keys in Settings › Agent › API keys.")
                    .accessibilityIdentifier("agentSetupKeyShownOnce")
            } else {
                Text("Creates a key named “\(AgentSetupModel.newKeyName)” and fills it into the snippets above.")
            }
        }
    }
}

/// A method's section label: its title, and the gold "★ Recommended" for the recommended one.
private struct AgentMethodHeader: View {
    let method: AgentSetupContent.Method
    let recommendedLabel: String

    var body: some View {
        AgentMethodLabel(method: method, recommendedLabel: recommendedLabel)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("agentMethod.\(method.id)")
    }
}

/// The method's title in the `label` style, then the star tag when it is the recommended one.
private struct AgentMethodLabel: View {
    let method: AgentSetupContent.Method
    let recommendedLabel: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(method.title).eddyText(.label).foregroundStyle(.ink2)
            if method.recommended {
                AgentRecommendedTag(label: recommendedLabel)
            }
        }
    }
}

/// "★ Recommended" in the palette's warm gold.
struct AgentRecommendedTag: View {
    let label: String
    @Environment(\.eddyPalette) private var palette

    var body: some View {
        Text(label)
            .eddyText(.label)
            .foregroundStyle(palette.recommendedStar)
            .accessibilityLabel("Recommended")
            .accessibilityIdentifier("agentSetupRecommended")
    }
}

extension EddyPalette {
    /// The recommended sign-in's star: the recovery ramp's warm gold (`recovery.mid`) in every theme.
    var recommendedStar: Color { recoveryMid }
}

/// A client in "Pick your agent": its name and methods; tapping shows or hides its steps.
private struct AgentClientRow: View {
    let client: AgentSetupContent.Client
    let isExpanded: Bool
    let toggle: () -> Void

    private var subtitle: String {
        client.setup.contains { $0.method == "api_key" } ? "Sign in or API key" : "Sign in"
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(client.name).eddyText(.headline).foregroundStyle(.ink)
                    Text(subtitle).eddyText(.caption).foregroundStyle(.ink2)
                }
                Spacer(minLength: 8)
                Text("›")
                    .eddyText(.body, weight: .bold)
                    .foregroundStyle(.ink2)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(client.name)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityHint(isExpanded ? "Hides the steps" : "Shows the steps")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("agentClient.\(client.id)")
    }
}

/// A client's steps: each method it supports (sign-in first), with its snippets filled in.
private struct AgentClientSteps: View {
    let client: AgentSetupContent.Client
    let content: AgentSetupContent
    let model: AgentSetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(client.setup.enumerated()), id: \.offset) { _, setup in
                if let method = content.method(setup.method) {
                    VStack(alignment: .leading, spacing: 8) {
                        AgentMethodLabel(method: method, recommendedLabel: content.recommendedLabel)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(Array(setup.blocks.enumerated()), id: \.offset) { _, block in
                            AgentBlockView(block: block, model: model)
                        }
                        if method.isAPIKey && model.createdKey == nil {
                            Text("Create a key below and it is filled in here.")
                                .eddyText(.caption).foregroundStyle(.ink2)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// One block of instructions.
private struct AgentBlockView: View {
    let block: AgentSetupContent.Block
    let model: AgentSetupModel

    var body: some View {
        switch block {
        case .text(let text):
            Text(AgentSetupContent.inline(text)).eddyText(.body).foregroundStyle(.ink)
        case .note(let text):
            Text(AgentSetupContent.inline(text)).eddyText(.caption).foregroundStyle(.ink2)
        case .steps(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").eddyText(.body).foregroundStyle(.ink2)
                        Text(AgentSetupContent.inline(item)).eddyText(.body).foregroundStyle(.ink)
                    }
                }
            }
        case .snippet(let id, let template):
            AgentSnippet(id: id, text: model.filled(template), model: model)
        case .unknown:
            EmptyView()
        }
    }
}

/// Copyable text on a `cell` block, with a Copy key that reads "Copied" for a moment.
private struct AgentSnippet: View {
    let id: String
    let text: String
    let model: AgentSetupModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Text(text)
                .eddyText(.caption)
                .foregroundStyle(.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.cell)
                .accessibilityIdentifier("snippet.\(id)")
            EddyButton(model.copiedId == id ? "Copied" : "Copy", kind: .secondary, size: .small, fullWidth: false) {
                model.copy(text, id: id)
            }
            .accessibilityIdentifier("copy.\(id)")
        }
        .padding(.vertical, 4)
    }
}
