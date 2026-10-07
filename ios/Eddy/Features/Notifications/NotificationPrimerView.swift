import SwiftUI

/// The one-screen explanation shown before iOS's permission prompt (notifications spec §5.3): Turn on asks iOS,
/// Not now waits 7 days.
struct NotificationPrimerView: View {
    let reason: NotificationPermissionReason
    let onTurnOn: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "bell.badge")
                .font(.eddyIcon(size: 44, weight: .light))
                .foregroundStyle(.ink)
                .accessibilityHidden(true)
            Text("Turn on notifications").eddyText(.title)
            Text(reason.message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink2)
            Text("You choose what Eddy sends in Settings › Notifications.")
                .font(.eddy(.caption))
                .multilineTextAlignment(.center)
                .foregroundStyle(.ink2)
            Spacer()
            VStack(spacing: 6) {
                EddyButton("Turn on", action: onTurnOn)
                    .accessibilityIdentifier("notificationsTurnOn")
                EddyButton("Not now", kind: .secondary, action: onNotNow)
                    .accessibilityIdentifier("notificationsNotNow")
            }
        }
        .padding(24)
        .presentationBackground(.paper)
        .presentationDetents([.medium, .large])
    }
}

/// Presents the explanation screen when the permission service asks for it, from the innermost screen that hosts
/// it (spec §5.3). Every sheet or cover on which permission can be asked registers as a host: `presents: true` shows
/// the explanation over itself (the tab view, the live workout, the guided player); `presents: false` holds it back
/// while that screen is up (a sheet that asks and then closes, Health onboarding), and the host below shows it once
/// the screen is gone. Only the top host presents, so the explanation never collides with another presentation.
struct NotificationPrimerModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    let presents: Bool
    @State private var hostId = UUID()
    @State private var shown: NotificationPermissionReason?

    /// Lets a closing sheet finish its animation first: SwiftUI cannot present over a dismissal in progress.
    static let settleDelay: Duration = .milliseconds(600)

    func body(content: Content) -> some View {
        let permissions = app.permissions
        let hostId = hostId
        let wanted = permissions.presentsPrimer(hostId) ? permissions.pendingExplanation : nil
        content
            .onAppear { permissions.pushPrimerHost(hostId, presents: presents) }
            .onDisappear { permissions.popPrimerHost(hostId) }
            .task(id: wanted) {
                guard let wanted else {
                    shown = nil
                    return
                }
                try? await Task.sleep(for: Self.settleDelay)
                guard !Task.isCancelled else { return }
                shown = wanted
            }
            .sheet(item: $shown, onDismiss: {
                // Swiped away while this host still owns it: the same as "Not now". ("Turn on" and "Not now" have
                // already cleared it; a host covered by a newer screen hands it over instead.)
                if permissions.pendingExplanation != nil, permissions.presentsPrimer(hostId) { permissions.notNow() }
            }) { reason in
                NotificationPrimerView(
                    reason: reason,
                    onTurnOn: { Task { await permissions.request() } },
                    onNotNow: { permissions.notNow() })
            }
    }
}

extension View {
    /// `presents: false`: this screen only holds the explanation back while it is up (see `NotificationPrimerModifier`).
    func notificationPrimer(presents: Bool = true) -> some View {
        modifier(NotificationPrimerModifier(presents: presents))
    }
}
