import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Eddy

/// Settings › Account: the export file's parts, the summary, the model's three actions and the device wipe after a
/// deletion (docs/export-format.md).
@MainActor
struct AccountDataTests {
    // MARK: - Splitting a file into parts

    private func document(_ sections: [String: Int], settings: Bool = true, version: Int = 1) -> Data {
        var doc: [String: Any] = ["format": "eddy-export", "version": version, "exported_at": "2026-10-09T08:00:00.000Z",
                                  "user": ["id": "u"]]
        if settings { doc["settings"] = ["units": "metric"] }
        for (name, count) in sections { doc[name] = (0..<count).map { ["id": "\(name)-\($0)", "updated_at": "x"] } }
        return try! JSONSerialization.data(withJSONObject: doc)
    }

    private func decode(_ part: Data) -> [String: Any] {
        (try! JSONSerialization.jsonObject(with: part)) as! [String: Any]
    }

    private func rows(_ part: [String: Any]) -> Int {
        part.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } + (part["settings"] == nil ? 0 : 1)
    }

    @Test func aSmallFileIsOnePartWithoutTheUser() throws {
        let parts = try AccountImportParts.split(document(["workouts": 2, "sets": 5]))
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
        let parts = try AccountImportParts.split(data, maxRows: 1000).map(decode)
        #expect(parts.count == 2)
        #expect(parts.allSatisfy { rows($0) <= 1000 && $0["format"] as? String == "eddy-export" && $0["exported_at"] != nil })
        #expect(parts.map(rows).reduce(0, +) == 1911)
        #expect(parts[0]["settings"] != nil && parts[1]["settings"] == nil)
        // Every row once, in the server's order: exercises and workouts before sets, activities before plans.
        let ids = parts.flatMap { part in
            AccountImportParts.sectionOrder.flatMap { (part[$0] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
        }
        #expect(Set(ids).count == 1910)
        #expect(ids.firstIndex(of: "exercises-9")! < ids.firstIndex(of: "sets-0")!)
        #expect(ids.firstIndex(of: "workouts-299")! < ids.firstIndex(of: "sets-0")!)
        #expect(ids.firstIndex(of: "activities-59")! < ids.firstIndex(of: "planned_workouts-0")!)
    }

    @Test func refusesFilesThatAreNotAnEddyExport() {
        #expect(throws: AccountImportParts.ReadError.notAnExport) { try AccountImportParts.split(Data("not json".utf8)) }
        #expect(throws: AccountImportParts.ReadError.notAnExport) {
            try AccountImportParts.split(Data(#"{"format":"hevy","version":1}"#.utf8))
        }
        #expect(throws: AccountImportParts.ReadError.unsupportedVersion(2)) {
            try AccountImportParts.split(document([:], version: 2))
        }
    }

    // MARK: - Summary

    @Test func summariesAddUpAcrossParts() {
        let a = AccountImportSummary(sections: ["sets": .init(received: 3, applied: 2, skipped: 1, rejected: 0)],
                                     totals: .init(received: 3, applied: 2, skipped: 1, rejected: 0))
        let b = AccountImportSummary(sections: ["sets": .init(received: 2, applied: 1, skipped: 0, rejected: 1)],
                                     totals: .init(received: 2, applied: 1, skipped: 0, rejected: 1),
                                     errors: [.init(section: "sets", id: "s1", reason: "invalid_id")])
        let sum = AccountImportSummary().adding(a).adding(b)
        #expect(sum.sections["sets"] == .init(received: 5, applied: 3, skipped: 1, rejected: 1))
        #expect(sum.totals == .init(received: 5, applied: 3, skipped: 1, rejected: 1))
        #expect(sum.errors.count == 1)
        #expect(sum.message == "3 rows imported, 1 already up to date, 1 refused.")
        #expect(AccountImportSummary().message == "0 rows imported.")
    }

    @Test func decodesTheServerSummary() throws {
        let body = #"{"sections":{"workouts":{"received":1,"applied":1,"skipped":0,"rejected":0}},"totals":{"received":1,"applied":1,"skipped":0,"rejected":0},"errors":[],"errors_truncated":false}"#
        let summary = try JSONDecoder().decode(AccountImportSummary.self, from: Data(body.utf8))
        #expect(summary.sections["workouts"]?.applied == 1)
        #expect(summary.errorsTruncated == false)
    }

    // MARK: - The model

    private final class FakeAccountAPI: AccountDataAPI, @unchecked Sendable {
        var exportBody = Data(#"{"format":"eddy-export","version":1}"#.utf8)
        var failWith: APIError?
        var deletes = 0
        var parts: [Data] = []

        func deleteAccount() async throws {
            if let failWith { throw failWith }
            deletes += 1
        }
        func exportAccount() async throws -> Data {
            if let failWith { throw failWith }
            return exportBody
        }
        func importAccount(part: Data) async throws -> AccountImportSummary {
            if let failWith { throw failWith }
            parts.append(part)
            let rows = (try JSONSerialization.jsonObject(with: part) as? [String: Any])?.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } ?? 0
            let counts = AccountImportSummary.Counts(received: rows, applied: rows, skipped: 0, rejected: 0)
            return AccountImportSummary(sections: ["sets": counts], totals: counts)
        }
    }

    private func model(_ api: FakeAccountAPI, events: Locked<[String]>, directory: URL) -> AccountDataModel {
        AccountDataModel(api: api,
                         syncFirst: { events.mutate { $0.append("push") } },
                         syncAfterImport: { events.mutate { $0.append("pull") } },
                         onDeleted: { events.mutate { $0.append("wiped") } },
                         directory: directory)
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "account-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func exportSyncsFirstAndSavesADatedFile() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([]), dir = try scratch()
        let m = model(api, events: events, directory: dir)
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        await m.export(now: ISO8601.date(from: "2026-10-09T20:00:00.000Z")!, timeZone: sydney)
        #expect(events.value == ["push"])
        let file = try #require(m.exportedFile)
        #expect(file.url.lastPathComponent == "eddy-export-2026-10-10.json")
        #expect(try Data(contentsOf: file.url) == api.exportBody)
        #expect(m.errorMessage == nil)
        #expect(m.activity == .idle)
    }

    @Test func aCutOffExportIsAnErrorNotAFile() async throws {
        let api = FakeAccountAPI(), dir = try scratch()
        api.exportBody = Data(#"{"format":"eddy-export","version":1,"workouts":[{"id""#.utf8)
        let m = model(api, events: Locked([]), directory: dir)
        await m.export()
        #expect(m.exportedFile == nil)
        #expect(m.errorMessage == "The export was incomplete. Try again.")
    }

    @Test func importSendsEveryPartThenPulls() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let m = model(api, events: events, directory: try scratch())
        await m.importFile(document(["sets": 2500], settings: false))
        #expect(api.parts.count == 3)
        #expect(events.value == ["push", "pull"])
        #expect(m.importMessage == "2500 rows imported.")
        #expect(m.errorMessage == nil)
    }

    @Test func importRefusesAForeignFileWithoutCallingTheServer() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let m = model(api, events: events, directory: try scratch())
        await m.importFile(Data(#"{"title":"Push"}"#.utf8))
        #expect(api.parts.isEmpty)
        #expect(events.value.isEmpty)
        #expect(m.errorMessage == "This isn't an Eddy export file.")
    }

    @Test func deleteWipesTheDeviceOnlyAfterTheServerDeleted() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        let m = model(api, events: events, directory: try scratch())
        #expect(await m.deleteAccount())
        #expect(api.deletes == 1)
        #expect(events.value == ["wiped"])
    }

    @Test func aFailedDeleteKeepsEverythingAndSaysWhy() async throws {
        let api = FakeAccountAPI(), events = Locked<[String]>([])
        api.failWith = .transport("offline")
        let m = model(api, events: events, directory: try scratch())
        #expect(await m.deleteAccount() == false)
        #expect(events.value.isEmpty)
        #expect(m.deleteError == "You're offline. Nothing was deleted. Connect to the internet and try again.")
        api.failWith = .server(status: 500, code: "internal", message: "Internal error")
        #expect(await m.deleteAccount() == false)
        #expect(m.deleteError == "Nothing was deleted. Internal error")
    }

    @Test func theDeleteSheetNeedsTheWordDelete() {
        #expect(DeleteAccountSheet.confirms("DELETE"))
        #expect(DeleteAccountSheet.confirms(" DELETE "))
        #expect(!DeleteAccountSheet.confirms("delete"))
        #expect(!DeleteAccountSheet.confirms("DELET"))
    }

    // MARK: - Requests

    @Test func deleteSendsTheConfirmationBody() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let seen = Locked<[String]>([])
        let session = MockURLProtocol.session { request, body in
            let sent = String(data: body ?? Data(), encoding: .utf8) ?? ""
            seen.mutate { $0.append("\(request.httpMethod ?? "") \(request.url!.path) \(sent)") }
            return (200, json(["deleted": true]))
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        try await client.deleteAccount()
        #expect(seen.value == [#"DELETE /v1/account {"confirm":"DELETE"}"#])
    }

    // MARK: - The device after a deletion

    @Test func forgettingTheAccountKeepsOnlyDevicePreferences() {
        let defaults = makeDefaults()
        let kept = [EddyAppearance.storageKey, FeedbackSettings.soundsKey, HealthDefaults.requested, ReferenceLoader.versionKey]
        let removed = [SyncEngine.cursorKey, LocalStore.ownerKey, AppModel.lastSyncedAtKey, HealthDefaults.exportedWorkoutIds,
                       "notifications.planReady.snapshot", "eddy.mobility.dismissedOn"]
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

        await app.finishAccountDeletion()

        #expect(app.auth.userId == nil)
        #expect(app.auth.lastError == nil)
        #expect(try app.context.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(try app.context.fetchCount(FetchDescriptor<Workout>()) == 0)
        #expect(defaults.object(forKey: SyncEngine.cursorKey) == nil)
        #expect(defaults.object(forKey: LocalStore.ownerKey) == nil)
        #expect(center.pending.isEmpty)
    }
}
