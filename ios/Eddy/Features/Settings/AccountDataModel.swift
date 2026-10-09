import Foundation
import Observation

/// Settings › Account: export the account to a JSON file, import one, or delete the account
/// (docs/export-format.md). One action at a time.
@MainActor
@Observable
final class AccountDataModel {
    enum Activity: Equatable {
        case idle
        case exporting
        /// Part `part` of `of` is uploading.
        case importing(part: Int, of: Int)
        case deleting
    }

    private(set) var activity: Activity = .idle
    /// The downloaded export, for the share sheet.
    var exportedFile: ExportedFile?
    /// The JSON file picker for Import data is up.
    var choosingFile = false
    /// The delete sheet is up.
    var confirmingDelete = false
    /// The last import's outcome, shown in the Account card.
    private(set) var importMessage: String?
    /// Why the last action failed (nil after a success).
    var errorMessage: String?
    /// The delete sheet's own error, so it shows where the user is looking.
    private(set) var deleteError: String?

    private let api: any AccountDataAPI
    /// Pushes local edits (export and import run after it, so they see this iPhone's latest changes).
    private let syncFirst: @MainActor () async -> Void
    /// Pulls what the import wrote.
    private let syncAfterImport: @MainActor () async -> Void
    /// The server deleted the account: wipe this iPhone and return to sign-in.
    private let onDeleted: @MainActor () async -> Void
    private let directory: URL

    init(api: any AccountDataAPI, syncFirst: @escaping @MainActor () async -> Void,
         syncAfterImport: @escaping @MainActor () async -> Void, onDeleted: @escaping @MainActor () async -> Void,
         directory: URL = FileManager.default.temporaryDirectory) {
        self.api = api
        self.syncFirst = syncFirst
        self.syncAfterImport = syncAfterImport
        self.onDeleted = onDeleted
        self.directory = directory
    }

    var isWorking: Bool { activity != .idle }

    /// `eddy-export-YYYY-MM-DD.json`, in the user's time zone.
    static func exportFilename(now: Date, timeZone: TimeZone) -> String {
        "eddy-export-\(TodayPlanner.localDateString(now, timeZone: timeZone)).json"
    }

    func export(now: Date = .now, timeZone: TimeZone = .current) async {
        guard !isWorking else { return }
        activity = .exporting
        defer { activity = .idle }
        errorMessage = nil
        await syncFirst()
        do {
            let data = try await api.exportAccount()
            // A body cut off mid-stream is not valid JSON: never hand the user a file that silently misses rows.
            guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                errorMessage = "The export was incomplete. Try again."
                return
            }
            let url = directory.appending(path: Self.exportFilename(now: now, timeZone: timeZone))
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportedFile = ExportedFile(url: url)
        } catch {
            errorMessage = "Couldn't export your data. \(APIKeysViewModel.describe(error))"
        }
    }

    func importFile(_ data: Data) async {
        guard !isWorking else { return }
        errorMessage = nil
        importMessage = nil
        let parts: [Data]
        do {
            parts = try AccountImportParts.split(data)
        } catch let error as AccountImportParts.ReadError {
            errorMessage = error.message
            return
        } catch {
            errorMessage = "Couldn't read that file."
            return
        }
        activity = .importing(part: 1, of: parts.count)
        defer { activity = .idle }
        await syncFirst()
        var summary = AccountImportSummary()
        for (i, part) in parts.enumerated() {
            activity = .importing(part: i + 1, of: parts.count)
            do {
                summary = summary.adding(try await api.importAccount(part: part))
            } catch {
                // Parts already sent stay imported; importing the file again skips them.
                let done = i == 0 ? "" : " \(summary.totals.applied) rows were imported; importing the file again finishes it."
                errorMessage = "Import stopped. \(APIKeysViewModel.describe(error))\(done)"
                if i > 0 { await syncAfterImport() }
                return
            }
        }
        importMessage = summary.message
        if let first = summary.errors.first {
            errorMessage = "Refused: \(first.section) \(first.reason)" + (summary.totals.rejected > 1 ? " and \(summary.totals.rejected - 1) more." : ".")
        }
        await syncAfterImport()
    }

    /// Deletes the account on the server, then wipes this iPhone. Returns true when the account is gone.
    @discardableResult
    func deleteAccount() async -> Bool {
        guard !isWorking else { return false }
        activity = .deleting
        defer { activity = .idle }
        deleteError = nil
        do {
            try await api.deleteAccount()
        } catch {
            deleteError = Self.deleteFailure(error)
            return false
        }
        await onDeleted()
        return true
    }

    func clearDeleteError() { deleteError = nil }

    static func deleteFailure(_ error: Error) -> String {
        switch error as? APIError {
        case .transport: "You're offline. Nothing was deleted. Connect to the internet and try again."
        case .server(_, _, let message): "Nothing was deleted. \(message)"
        case .unauthorized: "Sign in again, then delete the account."
        default: "Nothing was deleted. Try again."
        }
    }
}
