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
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Turn on notifications").font(.title2.bold())
            Text(reason.message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("You choose what Eddy sends in Settings › Notifications.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            Button(action: onTurnOn) { Text("Turn on").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("notificationsTurnOn")
            Button("Not now", action: onNotNow)
                .accessibilityIdentifier("notificationsNotNow")
        }
        .padding(24)
        .presentationDetents([.medium, .large])
    }
}

/// Presents the explanation screen when the permission service asks for it. `hostsWorkout`: the live workout screen
/// hosts it while a workout is open (a sheet on the tab view could not show over the full-screen workout).
struct NotificationPrimerModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    let hostsWorkout: Bool

    func body(content: Content) -> some View {
        let permissions = app.permissions
        content.sheet(item: Binding(
            get: { (app.activeSession != nil) == hostsWorkout ? permissions.pendingExplanation : nil },
            set: { value in if value == nil, permissions.pendingExplanation != nil { permissions.notNow() } }
        )) { reason in
            NotificationPrimerView(
                reason: reason,
                onTurnOn: { Task { await permissions.request() } },
                onNotNow: { permissions.notNow() })
        }
    }
}

extension View {
    func notificationPrimer(hostsWorkout: Bool = false) -> some View {
        modifier(NotificationPrimerModifier(hostsWorkout: hostsWorkout))
    }
}
