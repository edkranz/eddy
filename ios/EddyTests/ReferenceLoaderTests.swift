import Foundation
import SwiftData
import Testing
@testable import Eddy

struct FakeReferenceAPI: ReferenceAPI {
    let payload: Data
    func reference(since: Int) async throws -> ReferencePayload {
        try JSONDecoder().decode(ReferencePayload.self, from: payload)
    }
}

@MainActor
struct ReferenceLoaderTests {
    static let bundled = json([
        "version": 2,
        "muscles": [["id": "chest", "name": "Chest", "region": "upper", "musclemap_ids": [], "tau_h": 30,
                     "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 2]],
        "exercises": [["id": "pushups", "user_id": NSNull(), "name": "Pushups", "source": "free-exercise-db",
                       "category": "calisthenics", "equipment": [], "instructions": ["Push."],
                       "tracking_type": "bodyweight_reps", "bw_factor": 0.64, "eccentric_heavy": false,
                       "straight_arm": false, "muscles": [["muscle_id": "chest", "role": "primary"]], "media": [],
                       "aliases": ["push-up"], "ref_version": 2, "created_at": "2026-09-30T00:00:00.000Z",
                       "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": NSNull()]],
        "skills": [], "skill_steps": [], "skill_step_prereqs": [], "foods": [],
    ])

    @Test func loadsBundledOnFirstLaunchOnly() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let loader = ReferenceLoader(context: context, api: nil, defaults: defaults, bundled: { Self.bundled })
        #expect(try loader.loadBundledIfNeeded() == true)
        #expect(loader.version == 2)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.name) == ["Pushups"])
        #expect(try loader.loadBundledIfNeeded() == false)
    }

    @Test func appliesServerDeltaAndBumpsVersion() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let delta = json(["version": 3, "muscles": [],
                          "exercises": [["id": "pushups", "name": "Push-up", "source": "free-exercise-db",
                                         "category": "calisthenics", "equipment": [], "instructions": [],
                                         "tracking_type": "bodyweight_reps", "muscles": [["muscle_id": "chest", "role": "primary"]],
                                         "media": [], "aliases": [], "created_at": "2026-09-30T00:00:00.000Z",
                                         "updated_at": "2026-10-01T00:00:00.000Z", "deleted_at": NSNull()]]])
        let loader = ReferenceLoader(context: context, api: FakeReferenceAPI(payload: delta), defaults: defaults,
                                     bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try await loader.refresh() == 3)
        #expect(try Exercise.find(id: "pushups", in: context)?.name == "Push-up")
    }

    @Test func appliesReferenceFoodsFromTheServerDelta() async throws {
        let context = try makeContext()
        let delta = json(["version": 3, "foods": [["id": "afcd-f003729", "source": "afcd", "name": "Egg, chicken, whole, raw",
                                                   "brand": NSNull(), "barcode": NSNull(), "protein_per_100g": 12.6,
                                                   "kcal_per_100g": 127.4, "servings": [], "ref_version": 3]]])
        let loader = ReferenceLoader(context: context, api: FakeReferenceAPI(payload: delta), defaults: makeDefaults(),
                                     bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try await loader.refresh() == 3)
        let foods = try context.fetch(FetchDescriptor<Food>())
        #expect(foods.map(\.id) == ["afcd-f003729"])
        #expect(foods.first?.proteinPer100g == 12.6)
    }

    @Test func upToDateResponseChangesNothing() async throws {
        let context = try makeContext()
        let loader = ReferenceLoader(context: context, api: FakeReferenceAPI(payload: json(["version": 2])),
                                     defaults: makeDefaults(), bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try await loader.refresh() == 2)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).count == 1)
    }

    @Test func referenceRowsDoNotEnterTheOutbox() throws {
        let context = try makeContext()
        let loader = ReferenceLoader(context: context, api: nil, defaults: makeDefaults(), bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try Exercise.fetchDirty(in: context).isEmpty)
    }

    @Test func appBundleShipsAReferenceFile() throws {
        let data = try ReferenceLoader.bundledReferenceData()
        let payload = try JSONDecoder().decode(ReferencePayload.self, from: data)
        #expect(payload.version >= 0)
        #expect(!(payload.exercises ?? []).isEmpty)
    }

    // MARK: perf LOW

    /// The app ships data/version.json beside reference.json; they must name the same version, or launch would skip a
    /// newer bundled reference (or re-read it every time).
    @Test func theBundledVersionSidecarMatchesTheBundledReference() throws {
        let shipped = try #require(ReferenceLoader.bundledReferenceVersion())
        let data = try ReferenceLoader.bundledReferenceData()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["version"] as? Int == shipped)
    }

    /// With the shipped version already loaded, launch never reads the 2 MB file.
    @MainActor @Test func anUpToDateLaunchSkipsTheBundledFile() throws {
        let defaults = makeDefaults()
        defaults.set(15, forKey: ReferenceLoader.versionKey)
        var reads = 0
        let loader = ReferenceLoader(context: try makeContext(), api: nil, defaults: defaults,
                                     bundled: { reads += 1; return Self.bundled }, bundledVersion: { 15 })
        #expect(try loader.loadBundledIfNeeded() == false)
        #expect(reads == 0)
        let stale = ReferenceLoader(context: try makeContext(), api: nil, defaults: defaults,
                                    bundled: { reads += 1; return Self.bundled }, bundledVersion: { 16 })
        _ = try stale.loadBundledIfNeeded()
        #expect(reads == 1)
    }
}
