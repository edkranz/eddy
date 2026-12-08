import Foundation

/// What a bug report carries besides the user's words: the app and device, the screen, the live workout, sync and
/// settings, and the breadcrumb trail. Captured when the report opens (`TelemetryCollector`), before the report sheet
/// covers the screen. Sent as JSON with snake_case keys, at most `maxBytes`. Never holds tokens, API keys, email or
/// health values. The issue the server opens shows `screen`, `action`, `app`, `device` (model, os, locale, timezone),
/// `active_workout` and the last breadcrumbs readably; the rest goes in its JSON block.
struct BugTelemetry: Codable, Equatable, Sendable {
    enum Trigger: String, Codable, Sendable {
        case swipe, shake, settings
    }

    struct AppInfo: Codable, Equatable, Sendable {
        var version: String
        var build: String
        var bundleId: String
        var debugBuild: Bool
    }

    struct Device: Codable, Equatable, Sendable {
        /// `iPhone17,1`; the simulated model's on the Simulator.
        var model: String
        var simulator: Bool
        /// `iOS 26.2`.
        var os: String
        var locale: String
        var timezone: String
        /// What the screen draws: `light` or `dark`.
        var interfaceStyle: String
        /// Settings › Appearance: `book`, `light`, `dark` or `system`.
        var appearance: String
        /// `L` by default; `AccessibilityM` and up are the accessibility sizes.
        var dynamicType: String
        var lowPowerMode: Bool
        /// `wifi`, `cellular`, `wired`, `other`, `offline`, or `unknown` before the first reading.
        var network: String
        var freeDiskMb: Int?
    }

    struct Navigation: Codable, Equatable, Sendable {
        var selectedTab: String?
        /// Every tagged screen still up, oldest first (`screen` is the last).
        var visible: [String]
        /// View controllers presented over the window's root (sheets, covers).
        var presentedDepth: Int
        var liveWorkoutShown: Bool
    }

    struct Rest: Codable, Equatable, Sendable {
        var running: Bool
        var paused: Bool
        var remainingS: Int
        var totalS: Int
    }

    struct Hold: Codable, Equatable, Sendable {
        /// `countdown`, `holding` or `switching`.
        var phase: String
        var setId: String?
        var segment: Int
        var segments: Int
        var exercise: String
    }

    struct LiveActivity: Codable, Equatable, Sendable {
        /// Settings › Notifications › Live Activity.
        var enabledInSettings: Bool
        /// iOS allows Live Activities for Eddy.
        var allowedBySystem: Bool
        var active: Bool
        var id: String?
    }

    /// A set's state, not its numbers: no loads or reps.
    struct WorkoutSet: Codable, Equatable, Sendable {
        /// `normal`, `warmup`, …
        var type: String
        var side: String?
        var done: Bool
        var skipped: Bool
    }

    struct WorkoutExercise: Codable, Equatable, Sendable {
        var name: String
        var superset: String?
        var sets: [WorkoutSet]
    }

    struct Workout: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var startedAt: Date
        var elapsedS: Int
        var plannedWorkoutId: String?
        var minimised: Bool
        var exercises: [WorkoutExercise]
        var setsDone: Int
        var setsTotal: Int
        var setsSkipped: Int
        /// The set the cursor (or a running hold) is on: its exercise, the exercise's index, and the set's label.
        var currentExercise: String?
        var currentExerciseIndex: Int?
        var currentSet: String?
        var supersets: [String]
        var rest: Rest
        var hold: Hold?
        var liveActivity: LiveActivity
    }

    struct Sync: Codable, Equatable, Sendable {
        var signedIn: Bool
        var syncing: Bool
        var lastSyncedAt: Date?
        var lastError: String?
        var pendingChanges: Int
        var rejectedChanges: Int
    }

    struct Settings: Codable, Equatable, Sendable {
        var units: String
        var timeZone: String
        var tracksRir: Bool
        var defaultRestS: Int
        var holdCountdownS: Int
        var notifications: String
        var notificationPermission: String
        var restAlert: String
        var workoutLiveActivity: Bool
        var sounds: Bool
        var haptics: Bool
        var shakeToReport: Bool
    }

    var capturedAt: Date
    var trigger: Trigger
    /// The screen on top when the report opened (`ScreenTracker.current`).
    var screen: String?
    /// What the user did last: the newest breadcrumb that isn't a screen or the app's.
    var action: String?
    var app: AppInfo
    var device: Device
    var navigation: Navigation
    var activeWorkout: Workout?
    var sync: Sync
    var settings: Settings
    var breadcrumbs: [Breadcrumb]
    /// Breadcrumbs dropped, oldest first, to keep the report within `maxBytes`.
    var breadcrumbsTrimmed: Int?

    /// The server's limit on the serialized telemetry.
    static let maxBytes = 64 * 1024

    /// snake_case keys, ISO 8601 dates, sorted keys: the request body (`BugReportRequest`) uses the same encoder, so the
    /// size measured here is the size sent.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// This telemetry with the oldest breadcrumbs dropped until it encodes to at most `limit` bytes (or none are left).
    func trimmed(toFit limit: Int = maxBytes) -> BugTelemetry {
        let encoder = Self.makeEncoder()
        var out = self
        while out.breadcrumbs.count > 0, ((try? encoder.encode(out).count) ?? .max) > limit {
            // A quarter at a time (at least one): a 60-crumb trail fits in a few encodes.
            let drop = max(1, out.breadcrumbs.count / 4)
            out.breadcrumbs.removeFirst(min(drop, out.breadcrumbs.count))
            out.breadcrumbsTrimmed = (out.breadcrumbsTrimmed ?? 0) + drop
        }
        return out
    }

    func encoded() throws -> Data {
        try Self.makeEncoder().encode(self)
    }
}

// MARK: - What's sent

extension BugTelemetry {
    struct Row: Hashable, Sendable {
        let key: String
        let value: String
    }

    struct Section: Hashable, Sendable {
        let title: String
        let rows: [Row]
    }

    static let sectionOrder = ["app", "device", "navigation", "active_workout", "sync", "settings"]

    /// The report sheet's "What's sent": every field as it goes over the wire (the encoded JSON, flattened to
    /// `rest.remaining_s` style keys), then the breadcrumbs as `time  kind  message` lines.
    func sections(timeZone: TimeZone = .current) -> [Section] {
        guard let data = try? encoded(),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        var out: [Section] = []
        out.append(Section(title: "report", rows: [
            Row(key: "captured_at", value: Self.text(root["captured_at"])),
            Row(key: "trigger", value: Self.text(root["trigger"])),
            Row(key: "screen", value: Self.text(root["screen"])),
            Row(key: "action", value: Self.text(root["action"])),
        ]))
        for name in Self.sectionOrder {
            guard let object = root[name] as? [String: Any] else { continue }
            out.append(Section(title: name, rows: Self.flatten(object)))
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.timeZone = timeZone
        var crumbs = breadcrumbs.map {
            Row(key: formatter.string(from: $0.at), value: "\($0.kind.rawValue)  \($0.message)")
        }
        if let trimmed = breadcrumbsTrimmed { crumbs.insert(Row(key: "trimmed", value: "\(trimmed) older"), at: 0) }
        out.append(Section(title: "breadcrumbs", rows: crumbs))
        return out
    }

    /// Objects nest as `a.b`; a list of objects (exercises, sets) as `a.0.b`, an object of plain values on one row.
    private static func flatten(_ object: [String: Any], prefix: String = "") -> [Row] {
        object.keys.sorted().flatMap { key -> [Row] in
            let path = prefix.isEmpty ? key : "\(prefix).\(key)"
            if let nested = object[key] as? [String: Any] { return flatten(nested, prefix: path) }
            if let list = object[key] as? [[String: Any]], !list.isEmpty {
                return list.enumerated().flatMap { index, element -> [Row] in
                    let isFlat = element.values.allSatisfy { !($0 is [String: Any]) && !($0 is [[String: Any]]) }
                    guard isFlat else { return flatten(element, prefix: "\(path).\(index)") }
                    let line = element.keys.sorted().map { "\($0)=\(text(element[$0]))" }.joined(separator: " ")
                    return [Row(key: "\(path).\(index)", value: line)]
                }
            }
            return [Row(key: path, value: text(object[key]))]
        }
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "–"
        case let array as [Any]: return array.isEmpty ? "–" : array.map { text($0) }.joined(separator: ", ")
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): return number.boolValue ? "yes" : "no"
        case let value?: return "\(value)"
        }
    }
}
