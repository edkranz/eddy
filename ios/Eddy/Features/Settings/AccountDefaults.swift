import Foundation

/// What account deletion removes from UserDefaults and the temporary directory, beyond sign-out's reset.
enum AccountDefaults {
    /// Kept: this iPhone's preferences and state that names no account (appearance, sounds, haptics, the bundled
    /// reference data's version and the store it is loaded in, and whether Health access was asked for and from when
    /// Eddy writes workouts to Health).
    static let deviceKeys: Set<String> = [
        EddyAppearance.storageKey, FeedbackSettings.soundsKey, FeedbackSettings.hapticsKey, ReferenceLoader.versionKey,
        StoreMark.defaultsKey,
        HealthDefaults.requested, HealthDefaults.exportSince, WhatsNew.lastSeenKey,
    ]

    /// Set just before DELETE /v1/account is sent and removed once its outcome is known: while it is set, the app
    /// checks the account before it syncs or shows it (`AppModel.resolvePendingAccountDeletion`), so a deletion whose
    /// answer was lost (or an app killed between the server's answer and the wipe) still ends with a wiped iPhone.
    /// An `eddy.` key, so `forgetAccount` removes it with the rest.
    static let deletionPendingKey = "eddy.account.deletionPending"

    /// The export file's name starts with this (`AccountDataModel.exportFilename`), and the wipe finds the files by it.
    static let exportFilePrefix = "eddy-export-"

    /// Every other key of the app's own (`eddy.` and `notifications.`): sync cursor and contract, the store owner,
    /// Health anchors and exported workout ids, PR and plan-ready snapshots, dismissed cards.
    static func forgetAccount(in defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys
        where (key.hasPrefix("eddy.") || key.hasPrefix("notifications.")) && !deviceKeys.contains(key) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Exports and CSVs this iPhone downloaded for the share sheet.
    static func removeExportedFiles(in directory: URL = FileManager.default.temporaryDirectory) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(exportFilePrefix) || file.lastPathComponent.hasPrefix("eddy-workouts") {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
