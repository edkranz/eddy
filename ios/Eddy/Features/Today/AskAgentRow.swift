import SwiftUI

/// Today's row when there is no plan: the whole row opens "Connect an agent". Pull to refresh still fetches a plan the
/// agent has written.
struct AskAgentRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationLink {
            AgentSetupView(model: .live(app: app))
        } label: {
            HStack {
                Text("No plan yet. Ask your agent").eddyText(.body).foregroundStyle(.ink2)
                Spacer(minLength: 8)
                Text("›").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
            }
            .frame(minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows how to connect an AI agent to Eddy")
        .accessibilityIdentifier("noPlanToday")
    }
}
