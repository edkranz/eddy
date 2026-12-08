import Foundation

/// "Start for today" / "End for today" (issue #77): the athlete runs a GTG program on a day its weekdays skip, or stops
/// it on a day it runs. Kept on the device like `GTGHoldOverrides`: a one-day choice, no sync; the stored day expires
/// by itself.
enum GTGDayOverrides {
    enum Mode: String, Sendable { case start, end }

    static func key(_ programId: UUID) -> String { "eddy.gtg.dayOverride.\(programId.uuidString.lowercased())" }

    /// Set the override for local day `day` (YYYY-MM-DD); nil clears it.
    static func set(_ mode: Mode?, for programId: UUID, day: String, defaults: UserDefaults = .standard) {
        if let mode {
            defaults.set("\(day)|\(mode.rawValue)", forKey: key(programId))
        } else {
            defaults.removeObject(forKey: key(programId))
        }
    }

    /// The override in force on local day `day`, or nil (none stored, or one from another day).
    static func mode(_ programId: UUID, day: String, defaults: UserDefaults = .standard) -> Mode? {
        guard let raw = defaults.string(forKey: key(programId)) else { return nil }
        let parts = raw.split(separator: "|")
        guard parts.count == 2, parts[0] == day else { return nil }
        return Mode(rawValue: String(parts[1]))
    }
}
