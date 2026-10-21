import Foundation

/// Settings › Account: deletion, export and import of the whole account (docs/export-format.md).
protocol AccountDataAPI: Sendable {
    /// DELETE /v1/account with `{"confirm":"DELETE"}`. Permanent.
    func deleteAccount() async throws
    /// GET /v1/me: succeeds while the account exists; `APIError.unauthorized` once it is gone.
    func checkAccount() async throws
    /// GET /v1/account/export?contract=…: the document header and the first page cursor, as sent.
    func exportHead() async throws -> Data
    /// GET /v1/account/export?cursor=…: one page of rows and the next cursor, as sent.
    func exportPage(cursor: String) async throws -> Data
    /// POST /v1/account/import with one part of an export document (`AccountImportParts` limits).
    func importAccount(part: Data) async throws -> AccountImportSummary
    /// POST /v1/account/import/finish: works through what the import left for later. True when nothing is left.
    func finishImport() async throws -> Bool
}

extension APIClient: AccountDataAPI {
    func deleteAccount() async throws {
        _ = try await sendData(Endpoints.deleteAccount())
    }
    func checkAccount() async throws {
        _ = try await sendData(Endpoints.me())
    }
    func exportHead() async throws -> Data {
        try await sendData(Endpoints.exportAccount(cursor: nil))
    }
    func exportPage(cursor: String) async throws -> Data {
        try await sendData(Endpoints.exportAccount(cursor: cursor))
    }
    func importAccount(part: Data) async throws -> AccountImportSummary {
        try await send(Endpoints.importAccount(part))
    }
    func finishImport() async throws -> Bool {
        struct Done: Decodable, Sendable { let done: Bool }
        return try await send(Endpoints.finishImport(), as: Done.self).done
    }
}

extension Endpoints {
    static func deleteAccount() -> Endpoint {
        Endpoint(method: .delete, path: "/v1/account", body: Data(#"{"confirm":"DELETE"}"#.utf8), contentType: "application/json")
    }

    /// The first request names the app's export contract (the cursor carries it after that), so the server sends
    /// only sections `AccountExportFormat.sections` knows (docs/export-format.md "Export contracts").
    static func exportAccount(cursor: String?) -> Endpoint {
        let query = cursor.map { [URLQueryItem(name: "cursor", value: $0)] }
            ?? [URLQueryItem(name: "contract", value: String(AccountExportFormat.contract))]
        return Endpoint(method: .get, path: "/v1/account/export", query: query)
    }

    static func importAccount(_ part: Data) -> Endpoint {
        Endpoint(method: .post, path: "/v1/account/import", body: part, contentType: "application/json")
    }

    static func finishImport() -> Endpoint {
        Endpoint(method: .post, path: "/v1/account/import/finish")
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
    /// The server left work for later (duplicate activities, run matching): POST /v1/account/import/finish does it.
    /// Optional on the wire: nil reads as false.
    var followups: Bool?

    enum CodingKeys: String, CodingKey {
        case sections, totals, errors, followups
        case errorsTruncated = "errors_truncated"
    }

    /// The server lists at most this many errors per answer; the sum keeps the same cap.
    static let maxErrors = 100

    var needsFinish: Bool { followups == true }

    func adding(_ other: AccountImportSummary) -> AccountImportSummary {
        var out = self
        for (name, counts) in other.sections { out.sections[name, default: Counts()] = out.sections[name, default: Counts()] + counts }
        out.totals = totals + other.totals
        let room = max(0, Self.maxErrors - errors.count)
        out.errors = errors + other.errors.prefix(room)
        out.errorsTruncated = errorsTruncated || other.errorsTruncated || other.errors.count > room
        out.followups = needsFinish || other.needsFinish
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

/// The export file's format and the server's import limits, mirrored from the backend
/// (`backend/src/account/format.ts`; `AccountDataTests` checks them against `EddyTests/Fixtures/account-export.json`,
/// which `pnpm -C backend sync-tables:export` writes).
enum AccountExportFormat {
    static let format = "eddy-export"
    static let version = 1
    /// The export contract the app sends: the server sends exactly the sections below (an app from before contracts
    /// sends none and gets the sections up to `hevy_exercise_map`).
    static let contract = 2
    /// The keys before the sections, in file order.
    static let headerKeys = ["format", "version", "exported_at", "user", "settings"]
    /// The sections after `settings`, in file and import order: rows that others point at come first.
    static let sections = [
        "equipment_profiles", "exercises", "foods", "routine_folders", "routines", "workouts", "workout_exercises", "sets",
        "body_measurements", "progress_photos", "user_muscle_overrides", "user_skill_goals", "skill_measurements",
        "activities", "planned_workouts", "gtg_programs", "gtg_sets", "food_logs", "saved_meals",
        "user_exercise_settings", "hevy_exercise_map", "weekly_schedule_slots", "limitations", "coach_tasks",
    ]
    /// Rows one import request may carry (settings and Hevy matches count).
    static let partRows = 500
    /// Lower per-request limits for sections whose rows cost the server more (routine and plan docs).
    static let sectionPartRows = ["routines": 200, "planned_workouts": 200]
    /// The import request body limit.
    static let partBytes = 2 * 1024 * 1024
}

/// Splits an export file into documents the server takes in one request each (docs/export-format.md "Large files"):
/// every part repeats `format`, `version` and `exported_at`, settings go in the first, and sections keep the file's
/// dependency order so a row's references are imported before it. Runs off the main actor (`split(_:)`): a big file
/// is tens of MB of JSON.
enum AccountImportParts {
    enum ReadError: Error, Equatable {
        case notAnExport
        case unsupportedVersion(Int?)
        /// Top-level keys this version of the format does not define (the server refuses them too).
        case unknownSections([String])

        var message: String {
            switch self {
            case .notAnExport: "This isn't an Eddy export file."
            case .unsupportedVersion: "This export is from a newer version of Eddy. Update the app, then try again."
            case .unknownSections: "This export has data this version of Eddy can't read. Update the app, then try again."
            }
        }
    }

    /// Reads and splits `data` on a background thread.
    @concurrent
    static func split(_ data: Data) async throws -> [Data] {
        try splitNow(data)
    }

    static func splitNow(_ data: Data, maxRows: Int = AccountExportFormat.partRows,
                         sectionRows: [String: Int] = AccountExportFormat.sectionPartRows,
                         maxBytes: Int = AccountExportFormat.partBytes) throws -> [Data] {
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              doc["format"] as? String == AccountExportFormat.format else { throw ReadError.notAnExport }
        guard let v = doc["version"] as? Int, v == AccountExportFormat.version else {
            throw ReadError.unsupportedVersion(doc["version"] as? Int)
        }
        let known = Set(AccountExportFormat.headerKeys + AccountExportFormat.sections)
        let unknown = doc.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else { throw ReadError.unknownSections(unknown) }

        let header: [String: Any] = ["format": AccountExportFormat.format, "version": AccountExportFormat.version,
                                     "exported_at": doc["exported_at"] ?? NSNull()]
        let sections = AccountExportFormat.sections.compactMap { name -> (String, [Any])? in
            guard let rows = doc[name] as? [Any], !rows.isEmpty else { return nil }
            return (name, rows)
        }
        let settings = doc["settings"] as? [String: Any]
        return try serialise(header: header, settings: settings, sections: sections, maxRows: maxRows,
                             sectionRows: sectionRows, maxBytes: maxBytes)
    }

    /// Parts of at most `maxRows` rows (and `sectionRows` of a section). A part over `maxBytes` is split again with
    /// half the rows; a single row over it is sent as it is, and the server says it is too large.
    private static func serialise(header: [String: Any], settings: [String: Any]?, sections: [(String, [Any])],
                                  maxRows: Int, sectionRows: [String: Int], maxBytes: Int) throws -> [Data] {
        var out: [Data] = []
        for part in plan(header: header, settings: settings, sections: sections, maxRows: maxRows, sectionRows: sectionRows) {
            let data = try JSONSerialization.data(withJSONObject: part.doc)
            if data.count > maxBytes, part.rows > 1 {
                out += try serialise(header: header, settings: part.doc["settings"] as? [String: Any],
                                     sections: part.sections, maxRows: max(1, part.rows / 2), sectionRows: sectionRows,
                                     maxBytes: maxBytes)
            } else {
                out.append(data)
            }
        }
        return out
    }

    private struct Part {
        var doc: [String: Any]
        var sections: [(String, [Any])] = []
        var rows = 0
    }

    private static func plan(header: [String: Any], settings: [String: Any]?, sections: [(String, [Any])],
                             maxRows: Int, sectionRows: [String: Int]) -> [Part] {
        var parts: [Part] = []
        var current = Part(doc: header)
        func flush() {
            if current.rows > 0 { parts.append(current) }
            current = Part(doc: header)
        }
        if let settings {
            current.doc["settings"] = settings
            current.rows = 1
        }
        for (section, rows) in sections {
            var remaining = rows[...]
            let cap = min(maxRows, sectionRows[section] ?? maxRows)
            var inPart = 0
            while !remaining.isEmpty {
                if current.rows == maxRows || inPart == cap {
                    flush()
                    inPart = 0
                }
                let take = min(maxRows - current.rows, cap - inPart, remaining.count)
                let slice = Array(remaining.prefix(take))
                current.doc[section] = ((current.doc[section] as? [Any]) ?? []) + slice
                if let i = current.sections.firstIndex(where: { $0.0 == section }) {
                    current.sections[i].1 += slice
                } else {
                    current.sections.append((section, slice))
                }
                remaining = remaining.dropFirst(take)
                current.rows += take
                inPart += take
            }
        }
        flush()
        if parts.isEmpty { parts.append(Part(doc: header)) }
        return parts
    }
}

/// Writes the export file from GET /v1/account/export's pages (docs/export-format.md "Export"), off the main actor,
/// one page in memory at a time. The server keeps each body's payload last (`{"document":{…},"next":…}` and
/// `{"section":…,"rows":[…],"next":…}`), so the document header and each page's rows are copied into the file as sent:
/// the file is byte for byte what the server wrote, and nothing is parsed into objects and written out again.
enum AccountExportWriter {
    enum WriteError: Error, Equatable {
        /// A body that is not what the server sends (cut off, or not this format): never a file that misses rows.
        case malformed
    }

    private struct Head: Decodable { let next: String }
    private struct Page: Decodable {
        let section: String?
        let next: String?
    }

    /// Downloads every page and writes the document to `url` (replacing it), readable only while the iPhone is
    /// unlocked. Removes the file again when anything fails.
    @concurrent
    static func write(api: any AccountDataAPI, to url: URL) async throws {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        guard fm.createFile(atPath: url.path(percentEncoded: false), contents: nil,
                            attributes: [.protectionKey: FileProtectionType.complete]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try await assemble(api: api) { try handle.write(contentsOf: $0) }
        } catch {
            try? fm.removeItem(at: url)
            throw error
        }
    }

    /// The document, piece by piece, to `emit`, on the caller's actor (`write` calls it from no actor).
    static func assemble(api: any AccountDataAPI, isolation: isolated (any Actor)? = #isolation,
                         emit: (Data) throws -> Void) async throws {
        let headBody = try await api.exportHead()
        guard let head = try? JSONDecoder().decode(Head.self, from: headBody),
              let document = payload(headBody, after: #"{"document":"#, before: #","next":"#),
              document.first == UInt8(ascii: "{"), document.last == UInt8(ascii: "}") else { throw WriteError.malformed }
        try emit(document.dropLast())   // the sections follow inside the same object

        let order = AccountExportFormat.sections
        var written = 0          // sections whose array is closed
        var open: String?        // the section whose array is open
        var openHasRows = false
        func close() throws {
            if open != nil { try emit(Data("]".utf8)); written += 1 }
            open = nil
        }
        var cursor: String? = head.next
        while let next = cursor {
            let body = try await api.exportPage(cursor: next)
            guard let page = try? JSONDecoder().decode(Page.self, from: body),
                  let rows = payload(body, after: #""rows":"#, before: #","next":"#),
                  rows.first == UInt8(ascii: "["), rows.last == UInt8(ascii: "]") else { throw WriteError.malformed }
            if let section = page.section {
                if section != open {
                    // Sections arrive in file order; the ones a page never named are empty.
                    guard let index = order.firstIndex(of: section), index >= written + (open == nil ? 0 : 1) else {
                        throw WriteError.malformed
                    }
                    try close()
                    while written < index { try emit(Data(#","\#(order[written])":[]"#.utf8)); written += 1 }
                    try emit(Data(#","\#(section)":["#.utf8))
                    open = section
                    openHasRows = false
                }
                let inner = rows.dropFirst().dropLast()
                if !inner.isEmpty {
                    if openHasRows { try emit(Data(",".utf8)) }
                    try emit(inner)
                    openHasRows = true
                }
            }
            cursor = page.next
        }
        try close()
        while written < order.count { try emit(Data(#","\#(order[written])":[]"#.utf8)); written += 1 }
        try emit(Data("}".utf8))
    }

    /// The bytes of `body` after its first `prefix` and before its last `suffix`, or nil when either is missing.
    static func payload(_ body: Data, after prefix: String, before suffix: String) -> Data? {
        guard let start = body.firstRange(of: Data(prefix.utf8)), let end = body.lastRange(of: Data(suffix.utf8)),
              start.upperBound <= end.lowerBound else { return nil }
        return body[start.upperBound..<end.lowerBound]
    }
}
