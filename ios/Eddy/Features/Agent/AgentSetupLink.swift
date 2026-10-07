import SwiftUI

/// A button that opens the backend's public "connect an agent" page (`GET /docs/mcp`) in an in-app browser sheet.
struct AgentSetupLink<Label: View>: View {
    @ViewBuilder let label: () -> Label
    @State private var isShowingSetup = false

    var body: some View {
        Button { isShowingSetup = true } label: { label() }
            .accessibilityHint("Opens how to connect an AI agent to Eddy")
            .sheet(isPresented: $isShowingSetup) {
                SafariView(url: AppConfig.agentSetupURL()).ignoresSafeArea()
            }
    }
}
