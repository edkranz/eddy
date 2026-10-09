import SwiftUI

/// Today's row when there is no plan: the whole row opens "Connect an agent". Pull to refresh still fetches a plan the
/// agent has written.
struct AskAgentRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Quiet, as an empty card's line (`EddyEmptyRow`), but a link.
        EddyLinkRow("No plan yet. Ask your agent", isQuiet: true) {
            AgentSetupView(model: .live(app: app))
        }
        .accessibilityHint("Shows how to connect an AI agent to Eddy")
        .accessibilityIdentifier("noPlanToday")
    }
}
