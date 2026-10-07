import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Eddy

@MainActor
struct SyncEngineTests {
    func response(cursor: Int, hasMore: Bool = false, changes: [SyncChange] = [], rejected: [SyncRejection] = []) -> SyncResponse {
        SyncResponse(cursor: cursor, hasMore: hasMore, changes: changes, rejected: rejected)
    }

    /// perf M7: a page's rows are looked up with one fetch per table (was one per row), and the result is the same:
    /// existing rows updated in place, new ones inserted once, an id repeated in the page applied in order.
    @Test func aPageIsPrefetchedWithOneFetchPerTable() async throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench"))
        let local = RoutineFolder(name: "Old", createdAt: t0, updatedAt: t0)
        local.needsSync = false
        context.insert(local)
        try context.save()

        func folder(_ id: UUID, _ name: String, _ seq: Int) -> SyncChange {
            SyncChange(table: "routine_folders", row: [
                "id": .string(id.wireString.uppercased()), "name": .string(name), "sort": .number(0),
                "created_at": .string(iso(t0)), "updated_at": .string(iso(t0.addingTimeInterval(Double(seq)))),
                "deleted_at": .null, "server_seq": .number(Double(seq))])
        }
        let fresh = (0..<40).map { _ in UUIDv7.make() }
        let repeated = UUIDv7.make()
        var changes = fresh.enumerated().map { folder($1, "F\($0)", $0 + 1) }
        changes.append(folder(local.id, "Renamed", 50))
        changes.append(folder(repeated, "First", 51))
        changes.append(folder(repeated, "Second", 52))
        var exercise = Exercise(id: "bench", name: "Bench press").toRow()
        exercise["updated_at"] = .string(iso(t0.addingTimeInterval(60)))
        changes.append(SyncChange(table: "exercises", row: exercise))

        let engine = SyncEngine(context: context, api: FakeSyncAPI(responses: [response(cursor: 9, changes: changes)]),
                                defaults: makeDefaults())
        let report = try await engine.sync()

        #expect(report.pulled == changes.count)
        #expect(engine.prefetchFetches == 2)                       // routine_folders and exercises
        let folders = try context.fetch(FetchDescriptor<RoutineFolder>())
        #expect(folders.count == 42)                               // 40 new, the local one, the repeated one once
        #expect(local.name == "Renamed")
        #expect(try RoutineFolder.find(id: repeated, in: context)?.name == "Second")
        #expect(try Exercise.find(id: "bench", in: context)?.name == "Bench press")
        #expect(try context.fetchCount(FetchDescriptor<Exercise>()) == 1)
    }

    @Test func pushesDirtyRowsThenPullsAllPagesAndSavesCursor() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let folder = RoutineFolder(name: "Push", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()

        let remoteId = UUIDv7.make()
        let remote: Row = ["id": .string(remoteId.wireString), "name": .string("Legs"), "sort": .number(1),
                           "created_at": .string(iso(t0)), "updated_at": .string(iso(t0)), "deleted_at": .null,
                           "server_seq": .number(11)]
        let api = FakeSyncAPI(responses: [
            response(cursor: 10, hasMore: true, changes: [SyncChange(table: "routine_folders", row: folder.toRow())]),
            response(cursor: 11, changes: [SyncChange(table: "routine_folders", row: remote)]),
        ])
        let engine = SyncEngine(context: context, api: api, defaults: defaults)
        let report = try await engine.sync()

        #expect(api.requests.count == 2)
        #expect(api.requests[0].cursor == 0)
        #expect(api.requests[0].changes.map(\.table) == ["routine_folders"])
        #expect(api.requests[1].cursor == 10)
        #expect(api.requests[1].changes.isEmpty)
        #expect(report.pushed == 1)
        #expect(report.pulled == 2)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 11)
        #expect(folder.needsSync == false)
        #expect(try RoutineFolder.find(id: remoteId, in: context)?.name == "Legs")
    }

    @Test func pushesInBatchesOf500() async throws {
        let context = try makeContext()
        for i in 0..<1_201 { context.insert(RoutineFolder(name: "F\(i)", createdAt: t0, updatedAt: t0)) }
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1), response(cursor: 2), response(cursor: 3)])
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())
        let report = try await engine.sync()
        #expect(api.requests.map(\.changes.count) == [500, 500, 201])
        #expect(report.pushed == 1_201)
        #expect(try RoutineFolder.fetchDirty(in: context).isEmpty)
    }

    @Test func rejectedRowsAreKeptLocallyButNotResentUntilEdited() async throws {
        let context = try makeContext()
        let ok = RoutineFolder(name: "OK", createdAt: t0, updatedAt: t0)
        let bad = RoutineFolder(name: "Bad", createdAt: t0, updatedAt: t0)
        context.insert(ok); context.insert(bad)
        try context.save()
        let api = FakeSyncAPI(responses: [
            response(cursor: 1, rejected: [SyncRejection(table: "routine_folders", id: bad.syncId, reason: "forbidden")]),
            response(cursor: 2),
            response(cursor: 3),
        ])
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())
        let report = try await engine.sync()
        #expect(ok.needsSync == false)
        #expect(report.rejected.map(\.id) == [bad.syncId])
        #expect(report.pushed == 1)
        // Kept on the device, marked rejected, no longer pending.
        #expect(try RoutineFolder.find(id: bad.id, in: context)?.name == "Bad")
        #expect(bad.needsSync == false)
        #expect(LocalStore.pendingChanges(context) == 0)
        #expect(LocalStore.rejectedChanges(context) == 1)
        #expect(try RejectedChange.find(table: "routine_folders", id: bad.syncId, in: context)?.reason == "forbidden")

        // The next sync does not re-send it.
        try await engine.sync()
        #expect(api.requests[1].changes.isEmpty)

        // Editing the row queues it again; once the server accepts it the rejection is cleared.
        bad.name = "Fixed"
        bad.touch(at: t0.addingTimeInterval(60))
        try context.save()
        try await engine.sync()
        #expect(api.requests[2].changes.compactMap { $0.row.string("id") } == [bad.syncId])
        #expect(bad.needsSync == false)
        #expect(LocalStore.rejectedChanges(context) == 0)
    }

    @Test func signOutWipeClearsRejections() async throws {
        let context = try makeContext()
        let bad = RoutineFolder(name: "Bad", createdAt: t0, updatedAt: t0)
        context.insert(bad)
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1, rejected: [SyncRejection(table: "routine_folders", id: bad.syncId, reason: "x")])])
        try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(LocalStore.rejectedChanges(context) == 1)
        try LocalStore.wipeUserData(context)
        #expect(LocalStore.rejectedChanges(context) == 0)
    }

    @Test func changeMadeDuringAnInFlightSyncQueuesAFollowUpRun() async throws {
        let context = try makeContext()
        context.insert(RoutineFolder(name: "Early", createdAt: t0, updatedAt: t0))
        try context.save()
        let api = GatedSyncAPI(FakeSyncAPI(responses: [response(cursor: 1), response(cursor: 2)]))
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())

        let first = Task { try await engine.sync() }
        while !api.isWaiting { try await Task.sleep(for: .milliseconds(1)) }
        // The workout is finished while the first run's outbox is already on the wire.
        let done = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(60))
        context.insert(done)
        try context.save()
        let second = Task { try await engine.sync(afterLocalChange: true) }
        await Task.yield()
        api.open()
        _ = try await first.value
        let report = try await second.value

        try #require(api.inner.requests.count == 2)
        #expect(api.inner.requests[1].changes.compactMap { $0.row.string("id") } == [done.syncId])
        #expect(done.needsSync == false)
        #expect(report.cursor == 2)
        #expect(report.pushed == 2)
    }

    @Test func plainSyncDuringAnInFlightSyncJoinsIt() async throws {
        let context = try makeContext()
        let api = GatedSyncAPI(FakeSyncAPI(responses: [response(cursor: 1)]))
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())
        let first = Task { try await engine.sync() }
        while !api.isWaiting { try await Task.sleep(for: .milliseconds(1)) }
        let second = Task { try await engine.sync() }
        await Task.yield()
        api.open()
        _ = try await first.value
        _ = try await second.value
        #expect(api.inner.requests.count == 1)
    }

    @Test func holdsBackInProgressWorkout() async throws {
        let context = try makeContext()
        let live = Workout(name: "Live", startedAt: t0)
        let wex = WorkoutExercise(workoutId: live.id, exerciseId: "pushups", sort: 0)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, reps: 10)
        let done = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(60))
        context.insert(live); context.insert(wex); context.insert(set); context.insert(done)
        try context.save()

        let api = FakeSyncAPI(responses: [response(cursor: 1)])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        let pushedIds = api.requests[0].changes.compactMap { $0.row.string("id") }
        #expect(pushedIds == [done.syncId])
        #expect(live.needsSync && wex.needsSync && set.needsSync)
    }

    @Test func pushOrderIsParentsFirst() async throws {
        let context = try makeContext()
        let w = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(60))
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0)
        let s = WorkoutSet(workoutExerciseId: e.id, sort: 0, reps: 10)
        context.insert(s); context.insert(e); context.insert(w)
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1)])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(api.requests[0].changes.map(\.table) == ["workouts", "workout_exercises", "sets"])
    }

    @Test func editDuringFlightStaysDirty() async throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()
        let api = EditingSyncAPI { folder.touch(at: t0.addingTimeInterval(5)) }
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(folder.needsSync)
    }

    @Test func offlineLeavesEverythingDirtyAndCursorUnchanged() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        defaults.set(4, forKey: SyncEngine.cursorKey)
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()
        let engine = SyncEngine(context: context, api: FailingSyncAPI(), defaults: defaults)
        await #expect(throws: APIError.transport("offline")) { try await engine.sync() }
        #expect(folder.needsSync)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 4)
    }

    @Test func ignoresTablesFromLaterMilestones() async throws {
        let context = try makeContext()
        let api = FakeSyncAPI(responses: [response(cursor: 3, changes: [SyncChange(table: "future_table", row: ["id": .string("x")])])])
        let report = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(report.pulled == 0)
        #expect(report.cursor == 3)
    }

    @Test func pulledTombstoneIsApplied() async throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0, needsSync: false)
        context.insert(folder)
        try context.save()
        var row = folder.toRow()
        row["deleted_at"] = .string(iso(t0.addingTimeInterval(9)))
        row["updated_at"] = .string(iso(t0.addingTimeInterval(9)))
        let api = FakeSyncAPI(responses: [response(cursor: 2, changes: [SyncChange(table: "routine_folders", row: row)])])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(folder.isDeleted)
        #expect(folder.needsSync == false)
    }
}

/// Mutates local data while the request is "on the wire".
@MainActor
final class EditingSyncAPI: SyncAPI {
    let edit: @MainActor () -> Void
    init(edit: @escaping @MainActor () -> Void) { self.edit = edit }
    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        edit()
        return SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
    }
}

// MARK: - Fakes

/// Scripted /v1/sync server: returns queued responses and records requests.
final class FakeSyncAPI: SyncAPI {
    private let state = Mutex<(requests: [SyncRequest], responses: [SyncResponse])>(([], []))

    init(responses: [SyncResponse]) { state.withLock { $0.responses = responses } }

    var requests: [SyncRequest] { state.withLock { $0.requests } }

    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        try state.withLock { s in
            s.requests.append(request)
            guard !s.responses.isEmpty else { throw APIError.transport("no scripted response") }
            return s.responses.removeFirst()
        }
    }
}

/// Holds the first request until `open()`, so a test can act while a sync is in flight.
final class GatedSyncAPI: SyncAPI {
    let inner: FakeSyncAPI
    private let state = Mutex<(gated: Bool, waiter: CheckedContinuation<Void, Never>?)>((true, nil))

    init(_ inner: FakeSyncAPI) { self.inner = inner }

    var isWaiting: Bool { state.withLock { $0.waiter != nil } }

    func open() { state.withLock { $0.waiter?.resume(); $0.waiter = nil } }

    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        let wait = state.withLock { s in defer { s.gated = false }; return s.gated }
        let response = try await inner.sync(request)
        if wait { await withCheckedContinuation { c in state.withLock { $0.waiter = c } } }
        return response
    }
}

struct FailingSyncAPI: SyncAPI {
    func sync(_ request: SyncRequest) async throws -> SyncResponse { throw APIError.transport("offline") }
}
