import Foundation
import SwiftData

/// Outcome of one sync run.
struct SyncReport: Equatable, Sendable {
    var pushed = 0
    var pulled = 0
    var rejected: [SyncRejection] = []
    var cursor = 0
}

/// Client sync loop (contracts §5): push dirty rows in batches of ≤500 (settings only after the first download), pull
/// pages while `has_more`, persist the cursor in UserDefaults `eddy.sync.cursor`.
@MainActor
final class SyncEngine {
    nonisolated static let cursorKey = "eddy.sync.cursor"
    /// The synced columns this build knows. Bump it whenever a build starts reading columns the server already
    /// had: rows pulled by an older build lack them locally, and since `toRow` writes nil as null, the next local
    /// edit would clear them on the server. A changed version re-pulls everything once (see `repullIfContractChanged`).
    /// 2: notifications (user_settings.notifications, planned_workouts.start_time/remind_before_min,
    /// gtg_programs.paused_until, gtg_sets.prompt_at).
    /// 3: adaptive GTG schedules (gtg_programs.schedule_mode, min_spacing_min).
    /// 4: rest days and planned runs (planned_workouts.kind, activity_id, match_locked). Sent in every request
    /// (`SyncRequest.contract`): the server leaves run and rest plans out of pulls for clients below 4, so the re-pull
    /// brings the ones it withheld.
    /// 5: GTG max-test reminders (gtg_programs.max_test_interval_days): a build before it dropped the column, so the
    /// re-pull brings intervals the coach set meanwhile.
    /// 6: the backlog batch's columns and table (user_exercise_settings, exercises.equipment_alternatives,
    /// workout_exercises.exclude_from_trends and plan_notes, planned_workouts.doc_rev, the cable and machine load
    /// steps): a build before it dropped them, so the re-pull brings what the coach set meanwhile.
    nonisolated static let contractVersion = 6
    nonisolated static let contractVersionKey = "eddy.sync.contractVersion"
    static let pushBatchSize = 500

    private let context: ModelContext
    private let api: any SyncAPI
    private let defaults: UserDefaults
    private let types: [any SyncRecord.Type]
    private var inFlight: Task<SyncReport, Error>?
    /// Set when a local change lands while a run is in flight; that run then goes round once more.
    private var followUpRequested = false

    private(set) var lastReport: SyncReport?
    private(set) var lastError: Error?

    init(context: ModelContext, api: any SyncAPI, defaults: UserDefaults = .standard,
         types: [any SyncRecord.Type] = SyncRegistry.types) {
        self.context = context
        self.api = api
        self.defaults = defaults
        self.types = types
    }

    var cursor: Int {
        get { defaults.integer(forKey: Self.cursorKey) }
        set { defaults.set(newValue, forKey: Self.cursorKey) }
    }

    /// Runs one sync. Concurrent callers share the in-flight run.
    ///
    /// Pass `afterLocalChange: true` right after a local change that should go up now (finishing a
    /// workout): an in-flight run collected its outbox before the change, so a follow-up run is queued
    /// and this call returns once it has completed.
    @discardableResult
    func sync(afterLocalChange: Bool = false) async throws -> SyncReport {
        if let inFlight {
            if afterLocalChange { followUpRequested = true }
            return try await inFlight.value
        }
        let task = Task { try await self.runUntilSettled() }
        inFlight = task
        do {
            let report = try await task.value
            lastReport = report
            lastError = nil
            return report
        } catch {
            lastError = error
            throw error
        }
    }

    /// Cancels the run in flight (the app's background time ran out). Its requests throw; rows not yet acknowledged
    /// stay dirty and pages not yet applied are pulled again, so the next sync carries on from there.
    func cancel() {
        inFlight?.cancel()
    }

    /// Sync and swallow errors (for fire-and-forget triggers such as app foreground).
    func syncQuietly() async {
        _ = try? await sync()
    }

    // MARK: - Loop

    /// Runs until no follow-up is requested. `inFlight` is cleared in the same main-actor step as the
    /// last check, so a change made after that check starts a fresh run instead of joining a finished one.
    private func runUntilSettled() async throws -> SyncReport {
        defer {
            inFlight = nil
            followUpRequested = false
        }
        var report = try await run()
        while followUpRequested {
            followUpRequested = false
            let next = try await run()
            report.pushed += next.pushed
            report.pulled += next.pulled
            report.rejected += next.rejected
            report.cursor = next.cursor
        }
        return report
    }

    private func run() async throws -> SyncReport {
        var report = SyncReport()
        report.pulled += try await repullIfContractChanged()
        let dirty = try collectOutbox()
        // Settings changed on a fresh install before the first download: they wait until every page is in, and are then
        // merged with the account's own row (`UserSettings.apply`). Sent now, they would replace it with defaults.
        let outbox = dirty.filter { !$0.isPlaceholderSettings }
        let holdsSettings = outbox.count < dirty.count
        let batches = stride(from: 0, to: outbox.count, by: Self.pushBatchSize).map {
            Array(outbox[$0..<min($0 + Self.pushBatchSize, outbox.count)])
        }

        var hasMore = true
        // At least one request, even with nothing to push, so we always pull.
        for batch in (batches.isEmpty ? [[]] : batches) {
            hasMore = try await exchange(batch, into: &report)
        }
        while hasMore { hasMore = try await exchange([], into: &report) }
        if holdsSettings {
            hasMore = try await exchange(collectOutbox().filter { $0.record is UserSettings }, into: &report)
            while hasMore { hasMore = try await exchange([], into: &report) }
        }
        report.cursor = cursor
        return report
    }

    /// One request: pushes `batch`, applies the page that comes back, and returns whether more pages wait.
    private func exchange(_ batch: [Pending], into report: inout SyncReport) async throws -> Bool {
        try Task.checkCancellation()
        let response = try await api.sync(SyncRequest(cursor: cursor, changes: batch.map(\.change)))
        try markPushed(batch, rejected: response.rejected)
        report.pushed += batch.count - response.rejected.count
        report.rejected += response.rejected
        report.pulled += try applyPage(response)
        return response.hasMore
    }

    /// After an upgrade that reads new columns: pulls every row again from cursor 0 before pushing anything, so rows
    /// an older build pulled get the columns it dropped. `shouldApply` keeps local rows with newer unsynced edits.
    /// The stored cursor only moves forward, and nothing is recorded until the re-pull completes (offline: next time).
    /// A fresh store (cursor 0) pulls everything anyway and only records the version.
    private func repullIfContractChanged() async throws -> Int {
        guard defaults.integer(forKey: Self.contractVersionKey) != Self.contractVersion else { return 0 }
        var pulled = 0
        if cursor > 0 {
            var from = 0
            var more = true
            while more {
                try Task.checkCancellation()
                let response = try await api.sync(SyncRequest(cursor: from, changes: []))
                pulled += try applyPage(response)
                from = response.cursor
                more = response.hasMore
            }
        }
        defaults.set(Self.contractVersion, forKey: Self.contractVersionKey)
        return pulled
    }

    // MARK: - Push

    private struct Pending {
        let record: any SyncRecord
        let updatedAt: Date
        let change: SyncChange

        var isPlaceholderSettings: Bool { (record as? UserSettings)?.isPlaceholder == true }
    }

    private func collectOutbox() throws -> [Pending] {
        let held = try LiveWorkoutHoldback.heldIds(in: context)
        var out: [Pending] = []
        for type in types {
            for record in try type.fetchDirty(in: context) where !held.contains(record.syncId) {
                out.append(Pending(record: record, updatedAt: record.updatedAt,
                                   change: SyncChange(table: type.tableName, row: record.toRow())))
            }
        }
        return out
    }

    /// Accepted rows become clean unless they were edited while the request was in flight, and any
    /// earlier rejection of them is cleared. Rejected rows are kept locally but also marked clean (with a
    /// `RejectedChange` holding the reason) so they are not re-sent on every sync; editing one retries it.
    private func markPushed(_ batch: [Pending], rejected: [SyncRejection]) throws {
        guard !batch.isEmpty else { return }
        let rejections = Dictionary(rejected.map { (RejectedChange.key(table: $0.table, id: $0.id), $0) },
                                    uniquingKeysWith: { _, last in last })
        var earlier = Dictionary(try context.fetch(FetchDescriptor<RejectedChange>()).map { ($0.key, $0) },
                                 uniquingKeysWith: { first, _ in first })
        for p in batch {
            let key = RejectedChange.key(table: p.change.table, id: p.record.syncId)
            let unchanged = p.record.updatedAt == p.updatedAt
            if let rejection = rejections[key] {
                guard unchanged else { continue }   // edited in flight: the new version is sent next time
                if Self.dropsLocalCopy(table: p.change.table, reason: rejection.reason),
                   (p.record as? GTGSet)?.promptAt != nil {
                    // Notifications §9.3: another device already answered this GTG prompt. Its row arrives on the
                    // next pull, so this copy goes instead of becoming a RejectedChange.
                    context.delete(p.record)
                    if let entry = earlier.removeValue(forKey: key) { context.delete(entry) }
                    continue
                }
                p.record.needsSync = false
                if let entry = earlier[key] {
                    entry.reason = rejection.reason
                    entry.rejectedAt = .now
                } else {
                    let entry = RejectedChange(table: rejection.table, rowId: rejection.id, reason: rejection.reason)
                    context.insert(entry)
                    earlier[key] = entry
                }
            } else {
                if unchanged { p.record.needsSync = false }
                if let entry = earlier.removeValue(forKey: key) { context.delete(entry) }
            }
        }
        try context.save()
    }

    /// A `duplicate:` rejection of a GTG set means the same prompt was answered elsewhere. Only a set that answers a
    /// prompt (`prompt_at` set) can collide on the natural key, so any other set is kept as a RejectedChange instead.
    static func dropsLocalCopy(table: String, reason: String) -> Bool {
        table == GTGSet.tableName && reason.hasPrefix("duplicate:")
    }

    // MARK: - Pull

    /// Fetches made to prefetch pages (tests check one per table per page).
    private(set) var prefetchFetches = 0

    private func applyPage(_ response: SyncResponse) throws -> Int {
        try Perf.interval("sync.page") { try applyPageNow(response) }
    }

    private func applyPageNow(_ response: SyncResponse) throws -> Int {
        let prefetch = try prefetch(response.changes)
        var applied = 0
        try SyncPagePrefetch.$current.withValue(prefetch) {
            for change in response.changes {
                guard let type = types.first(where: { $0.tableName == change.table }) else {
                    continue   // a table from a newer milestone: ignore
                }
                try type.apply(row: change.row, in: context)
                applied += 1
            }
        }
        try context.save()
        if response.cursor > cursor { cursor = response.cursor }
        return applied
    }
}

extension SyncEngine {
    /// One fetch per table for the page's rows (ids that appear once in the page).
    fileprivate func prefetch(_ changes: [SyncChange]) throws -> SyncPagePrefetch {
        var page = SyncPagePrefetch()
        for (table, tableChanges) in Dictionary(grouping: changes, by: \.table) {
            guard let type = types.first(where: { $0.tableName == table }) else { continue }
            let ids = tableChanges.compactMap { $0.row.string("id").map(SyncPagePrefetch.normalized) }
            let counts = Dictionary(ids.map { ($0, 1) }, uniquingKeysWith: +)
            let once = counts.filter { $0.value == 1 }.map(\.key)
            guard !once.isEmpty else { continue }
            prefetchFetches += 1
            let rows = try type.rows(syncIds: once, in: context)
            page.ids[table] = Set(once)
            page.rows[table] = Dictionary(rows.map { ($0.syncId, $0 as any PersistentModel) }, uniquingKeysWith: { first, _ in first })
        }
        return page
    }
}

/// In-progress workouts are local-only until finished (spec §6). This finds the wire ids
/// of the active workout, its exercises and their sets so the outbox can skip them.
enum LiveWorkoutHoldback {
    @MainActor
    static func heldIds(in context: ModelContext) throws -> Set<String> {
        let active = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil && $0.source == "app" }))
        var ids = Set<String>()
        for w in active {
            ids.insert(w.syncId)
            let wid = w.id
            let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.workoutId == wid }))
            for e in wexes {
                ids.insert(e.syncId)
                let eid = e.id
                let sets = try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.workoutExerciseId == eid }))
                ids.formUnion(sets.map(\.syncId))
            }
        }
        return ids
    }
}
