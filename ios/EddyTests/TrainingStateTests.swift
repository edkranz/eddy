import Foundation
import Testing
@testable import Eddy

struct TrainingStateTests {
    // Same shape as backend/src/engine/__fixtures__/state.json "expected" (trimmed to 2 muscles).
    static let json = """
    {
      "as_of": "2026-09-30T08:00:00.000Z", "params_version": 1,
      "muscles": [
        { "id": "chest", "recovery_pct": 82.3, "ready_at": "2026-10-01T02:50:03.732Z", "weekly_hard_sets": 3, "target_min": 10, "target_max": 20 },
        { "id": "quads", "recovery_pct": 100, "ready_at": null, "weekly_hard_sets": 0, "target_min": 12, "target_max": 18 }
      ],
      "exercises_next": [
        { "exercise_id": "barbell-bench-press", "last_performed_at": "2026-09-29T08:00:00.000Z", "e1rm_trend": null,
          "next_target": { "action": "increase_load", "weight_kg": 102.5, "added_kg": null, "assist_kg": null, "reps": [6, 6, 6], "hold_s": null, "reps_min": 6, "reps_max": 10, "rir_target": 2 } },
        { "exercise_id": "pull-up", "last_performed_at": "2026-09-27T07:00:00.000Z", "e1rm_trend": "flat",
          "next_target": { "action": "something_new", "weight_kg": null, "added_kg": 0, "assist_kg": null, "reps": [9, 8, 8], "hold_s": null, "reps_min": 6, "reps_max": 10, "rir_target": 2 },
          "deload_flag": { "reasons": ["e1rm_stall"] } }
      ],
      "skills": [], "activities_7d": null, "protein": null, "gtg": [], "equipment_profile_today": null
    }
    """

    @Test func decodesServerShape() throws {
        let state = try TrainingState.decode(Data(Self.json.utf8))
        #expect(state.paramsVersion == 1)
        #expect(state.asOf == Date(timeIntervalSince1970: 1_790_755_200))
        #expect(state.muscles[0].recoveryPct == 82.3)
        #expect(state.muscles[0].readyAt != nil)
        #expect(state.muscles[1].readyAt == nil)
        #expect(state.exercisesNext[0].nextTarget?.action == .increaseLoad)
        #expect(state.exercisesNext[0].nextTarget?.reps == [6, 6, 6])
        #expect(state.exercisesNext[1].e1rmTrend == .flat)
        #expect(state.exercisesNext[1].deloadFlag?.reasons == ["e1rm_stall"])
    }

    @Test func unknownActionDecodesAsUnknown() throws {
        let state = try TrainingState.decode(Data(Self.json.utf8))
        #expect(state.exercisesNext[1].nextTarget?.action == .unknown)
    }

    @Test func acceptsDatesWithoutFractionalSeconds() throws {
        let json = Self.json.replacingOccurrences(of: "2026-09-30T08:00:00.000Z", with: "2026-09-30T08:00:00Z")
        let state = try TrainingState.decode(Data(json.utf8))
        #expect(state.asOf == Date(timeIntervalSince1970: 1_790_755_200))
    }

    /// A real GET /v1/training-state response from the final end-to-end run (wrangler dev, a week of workouts, a run,
    /// GTG, food logs, a skill goal and equipment profiles): every section M3–M9 added decodes.
    @Test func decodesARealServerResponseWithEverySectionFilled() throws {
        final class Token {}
        let url = try #require(Bundle(for: Token.self).url(forResource: "training-state-e2e", withExtension: "json"))
        let state = try TrainingState.decode(Data(contentsOf: url))
        #expect(state.muscles.count == 22)
        #expect(state.muscles.contains { $0.readyAt != nil })
        #expect(state.exercisesNext.count == 3)
        #expect(state.exercisesNext.allSatisfy { $0.nextTarget?.action != .unknown })
        #expect(state.exercisesNext.first { $0.exerciseId == "pullups" }?.nextTarget?.addedKg == 10)
        #expect(state.skills.first?.skillId == "front-lever")
        #expect(state.activities7d?.runKm == 10)
        #expect(state.activities7d?.lastHardRunAt != nil)
        #expect(state.protein?.targetG == 144)
        #expect(state.gtg.first?.exerciseId == "pushups")
        #expect(state.gtg.first?.warning != nil)
        #expect(state.equipmentProfileToday != nil)
    }
}

@MainActor
struct TrainingStateStoreTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "eddy-tests-\(UUID().uuidString)/training-state.json")
    }

    @Test func refreshCachesAndReloads() async throws {
        let url = tempURL()
        let store = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: url)
        #expect(store.state == nil)
        await store.refresh()
        #expect(store.state?.muscles.count == 2)
        #expect(store.lastError == nil)
        let offline = TrainingStateStore(fetch: { throw URLError(.notConnectedToInternet) }, cacheURL: url)
        #expect(offline.state?.muscles.count == 2) // loaded from disk in init
    }

    @Test func failedRefreshKeepsCachedStateAndSetsError() async throws {
        let url = tempURL()
        let good = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: url)
        await good.refresh()
        let bad = TrainingStateStore(fetch: { throw URLError(.timedOut) }, cacheURL: url)
        await bad.refresh()
        #expect(bad.state?.paramsVersion == 1)
        #expect(bad.lastError != nil)
    }

    @Test func malformedResponseDoesNotOverwriteCache() async throws {
        let url = tempURL()
        let good = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: url)
        await good.refresh()
        let garbage = TrainingStateStore(fetch: { Data(#"{"nope":1}"#.utf8) }, cacheURL: url)
        await garbage.refresh()
        #expect(garbage.lastError != nil)
        let reloaded = TrainingStateStore(fetch: { Data() }, cacheURL: url)
        #expect(reloaded.state?.muscles.count == 2)
    }

    @Test func staleAfterFifteenMinutes() async throws {
        let store = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: tempURL())
        #expect(store.isStale())
        await store.refresh()
        let asOf = store.state!.asOf
        #expect(!store.isStale(now: asOf.addingTimeInterval(14 * 60)))
        #expect(store.isStale(now: asOf.addingTimeInterval(16 * 60)))
    }

    @Test func clearForgetsStateAndDeletesTheCache() async throws {
        let url = tempURL()
        let store = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: url)
        await store.refresh()
        store.clear()
        #expect(store.state == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let next = TrainingStateStore(fetch: { throw URLError(.notConnectedToInternet) }, cacheURL: url)
        #expect(next.state == nil) // another account never sees this user's heatmap
    }

    /// A refresh requested after a push while one is in flight (the post-sync refresh racing the Today card's .task)
    /// must not be dropped: the in-flight fetch may predate the push, so one more fetch runs afterwards.
    @Test func refreshRequestedDuringAnInFlightRefreshRunsAgain() async throws {
        let gate = FetchGate()
        let store = TrainingStateStore(fetch: { try await gate.fetch() }, cacheURL: tempURL())
        let first = Task { await store.refresh() }
        await gate.waitForCalls(1)
        let second = Task { await store.refresh(afterPush: true) }
        await Task.yield()
        await gate.release()
        await first.value
        await second.value
        #expect(await gate.calls == 2)
        #expect(store.state?.muscles.count == 2)
    }

    /// A refresh requested after the running fetch finished, but before its caller resumed, must fetch again
    /// (the in-flight marker is cleared in the same main-actor step that ends the fetch loop).
    @Test func refreshRequestedJustAfterAFetchFinishesIsNotDropped() async throws {
        for _ in 0..<20 {
            let gate = FetchGate()
            let store = TrainingStateStore(fetch: { try await gate.fetch() }, cacheURL: tempURL())
            let first = Task { await store.refresh() }
            await gate.waitForCalls(1)
            await gate.release()
            while store.state == nil { await Task.yield() }   // the fetch loop has ended
            await store.refresh()
            await first.value
            #expect(await gate.calls == 2)
        }
    }

    /// Sign-out while a fetch is in flight: the late response must not bring the old user's heatmap back.
    @Test func fetchThatFinishesAfterClearIsDiscarded() async throws {
        let url = tempURL()
        let gate = FetchGate()
        let store = TrainingStateStore(fetch: { try await gate.fetch() }, cacheURL: url)
        let running = Task { await store.refresh() }
        await gate.waitForCalls(1)
        store.clear()
        await gate.release()
        await running.value
        #expect(store.state == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// perf M3: a plain refresh (a card's .task, the Recovery screen) joins a fetch in flight instead of queueing one.
    @Test func aPlainRefreshDuringAFetchJoinsIt() async throws {
        let gate = FetchGate()
        let store = TrainingStateStore(fetch: { try await gate.fetch() }, cacheURL: tempURL())
        let first = Task { await store.refresh() }
        await gate.waitForCalls(1)
        let second = Task { await store.refresh() }
        let third = Task { await store.refresh() }
        await Task.yield()
        await gate.release()
        _ = await (first.value, second.value, third.value)
        #expect(await gate.calls == 1)
    }

    /// perf M3: a response that differs only in `as_of` updates `asOf` but leaves `state` (and its readers) alone.
    @Test func aNewAsOfAloneDoesNotReplaceTheState() async throws {
        let later = Locked(false)
        let store = TrainingStateStore(fetch: {
            var json = TrainingStateTests.json
            if later.value { json = json.replacingOccurrences(of: "2026-09-30T", with: "2026-10-01T") }
            return Data(json.utf8)
        }, cacheURL: tempURL())
        await store.refresh()
        let firstAsOf = try #require(store.asOf)
        let changed = ObservationFlag()
        withObservationTracking { _ = store.state } onChange: { changed.fire() }
        later.mutate { $0 = true }
        await store.refresh()
        #expect(store.asOf != firstAsOf)
        #expect(changed.fired == false)
    }

    @Test func lookups() async throws {
        let store = TrainingStateStore(fetch: { Data(TrainingStateTests.json.utf8) }, cacheURL: tempURL())
        await store.refresh()
        #expect(store.recoveryById["chest"] == 82.3)
        #expect(store.next(for: "pull-up")?.e1rmTrend == .flat)
        #expect(store.next(for: "nope") == nil)
    }
}

/// Test double: the first fetch waits until released; later fetches return at once.
actor FetchGate {
    private(set) var calls = 0
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fetch() async throws -> Data {
        calls += 1
        if calls == 1 && !released {
            await withCheckedContinuation { waiters.append($0) }
        }
        return Data(TrainingStateTests.json.utf8)
    }

    func waitForCalls(_ n: Int) async {
        while calls < n { await Task.yield() }
    }

    func release() {
        released = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
