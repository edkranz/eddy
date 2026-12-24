import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// The backend's export format and import limits, exported by `pnpm -C backend sync-tables:export` (a backend test
/// keeps the file current).
private struct AccountExportContract: Decodable {
    let format: String
    let version: Int
    let exportContract: Int
    let headerKeys: [String]
    let sections: [String]
    let exportOnlySections: [String]
    let importPartRows: Int
    let importSectionPartRows: [String: Int]
    let importPartBytes: Int

    enum CodingKeys: String, CodingKey {
        case format, version, sections
        case headerKeys = "header_keys"
        case exportContract = "export_contract"
        case exportOnlySections = "export_only_sections"
        case importPartRows = "import_part_rows"
        case importSectionPartRows = "import_section_part_rows"
        case importPartBytes = "import_part_bytes"
    }

    static func load() throws -> AccountExportContract {
        let url = try #require(Bundle(for: AccountFixtureToken.self).url(forResource: "account-export", withExtension: "json"))
        return try JSONDecoder().decode(AccountExportContract.self, from: Data(contentsOf: url))
    }
}

private final class AccountFixtureToken {}

/// Settings › Account: the export file's assembly and parts, the summary, the model's three actions, and the device
/// after a deletion (docs/export-format.md).
@MainActor
struct AccountDataTests {
    // MARK: - The contract

    @Test func theAppsFormatAndLimitsAreTheServers() throws {
        let contract = try AccountExportContract.load()
        #expect(AccountExportFormat.format == contract.format)
        #expect(AccountExportFormat.version == contract.version)
        // The app sends the contract whose sections it knows, so the server sends every section in `sections`.
        #expect(AccountExportFormat.contract == contract.exportContract)
        #expect(AccountExportFormat.headerKeys == contract.headerKeys)
        #expect(AccountExportFormat.sections == contract.sections)
        #expect(AccountExportFormat.partRows == contract.importPartRows)
        #expect(AccountExportFormat.sectionPartRows == contract.importSectionPartRows)
        #expect(AccountExportFormat.partBytes == contract.importPartBytes)
        #expect(contract.exportOnlySections.allSatisfy { contract.sections.contains($0) })
    }

    // MARK: - Splitting a file into parts

    private func document(_ sections: [String: Int], settings: Bool = true, version: Int = 1, extra: [String: Any] = [:]) -> Data {
        var doc: [String: Any] = ["format": "eddy-export", "version": version, "exported_at": "2026-10-09T08:00:00.000Z",
                                  "user": ["id": "u"]]
        if settings { doc["settings"] = ["units": "metric"] }
        for (name, count) in sections { doc[name] = (0..<count).map { ["id": "\(name)-\($0)", "updated_at": "x"] } }
        doc.merge(extra) { $1 }
        return try! JSONSerialization.data(withJSONObject: doc)
    }

    private func decode(_ part: Data) -> [String: Any] {
        (try! JSONSerialization.jsonObject(with: part)) as! [String: Any]
    }

    private func rows(_ part: [String: Any]) -> Int {
        part.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } + (part["settings"] == nil ? 0 : 1)
    }

    /// Rows of `section` in each part.
    private func counts(_ parts: [[String: Any]], _ section: String) -> [Int] {
        parts.map { ($0[section] as? [Any])?.count ?? 0 }
    }

    @Test func aSmallFileIsOnePartWithoutTheUser() async throws {
        let parts = try await AccountImportParts.split(document(["workouts": 2, "sets": 5]))
        #expect(parts.count == 1)
        let part = decode(parts[0])
        #expect(part["format"] as? String == "eddy-export")
        #expect(part["version"] as? Int == 1)
        #expect(part["user"] == nil)
        #expect((part["settings"] as? [String: Any])?["units"] as? String == "metric")
        #expect((part["sets"] as? [Any])?.count == 5)
    }

    @Test func aLargeFileIsSplitIntoPartsInImportOrder() throws {
        let data = document(["sets": 1500, "workouts": 300, "exercises": 10, "planned_workouts": 40, "activities": 60])
        let parts = try AccountImportParts.splitNow(data, maxRows: 1000).map(decode)
        #expect(parts.count == 2)
        #expect(parts.allSatisfy { rows($0) <= 1000 && $0["format"] as? String == "eddy-export" && $0["exported_at"] != nil })
        #expect(parts.map(rows).reduce(0, +) == 1911)
        #expect(parts[0]["settings"] != nil && parts[1]["settings"] == nil)
        // Every row once, in the server's order: exercises and workouts before sets, activities before plans.
        let ids = parts.flatMap { part in
            AccountExportFormat.sections.flatMap { (part[$0] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
        }
        #expect(Set(ids).count == 1910)
        #expect(ids.firstIndex(of: "exercises-9")! < ids.firstIndex(of: "sets-0")!)
        #expect(ids.firstIndex(of: "workouts-299")! < ids.firstIndex(of: "sets-0")!)
        #expect(ids.firstIndex(of: "activities-59")! < ids.firstIndex(of: "planned_workouts-0")!)
    }

    @Test func partsKeepTheServersLimitsPerSection() async throws {
        let parts = try await AccountImportParts.split(document(["routines": 450, "sets": 600], settings: false)).map(decode)
        let routines = AccountExportFormat.sectionPartRows["routines"]!
        let sizes = parts.map(rows)
        let routineCounts = counts(parts, "routines")
        #expect(sizes.allSatisfy { $0 <= AccountExportFormat.partRows })
        #expect(routineCounts.allSatisfy { $0 <= routines })
        #expect(routineCounts.reduce(0, +) == 450)
        #expect(counts(parts, "sets").reduce(0, +) == 600)
    }

    @Test func aPartOverTheByteLimitIsSplitAgain() throws {
        let big = String(repeating: "x", count: 1000)
        var doc: [String: Any] = ["format": "eddy-export", "version": 1]
        doc["routine_folders"] = (0..<40).map { ["id": "f\($0)", "updated_at": "x", "name": big] }
        let parts = try AccountImportParts.splitNow(try JSONSerialization.data(withJSONObject: doc), maxBytes: 10_000)
        #expect(parts.count > 1)
        let bytes = parts.map(\.count)
        #expect(bytes.allSatisfy { $0 <= 10_000 })
        #expect(counts(parts.map(decode), "routine_folders").reduce(0, +) == 40)
    }

    @Test func refusesFilesThatAreNotAnEddyExport() {
        #expect(throws: AccountImportParts.ReadError.notAnExport) { try AccountImportParts.splitNow(Data("not json".utf8)) }
        #expect(throws: AccountImportParts.ReadError.notAnExport) {
            try AccountImportParts.splitNow(Data(#"{"format":"hevy","version":1}"#.utf8))
        }
        #expect(throws: AccountImportParts.ReadError.unsupportedVersion(2)) {
            try AccountImportParts.splitNow(document([:], version: 2))
        }
        // The server refuses sections it doesn't define, so the app doesn't send them (or drop them silently).
        #expect(throws: AccountImportParts.ReadError.unknownSections(["workout"])) {
            try AccountImportParts.splitNow(document(["sets": 1], extra: ["workout": []]))
        }
    }

    // MARK: - Summary

    @Test func summariesAddUpAcrossParts() {
        let a = AccountImportSummary(sections: ["sets": .init(received: 3, applied: 2, skipped: 1, rejected: 0)],
                                     totals: .init(received: 3, applied: 2, skipped: 1, rejected: 0))
        let b = AccountImportSummary(sections: ["sets": .init(received: 2, applied: 1, skipped: 0, rejected: 1)],
                                     totals: .init(received: 2, applied: 1, skipped: 0, rejected: 1),
                                     errors: [.init(section: "sets", id: "s1", reason: "invalid_id")], followups: true)
        let sum = AccountImportSummary().adding(a).adding(b)
        #expect(sum.sections["sets"] == .init(received: 5, applied: 3, skipped: 1, rejected: 1))
        #expect(sum.totals == .init(received: 5, applied: 3, skipped: 1, rejected: 1))
        #expect(sum.errors.count == 1)
        #expect(sum.needsFinish)
        #expect(sum.message == "3 rows imported, 1 already up to date, 1 refused.")
        #expect(AccountImportSummary().message == "0 rows imported.")
        #expect(!AccountImportSummary().adding(a).needsFinish)
    }

    @Test func decodesTheServerSummary() throws {
        let body = #"{"sections":{"workouts":{"received":1,"applied":1,"skipped":0,"rejected":0}},"totals":{"received":1,"applied":1,"skipped":0,"rejected":0},"errors":[],"errors_truncated":false,"followups":true}"#
        let summary = try JSONDecoder().decode(AccountImportSummary.self, from: Data(body.utf8))
        #expect(summary.sections["workouts"]?.applied == 1)
        #expect(summary.errorsTruncated == false)
        #expect(summary.needsFinish)
    }

    // MARK: - Fakes

    private final class FakeAccountAPI: AccountDataAPI, @unchecked Sendable {
        var head = Data(#"{"document":{"format":"eddy-export","version":1,"exported_at":"2026-10-09T08:00:00.000Z","user":{"id":"u"},"settings":{"units":"metric"}},"next":"c1"}"#.utf8)
        var pages: [String: String] = [
            "c1": #"{"section":"exercises","rows":[{"id":"e1","name":"Row","bw_factor":0.6}],"next":"c2"}"#,
            "c2": #"{"section":"sets","rows":[{"id":"s1","weight_kg":81.4},{"id":"s2","weight_kg":0.1}],"next":"c3"}"#,
            "c3": #"{"section":"sets","rows":[{"id":"s3","weight_kg":100}],"next":"c4"}"#,
            "c4": #"{"section":"hevy_exercise_map","rows":[{"hevy_name":"A \"next\":1","exercise_id":"e1"}],"next":"c5"}"#,
            "c5": #"{"section":null,"rows":[],"next":null}"#,
        ]
        var failWith: APIError?
        var deleteError: APIError?
        var deletes = 0
        var parts: [Data] = []
        var followups = false
        var finishCalls = 0
        var finishesNeeded = 3

        func deleteAccount() async throws {
            deletes += 1
            if let deleteError { throw deleteError }
        }
        func checkAccount() async throws {}
        func exportHead() async throws -> Data {
            if let failWith { throw failWith }
            return head
        }
        func exportPage(cursor: String) async throws -> Data {
            if let failWith { throw failWith }
            return Data((pages[cursor] ?? "").utf8)
        }
        func importAccount(part: Data) async throws -> AccountImportSummary {
            if let failWith { throw failWith }
            parts.append(part)
            let rows = (try JSONSerialization.jsonObject(with: part) as? [String: Any])?.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } ?? 0
            let counts = AccountImportSummary.Counts(received: rows, applied: rows, skipped: 0, rejected: 0)
            return AccountImportSummary(sections: ["sets": counts], totals: counts, followups: followups)
        }
        func finishImport() async throws -> Bool {
            finishCalls += 1
            return finishCalls >= finishesNeeded
        }
    }

    private final class FakeHost: AccountDeletionHost {
        var accountDeletionPending = false
        let events: Locked<[String]>
        init(events: Locked<[String]>) { self.events = events }

        func beginAccountDeletion() async {
            accountDeletionPending = true
            events.mutate { $0.append("paused") }
        }
        func endAccountDeletion(notDeleted: Bool) {
            if notDeleted { accountDeletionPending = false }
            events.mutate { $0.append(notDeleted ? "resumed" : "resumed, still pending") }
        }
        func finishAccountDeletion() async {
            accountDeletionPending = false
            events.mutate { $0.append("wiped") }
        }
    }

    private func model(_ api: FakeAccountAPI, events: Locked<[String]>, host: FakeHost? = nil, directory: URL) -> AccountDataModel {
        AccountDataModel(api: api,
                         syncFirst: { events.mutate { $0.append("push") } },
                         syncAfterImport: { events.mutate { $0.append("pull") } },
                         host: host ?? FakeHost(events: events),
                         directory: directory)
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "account-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Export

    @Test func theExportIsAssembledFromThePagesAsSent() async throws {
        let api = FakeAccountAPI()
        var out = Data()
        try await AccountExportWriter.assemble(api: api) { out.append(contentsOf: $0) }
        let text = try #require(String(data: out, encoding: .utf8))
        // The header and the rows byte for byte as the server wrote them; every section, in order, empty ones too.
        #expect(text.hasPrefix(#"{"format":"eddy-export","version":1,"exported_at":"2026-10-09T08:00:00.000Z","user":{"id":"u"},"settings":{"units":"metric"},"equipment_profiles":[],"exercises":[{"id":"e1","name":"Row","bw_factor":0.6}],"foods":[]"#))
        #expect(text.contains(#""sets":[{"id":"s1","weight_kg":81.4},{"id":"s2","weight_kg":0.1},{"id":"s3","weight_kg":100}]"#))
        // Sections iOS has no model for (the Hevy matches, the weekly schedule, limitations, coach tasks) pass through.
        #expect(text.hasSuffix(#""saved_meals":[],"user_exercise_settings":[],"hevy_exercise_map":[{"hevy_name":"A \"next\":1","exercise_id":"e1"}],"weekly_schedule_slots":[],"limitations":[],"coach_tasks":[]}"#))
        let doc = try #require(try JSONSerialization.jsonObject(with: out) as? [String: Any])
        #expect(Set(doc.keys) == Set(AccountExportFormat.headerKeys + AccountExportFormat.sections))
        let keys = (AccountExportFormat.headerKeys + AccountExportFormat.sections).map { text.range(of: "\"\($0)\":")!.lowerBound }
        #expect(keys == keys.sorted())
    }

    @Test func exportSyncsFirstAndSavesADatedFile() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([]), dir = try scratch()
        let m = model(api, events: events, directory: dir)
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        await m.export(now: ISO8601.date(from: "2026-10-09T20:00:00.000Z")!, timeZone: sydney)
        #expect(events.value == ["push"])
        let file = try #require(m.exportedFile)
        #expect(file.url.lastPathComponent == "eddy-export-2026-10-10.json")
        #expect(file.url.lastPathComponent.hasPrefix(AccountDefaults.exportFilePrefix))
        #expect((try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])?["format"] as? String == "eddy-export")
        #expect(m.errorMessage == nil)
        #expect(m.activity == .idle)
    }

    @Test func aCutOffPageIsAnErrorNotAFile() async throws {
        let api = FakeAccountAPI(), dir = try scratch()
        api.pages["c3"] = #"{"section":"sets","rows":[{"id":"s3""#
        let m = model(api, events: Locked([]), directory: dir)
        await m.export(timeZone: TimeZone(identifier: "Australia/Sydney")!)
        #expect(m.exportedFile == nil)
        #expect(m.errorMessage == "The export was incomplete. Try again.")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)).isEmpty)
    }

    @Test func pagesOutOfOrderAreRefused() async throws {
        let api = FakeAccountAPI()
        api.pages["c3"] = #"{"section":"exercises","rows":[],"next":null}"#
        await #expect(throws: AccountExportWriter.WriteError.malformed) {
            try await AccountExportWriter.assemble(api: api) { _ in }
        }
    }

    @Test func anOfflineExportSaysSo() async throws {
        let api = FakeAccountAPI()
        api.failWith = .transport("offline")
        let m = model(api, events: Locked([]), directory: try scratch())
        await m.export(timeZone: TimeZone(identifier: "Australia/Sydney")!)
        #expect(m.exportedFile == nil)
        #expect(m.errorMessage == "Couldn’t export your data. Check your connection and try again.")
    }

    // MARK: - Import

    @Test func importSendsEveryPartFinishesThenPulls() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        api.followups = true
        let m = model(api, events: events, directory: try scratch())
        await m.importFile(document(["sets": 1200], settings: false))
        #expect(api.parts.count == 3)
        #expect(api.finishCalls == 3)       // until the server says it is done
        #expect(events.value == ["push", "pull"])
        #expect(m.importMessage == "1200 rows imported.")
        #expect(m.errorMessage == nil)
    }

    @Test func importWithoutDeferredWorkDoesNotCallFinish() async throws {
        let api = FakeAccountAPI()
        let m = model(api, events: Locked([]), directory: try scratch())
        await m.importFile(document(["sets": 3], settings: false))
        #expect(api.finishCalls == 0)
    }

    @Test func importRefusesAForeignFileWithoutCallingTheServer() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let m = model(api, events: events, directory: try scratch())
        await m.importFile(Data(#"{"title":"Push"}"#.utf8))
        #expect(api.parts.isEmpty)
        #expect(events.value.isEmpty)
        #expect(m.errorMessage == "This isn't an Eddy export file.")
        await m.importFile(document(["sets": 1], extra: ["workout": []]))
        #expect(api.parts.isEmpty)
        #expect(m.errorMessage == AccountImportParts.ReadError.unknownSections(["workout"]).message)
    }

    // MARK: - Delete

    @Test func deleteStopsSyncFirstAndWipesOnlyAfterTheServerDeleted() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let m = model(api, events: events, directory: try scratch())
        #expect(await m.deleteAccount())
        #expect(api.deletes == 1)
        #expect(events.value == ["paused", "wiped"])
    }

    @Test func aRefusedDeleteKeepsEverythingAndSaysNothingWasDeleted() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let host = FakeHost(events: events)
        api.deleteError = .server(status: 400, code: "bad_request", message: "Send the confirmation.")
        let m = model(api, events: events, host: host, directory: try scratch())
        #expect(await m.deleteAccount() == false)
        #expect(events.value == ["paused", "resumed"])
        #expect(!host.accountDeletionPending)
        #expect(m.deleteError == "Nothing was deleted. Send the confirmation.")
    }

    @Test func aLostAnswerIsUnconfirmedAndARetryThatFindsTheSessionGoneWipes() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let host = FakeHost(events: events)
        let m = model(api, events: events, host: host, directory: try scratch())
        for error in [APIError.transport("timed out"), .server(status: 502, code: "bad_gateway", message: "Bad gateway")] {
            api.deleteError = error
            #expect(await m.deleteAccount() == false)
            #expect(m.deleteError == AccountDataModel.unconfirmedDeletion)
            #expect(!(m.deleteError ?? "").contains("Nothing was deleted"))
            #expect(host.accountDeletionPending)
        }
        #expect(events.value == ["paused", "resumed, still pending", "paused", "resumed, still pending"])
        // The first attempt went through: the retry's session is gone with the account.
        api.deleteError = .unauthorized
        #expect(await m.deleteAccount())
        #expect(events.value.last == "wiped")
    }

    @Test func aDeadSessionOnAFirstAttemptIsNotADeletion() {
        #expect(AccountDataModel.deleteOutcome(APIError.unauthorized, mayBeDeletedAlready: false)
            == .notDeleted("Sign in again, then delete the account."))
        #expect(AccountDataModel.deleteOutcome(APIError.unauthorized, mayBeDeletedAlready: true) == .deleted)
    }

    @Test func theDeleteSheetNeedsTheWordDelete() {
        #expect(DeleteAccountSheet.confirms("DELETE"))
        #expect(DeleteAccountSheet.confirms(" DELETE "))
        #expect(!DeleteAccountSheet.confirms("delete"))
        #expect(!DeleteAccountSheet.confirms("DELET"))
    }

    // MARK: - Requests

    @Test func requestsUseTheDocumentedPaths() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let seen = Locked<[String]>([])
        let session = MockURLProtocol.session { request, body in
            let sent = String(data: body ?? Data(), encoding: .utf8) ?? ""
            let query = request.url!.query.map { "?\($0)" } ?? ""
            seen.mutate { $0.append("\(request.httpMethod ?? "") \(request.url!.path)\(query) \(sent)".trimmingCharacters(in: .whitespaces)) }
            return (200, json(["deleted": true, "done": true]))
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        try await client.deleteAccount()
        _ = try await client.exportHead()
        _ = try await client.exportPage(cursor: "abc")
        _ = try await client.finishImport()
        try await client.checkAccount()
        #expect(seen.value == [
            #"DELETE /v1/account {"confirm":"DELETE"}"#, "GET /v1/account/export?contract=2", "GET /v1/account/export?cursor=abc",
            "POST /v1/account/import/finish", "GET /v1/me",
        ])
    }

    // MARK: - The device after a deletion

    @Test func forgettingTheAccountKeepsOnlyDevicePreferences() {
        let defaults = makeDefaults()
        let kept = [EddyAppearance.storageKey, FeedbackSettings.soundsKey, HealthDefaults.requested, ReferenceLoader.versionKey,
                    StoreMark.defaultsKey]
        let removed = [SyncEngine.cursorKey, LocalStore.ownerKey, AppModel.lastSyncedAtKey, HealthDefaults.exportedWorkoutIds,
                       "notifications.planReady.snapshot", "eddy.mobility.dismissedOn", AccountDefaults.deletionPendingKey]
        for key in kept + removed { defaults.set("x", forKey: key) }
        AccountDefaults.forgetAccount(in: defaults)
        for key in kept { #expect(defaults.object(forKey: key) != nil, "\(key) was removed") }
        for key in removed { #expect(defaults.object(forKey: key) == nil, "\(key) survived") }
    }

    @Test func finishingADeletionWipesTheStoreAndSignsOut() async throws {
        let center = FakeGTGCenter()
        let defaults = makeDefaults()
        let app = AppModel(uiTesting: true, defaults: defaults, gtgCenter: center)
        #expect(app.auth.userId != nil)
        #expect(try app.context.fetchCount(FetchDescriptor<Routine>()) > 0)
        defaults.set(42, forKey: SyncEngine.cursorKey)
        defaults.set("someone", forKey: LocalStore.ownerKey)
        center.pending = [UNNotificationRequest(identifier: GTGNotificationContent.identifierPrefix + "a",
                                                content: UNMutableNotificationContent(), trigger: nil)]
        await app.beginAccountDeletion()

        await app.finishAccountDeletion()

        #expect(app.auth.userId == nil)
        #expect(app.auth.lastError == nil)
        #expect(try app.context.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(try app.context.fetchCount(FetchDescriptor<Workout>()) == 0)
        #expect(defaults.object(forKey: SyncEngine.cursorKey) == nil)
        #expect(defaults.object(forKey: LocalStore.ownerKey) == nil)
        #expect(!app.accountDeletionPending)
        #expect(!app.isDeletingAccount)
        #expect(center.pending.isEmpty)
    }

    @Test func noSyncRunsWhileTheAccountIsBeingDeleted() async throws {
        let ok = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
        let api = FakeSyncAPI(responses: [ok, ok])
        let defaults = makeDefaults()
        let app = AppModel(uiTesting: true, defaults: defaults, syncAPI: api)
        await app.beginAccountDeletion()
        #expect(defaults.bool(forKey: AccountDefaults.deletionPendingKey))
        await app.syncNow()
        await app.refresh(afterLocalChange: true)
        #expect(api.requests.isEmpty)
        app.endAccountDeletion(notDeleted: true)
        #expect(!app.accountDeletionPending)
        await app.syncNow()
        #expect(api.requests.count == 1)
    }

    @Test func aPendingDeletionIsSettledBeforeTheNextSync() async throws {
        let ok = SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
        // The account is gone: the iPhone is wiped and nothing syncs.
        let gone = makeDefaults()
        gone.set(true, forKey: AccountDefaults.deletionPendingKey)
        let goneApi = FakeSyncAPI(responses: [ok])
        let app = AppModel(uiTesting: true, defaults: gone, gtgCenter: FakeGTGCenter(), syncAPI: goneApi)
        #expect(app.isConfirmingAccountDeletion)
        app.checkAccount = { throw APIError.unauthorized }
        await app.refresh()
        #expect(app.auth.userId == nil)
        #expect(try app.context.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(!app.accountDeletionPending)
        #expect(!app.isConfirmingAccountDeletion)
        #expect(goneApi.requests.isEmpty)

        // Still there: the mark goes and the sync runs.
        let alive = makeDefaults()
        alive.set(true, forKey: AccountDefaults.deletionPendingKey)
        let aliveApi = FakeSyncAPI(responses: [ok])
        let kept = AppModel(uiTesting: true, defaults: alive, gtgCenter: FakeGTGCenter(), syncAPI: aliveApi)
        kept.checkAccount = {}
        await kept.refresh()
        #expect(kept.auth.userId != nil)
        #expect(!kept.accountDeletionPending)
        #expect(!kept.isConfirmingAccountDeletion)
        #expect(aliveApi.requests.count == 1)

        // Offline: still unknown, so the mark stays for the next refresh.
        let unknown = makeDefaults()
        unknown.set(true, forKey: AccountDefaults.deletionPendingKey)
        let offline = AppModel(uiTesting: true, defaults: unknown, gtgCenter: FakeGTGCenter(), syncAPI: FakeSyncAPI(responses: []))
        offline.checkAccount = { throw APIError.transport("offline") }
        await offline.refresh()
        #expect(offline.auth.userId != nil)
        #expect(offline.accountDeletionPending)
        #expect(!offline.isConfirmingAccountDeletion)
    }
}
