import Foundation
import SwiftData

/// What the views read from the signed-in user's settings row, as values. Views read the units, time zone, RIR switch
/// and notification prefs many times per body; `AppModel` keeps this snapshot and rebuilds it (one fetch) only when the
/// row is saved or the account changes, instead of fetching the row and decoding its JSON on every read.
struct SettingsSnapshot: Equatable {
    var exists = false
    var units: UnitSystem = .metric
    /// `user_settings.timezone`; the device's zone before the row exists.
    var timeZone: TimeZone = .current
    var tracksRIR = false
    var notificationPrefs = NotificationPrefs()
    var defaultRestS = 120
    var holdCountdownS = UserSettings.defaultHoldCountdownS
    var bands: [BandSpec] = UserSettings.defaultBands
    var todayProfileDate: String?
    var todayProfileId: String?

    init() {}

    init(_ row: UserSettings) {
        exists = true
        units = row.unitSystem
        timeZone = TimeZone(identifier: row.timezone) ?? .current
        tracksRIR = row.tracksRIR
        notificationPrefs = row.notificationPrefs
        defaultRestS = row.defaultRestS
        holdCountdownS = row.holdCountdownS
        bands = row.bands
        todayProfileDate = row.todayProfileDate
        todayProfileId = row.todayProfileId
    }

    var formatter: UnitFormatter { UnitFormatter(system: units) }

    /// Same rule as `UserSettings.pickedProfileId(on:)`.
    func pickedProfileId(on localDate: String) -> UUID? {
        guard todayProfileDate == localDate else { return nil }
        return todayProfileId.flatMap(UUID.init(uuidString:))
    }
}

extension AppModel {
    /// The signed-in user's settings row, or nil before it exists. A fetch: views read the snapshot accessors
    /// (`formatter`, `timeZone`, `tracksRIR`, `notificationPrefs`, `defaultRestS`) instead.
    var settings: UserSettings? {
        guard let id = auth.userId else { return nil }
        return try? UserSettings.find(id: id, in: context)
    }

    var formatter: UnitFormatter { settingsSnapshot.formatter }

    /// Settings → "Log effort (RIR)" (off by default).
    var tracksRIR: Bool { settingsSnapshot.tracksRIR }

    /// The time zone chosen in Settings (user_settings.timezone); dates and times are shown in it.
    var timeZone: TimeZone { settingsSnapshot.timeZone }

    /// The synced notification settings (defaults before the settings row exists).
    var notificationPrefs: NotificationPrefs { settingsSnapshot.notificationPrefs }

    /// Settings → Workout → Default rest.
    var defaultRestS: Int { settingsSnapshot.defaultRestS }

    /// Settings → Workout → Hold countdown (seconds; 0: off).
    var holdCountdownS: Int { settingsSnapshot.holdCountdownS }

    /// Rebuilds the snapshot from the row. Assigns only when something changed, so views that read it redraw only then.
    func reloadSettings() {
        settingsFetches += 1
        let row = auth.userId.flatMap { try? UserSettings.find(id: $0, in: context) }
        let snapshot = row.map(SettingsSnapshot.init) ?? SettingsSnapshot()
        if snapshot != settingsSnapshot { settingsSnapshot = snapshot }
    }

    /// Creates the signed-in user's settings row if it is missing: defaults stamped at the epoch and not dirty, so any
    /// row the server already holds wins on the first pull and defaults are only pushed once the user edits something.
    /// Runs at launch, on sign-in and after a store wipe, never from a getter during a view update.
    func ensureSettingsRow() {
        guard let id = auth.userId, (try? UserSettings.find(id: id, in: context)) == nil else { return }
        _ = try? UserSettings.current(userId: id, in: context)
        try? context.save()
        reloadSettings()
    }

    /// Called once from `init`: the snapshot follows every save that touches a settings row (Settings screens, sync
    /// pulls, Health's profile import) and every sign-in or sign-out.
    func observeSettings() {
        let container = self.container
        settingsObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) {
            [weak self] note in
            // Another container's save (a test's store) is not this app's settings.
            if let saved = note.object as? ModelContext, saved.container !== container { return }
            let entities = AppModel.savedEntities(note)
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.storeDidSave(entities) }
            } else {
                Task { @MainActor in self?.storeDidSave(entities) }
            }
        }
        observeAccount()
    }

    /// A save listed `entities` (nil: unknown, so anything): the caches built from those rows go.
    private func storeDidSave(_ entities: Set<String>?) {
        if entities?.contains(UserSettings.entityName) ?? true { reloadSettings() }
        if entities.map({ !$0.isDisjoint(with: Self.gtgInputEntities) }) ?? true { invalidateGTGScheduleInput() }
    }

    private func observeAccount() {
        withObservationTracking { _ = auth.userId } onChange: { [weak self] in
            // Called before the change lands: act on the next main-actor turn, then watch again.
            Task { @MainActor in
                self?.ensureSettingsRow()
                self?.reloadSettings()
                self?.observeAccount()
            }
        }
    }

    /// The entity names a `ModelContext.didSave` notification lists, or nil when it lists none (then any entity may
    /// have changed).
    nonisolated static func savedEntities(_ note: Notification) -> Set<String>? {
        guard let info = note.userInfo else { return nil }
        var names: Set<String>?
        for key in [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers] {
            guard let ids = info[key.rawValue] as? [PersistentIdentifier] else { continue }
            names = (names ?? []).union(ids.map(\.entityName))
        }
        return names
    }
}

extension UserSettings {
    /// The SwiftData entity name (`PersistentIdentifier.entityName`).
    nonisolated static let entityName = "UserSettings"
}
