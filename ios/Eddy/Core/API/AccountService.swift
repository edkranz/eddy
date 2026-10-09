import Foundation

/// Settings › Account: deletion, export and import of the whole account (docs/export-format.md).
protocol AccountDataAPI: Sendable {
    /// DELETE /v1/account with `{"confirm":"DELETE"}`. Permanent.
    func deleteAccount() async throws
    /// GET /v1/account/export: the export document, as sent.
    func exportAccount() async throws -> Data
    /// POST /v1/account/import with one part of an export document (at most `AccountImportParts.maxRows` rows).
    func importAccount(part: Data) async throws -> AccountImportSummary
}

extension APIClient: AccountDataAPI {
    func deleteAccount() async throws {
        _ = try await sendData(Endpoints.deleteAccount())
    }
    func exportAccount() async throws -> Data {
        try await sendData(Endpoints.exportAccount())
    }
    func importAccount(part: Data) async throws -> AccountImportSummary {
        try await send(Endpoints.importAccount(part))
    }
}

extension Endpoints {
    static func deleteAccount() -> Endpoint {
        Endpoint(method: .delete, path: "/v1/account", body: Data(#"{"confirm":"DELETE"}"#.utf8), contentType: "application/json")
    }

    static func exportAccount() -> Endpoint {
        Endpoint(method: .get, path: "/v1/account/export")
    }

    static func importAccount(_ part: Data) -> Endpoint {
        Endpoint(method: .post, path: "/v1/account/import", body: part, contentType: "application/json")
    }
}

/// POST /v1/account/import's answer, added up over the parts of one file.
struct AccountImportSummary: Decodable, Equatable, Sendable {
    struct Counts: Decodable, Equatable, Sendable {
        var received = 0
        var applied = 0
        var skipped = 0
        var rejected = 0

        static func + (a: Counts, b: Counts) -> Counts {
            Counts(received: a.received + b.received, applied: a.applied + b.applied, skipped: a.skipped + b.skipped,
                   rejected: a.rejected + b.rejected)
        }
    }

    struct RowError: Decodable, Equatable, Sendable {
        var section: String
        var id: String
        var reason: String
    }

    var sections: [String: Counts] = [:]
    var totals = Counts()
    var errors: [RowError] = []
    var errorsTruncated = false

    enum CodingKeys: String, CodingKey {
        case sections, totals, errors
        case errorsTruncated = "errors_truncated"
    }

    /// The server lists at most this many errors per answer; the sum keeps the same cap.
    static let maxErrors = 100

    func adding(_ other: AccountImportSummary) -> AccountImportSummary {
        var out = self
        for (name, counts) in other.sections { out.sections[name, default: Counts()] = out.sections[name, default: Counts()] + counts }
        out.totals = totals + other.totals
        let room = max(0, Self.maxErrors - errors.count)
        out.errors = errors + other.errors.prefix(room)
        out.errorsTruncated = errorsTruncated || other.errorsTruncated || other.errors.count > room
        return out
    }

    /// "412 rows imported, 3 already up to date." plus the refused rows, for the Account card.
    var message: String {
        var parts = ["\(totals.applied) \(totals.applied == 1 ? "row" : "rows") imported"]
        if totals.skipped > 0 { parts.append("\(totals.skipped) already up to date") }
        if totals.rejected > 0 { parts.append("\(totals.rejected) refused") }
        return parts.joined(separator: ", ") + "."
    }
}

/// Splits an export file into documents the server takes in one request each (docs/export-format.md "Large files"):
/// every part repeats `format`, `version` and `exported_at`, settings go in the first, and sections keep the file's
/// dependency order so a row's references are imported before it.
enum AccountImportParts {
    static let maxRows = 1000
    static let format = "eddy-export"
    static let version = 1
    /// The server's import order (backend/src/account/format.ts ROW_SECTIONS), then the Hevy matches.
    static let sectionOrder = [
        "equipment_profiles", "exercises", "foods", "routine_folders", "routines", "workouts", "workout_exercises", "sets",
        "body_measurements", "progress_photos", "user_muscle_overrides", "user_skill_goals", "skill_measurements",
        "activities", "planned_workouts", "gtg_programs", "gtg_sets", "food_logs", "saved_meals", "hevy_exercise_map",
    ]

    enum ReadError: Error, Equatable {
        case notAnExport
        case unsupportedVersion(Int?)

        var message: String {
            switch self {
            case .notAnExport: "This isn't an Eddy export file."
            case .unsupportedVersion: "This export is from a newer version of Eddy. Update the app, then try again."
            }
        }
    }

    static func split(_ data: Data, maxRows: Int = maxRows) throws -> [Data] {
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              doc["format"] as? String == format else { throw ReadError.notAnExport }
        guard let v = doc["version"] as? Int, v == version else { throw ReadError.unsupportedVersion(doc["version"] as? Int) }

        let header: [String: Any] = ["format": format, "version": version, "exported_at": doc["exported_at"] ?? NSNull()]
        var parts: [[String: Any]] = []
        var current = header
        var rows = 0
        func flush() {
            if rows > 0 { parts.append(current) }
            current = header
            rows = 0
        }
        if let settings = doc["settings"] as? [String: Any] {
            current["settings"] = settings
            rows = 1
        }
        // Unknown array sections (a newer file of the same version) go last; the server ignores what it doesn't read.
        let extra = doc.keys.filter { !sectionOrder.contains($0) && doc[$0] is [Any] }.sorted()
        for section in sectionOrder + extra {
            guard var remaining = doc[section] as? [Any], !remaining.isEmpty else { continue }
            while !remaining.isEmpty {
                if rows == maxRows { flush() }
                let take = min(maxRows - rows, remaining.count)
                current[section] = ((current[section] as? [Any]) ?? []) + remaining.prefix(take)
                remaining.removeFirst(take)
                rows += take
            }
        }
        flush()
        if parts.isEmpty { parts.append(header) }
        return try parts.map { try JSONSerialization.data(withJSONObject: $0) }
    }
}
