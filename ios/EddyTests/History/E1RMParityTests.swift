import Foundation
import Testing
@testable import Eddy

private struct E1RMFixture: Decodable {
    struct Case: Decodable {
        let name: String
        let trackingType: String
        let bwFactor: Double?
        let bodyweightKg: Double?
        let set: FixtureSet
        let expected: Expected?
    }
    struct FixtureSet: Decodable {
        let type: String
        let weightKg: Double?
        let addedKg: Double?
        let assistKg: Double?
        let reps: Int?
        let rir: Int?
    }
    struct Expected: Decodable {
        let value: Double
        let approximate: Bool
    }
    let cases: [Case]
}

struct E1RMParityTests {
    @Test func matchesTheSharedBackendFixture() throws {
        let fixture = try RepoFixtures.decode(E1RMFixture.self, "backend/src/engine/__fixtures__/e1rm.json")
        #expect(fixture.cases.count == 18)
        for c in fixture.cases {
            let result = E1RM.estimate(
                LoadSet(type: c.set.type, weightKg: c.set.weightKg, addedKg: c.set.addedKg,
                        assistKg: c.set.assistKg, reps: c.set.reps, rir: c.set.rir),
                LoadContext(trackingType: c.trackingType, bwFactor: c.bwFactor, bodyweightKg: c.bodyweightKg))
            if let expected = c.expected {
                #expect(result.map { E1RM.round1($0.value) } == expected.value, "\(c.name)")
                #expect(result?.approximate == expected.approximate, "\(c.name)")
            } else {
                #expect(result == nil, "\(c.name)")
            }
        }
    }

    @Test func bodyweightUsesTheLatestPointOrTheEarliest() throws {
        let points = [
            BodyweightPoint(at: try RepoFixtures.isoDate("2026-08-01T00:00:00.000Z"), kg: 80),
            BodyweightPoint(at: try RepoFixtures.isoDate("2026-09-05T00:00:00.000Z"), kg: 82),
        ]
        #expect(E1RM.bodyweight(at: try RepoFixtures.isoDate("2026-09-04T00:00:00.000Z"), in: points) == 80)
        #expect(E1RM.bodyweight(at: try RepoFixtures.isoDate("2026-09-05T00:00:00.000Z"), in: points) == 82)
        #expect(E1RM.bodyweight(at: try RepoFixtures.isoDate("2026-01-01T00:00:00.000Z"), in: points) == 80)
        #expect(E1RM.bodyweight(at: .now, in: []) == nil)
    }
}
