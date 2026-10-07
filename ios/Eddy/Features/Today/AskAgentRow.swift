import SwiftUI

/// Today's row when there is no plan: the whole row opens the agent setup page. Pull to refresh still fetches a plan
/// the agent has written.
struct AskAgentRow: View {
    var body: some View {
        AgentSetupLink {
            HStack {
                Text("No plan yet. Ask your agent").eddyText(.body).foregroundStyle(.ink2)
                Spacer(minLength: 8)
                Text("›").eddyText(.body, weight: .bold).foregroundStyle(.ink2).accessibilityHidden(true)
            }
            .frame(minHeight: EddyLayout.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("noPlanToday")
    }
}
