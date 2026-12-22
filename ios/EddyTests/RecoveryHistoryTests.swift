import Foundation
import Testing
@testable import Eddy

struct RecoveryHistoryTests {
    private let json = """
    {"snapshots":[
      {"at":"2026-12-21T17:00:00.000Z","muscles":[
        {"id":"chest","recovery_pct":70,"ready_at":null,"weekly_hard_sets":3,"target_min":10,"target_max":20}]},
      {"at":"2026-12-20T17:00:00.000Z","muscles":[
        {"id":"chest","recovery_pct":40,"ready_at":"2026-12-22T01:00:00.000Z","weekly_hard_sets":6,"target_min":10,"target_max":20}]}
    ]}
    """

    @Test func decodesSnapshotsNewestFirst() throws {
        let snaps = try RecoverySnapshot.decodeHistory(Data(json.utf8))
        #expect(snaps.count == 2)
        #expect(snaps[0].at > snaps[1].at)
        #expect(snaps[0].recoveryById["chest"] == 70)
        #expect(snaps[1].musclesById["chest"]?.readyAt != nil)
    }

    @Test func onePerDayKeepsTheLatestOfEachLocalDay() throws {
        let tz = try #require(TimeZone(identifier: "Australia/Sydney"))
        func snap(_ iso: String) -> RecoverySnapshot {
            RecoverySnapshot(at: ISO8601.date(from: iso)!, muscles: [])
        }
        // 17:00Z and 20:00Z on the 20th are both 21 Dec in Sydney; 17:00Z on the 21st is 22 Dec.
        let all = [snap("2026-12-20T17:00:00.000Z"), snap("2026-12-20T20:00:00.000Z"), snap("2026-12-21T17:00:00.000Z")]
        let days = RecoverySnapshot.onePerDay(all, timeZone: tz)
        #expect(days.map(\.at) == [all[2].at, all[1].at])
    }

    @Test func endpointAsksForTheHistory() {
        let e = Endpoints.trainingStateHistory(limit: 10)
        #expect(e.path == "/v1/training-state/history")
        #expect(e.query == [URLQueryItem(name: "limit", value: "10")])
    }

    @MainActor
    @Test func storeKeepsItsListWhenTheFetchFails() async throws {
        let ok = RecoveryHistoryStore(fetch: { Data(self.json.utf8) })
        await ok.load()
        #expect(ok.snapshots.count == 2)
        let bad = RecoveryHistoryStore(fetch: { throw URLError(.notConnectedToInternet) })
        await bad.load()
        #expect(bad.snapshots.isEmpty)
    }
}
