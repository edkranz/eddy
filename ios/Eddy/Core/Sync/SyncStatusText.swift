import Foundation

/// The words Settings shows next to "Sync now".
enum SyncStatusText {
    static func describe(lastSyncedAt: Date?, now: Date = .now) -> String {
        guard let lastSyncedAt else { return "Never synced" }
        if now.timeIntervalSince(lastSyncedAt) < 60 { return "Synced just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Synced " + formatter.localizedString(for: lastSyncedAt, relativeTo: now)
    }

    static func message(for error: Error) -> String {
        switch error as? APIError {
        case .transport: "Couldn't sync. Check your connection and try again."
        case .unauthorized: "Couldn't sync. Sign in again."
        case .server(_, _, let message): "Couldn't sync. \(message)"
        default: error is URLError ? "Couldn't sync. Check your connection and try again." : "Couldn't sync. Try again later."
        }
    }
}
