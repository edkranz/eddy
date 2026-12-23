import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct HealthImporterTests {
    let container: ModelContainer
    let defaults = HealthTestSupport.defaults()
    let fake = FakeHealthService()
    init() throws { container = try HealthTestSupport.container() }
    var context: ModelContext { container.mainContext }
    func importer() -> HealthImporter { HealthImporter(service: fake, context: context, defaults: defaults) }
    func activities() throws -> [ImportedActivity] { try context.fetch(FetchDescriptor<ImportedActivity>()) }

    @Test func importsWorkoutsAndStoresAnchor() async throws {
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        let result = try await importer().importWorkouts()
        #expect(result.added == 1)
        let a = try #require(try activities().first)
        #expect(a.hkUuid == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(a.type == "run")
        #expect(a.distanceM == 10_000)
        #expect(a.hrAvg == 165)
        #expect(a.ascentM == 120)
        #expect(a.descentM == nil)
        #expect(a.needsSync)
        #expect(defaults.data(forKey: HealthDefaults.workoutAnchor) == Data([1]))
    }

    @Test func secondDeliveryUpdatesInPlaceAndKeepsOverride() async throws {
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        _ = try await importer().importWorkouts()
        let a = try #require(try activities().first)
        a.setIntensityOverride(.hard)

        var edited = HealthWorkout.sampleRun
        edited.hrAvg = 170
        edited.descentM = 90
        fake.workoutBatches = [HealthWorkoutBatch(added: [edited], deleted: [], newAnchor: Data([2]))]
        let result = try await importer().importWorkouts()

        #expect(result.added == 0)
        #expect(result.updated == 1)
        #expect(result.deleted == 0)
        #expect(try activities().count == 1)
        #expect(a.hrAvg == 170)
        #expect(a.descentM == 90)
        #expect(a.intensityOverride == "hard")
        #expect(fake.workoutAnchorsSeen == [nil, Data([1])])
    }

    @Test func laterDeliveryWithoutDescentKeepsTheRouteDescent() async throws {
        var withDescent = HealthWorkout.sampleRun
        withDescent.descentM = 140
        fake.workoutBatches = [
            HealthWorkoutBatch(added: [withDescent], deleted: [], newAnchor: Data([1])),
            HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([2])),
        ]
        _ = try await importer().importWorkouts()
        _ = try await importer().importWorkouts()
        #expect(try activities().first?.descentM == 140)
    }

    @Test func deletedWorkoutBecomesTombstone() async throws {
        fake.workoutBatches = [
            HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1])),
            HealthWorkoutBatch(added: [], deleted: [HealthWorkout.sampleRun.uuid], newAnchor: Data([2])),
        ]
        _ = try await importer().importWorkouts()
        let result = try await importer().importWorkouts()
        #expect(result.deleted == 1)
        #expect(try activities().first?.deletedAt != nil)
    }

    @Test func bodyMassIsDeduplicated() async throws {
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        context.insert(BodyMeasurement(id: UUID(), kind: "weight", value: 80.4, unit: "kg", source: "healthkit", at: at))
        fake.bodyMassBatches = [HealthBodyMassBatch(
            added: [
                HealthBodyMassSample(uuid: UUID(), kg: 80.4, at: at),
                HealthBodyMassSample(uuid: UUID(), kg: 80.1, at: at.addingTimeInterval(86_400)),
                HealthBodyMassSample(uuid: UUID(), kg: 80.1, at: at.addingTimeInterval(86_400)),
            ],
            deleted: [], newAnchor: Data([9])
        )]
        #expect(try await importer().importBodyMass() == 1)
        let weights = try context.fetch(FetchDescriptor<BodyMeasurement>())
        #expect(weights.count == 2)
        #expect(weights.allSatisfy { $0.source == "healthkit" && $0.unit == "kg" && $0.kind == "weight" })
        #expect(defaults.data(forKey: HealthDefaults.bodyMassAnchor) == Data([9]))
    }

    @Test func profileFillsOnlyMissingFieldsAndRestingHR() async throws {
        let settings = UserSettings(id: UUID())
        settings.birthYear = 1985
        settings.serverSeq = 1
        context.insert(settings)
        settings.needsSync = false
        fake.healthProfile = HealthProfile(birthYear: 1990, sex: "male")
        fake.restingHR = 51.6

        #expect(try await importer().importProfile())
        #expect(settings.birthYear == 1985)
        #expect(settings.sex == "male")
        #expect(settings.hrRest == 52)
        #expect(settings.needsSync)

        settings.needsSync = false
        fake.restingHR = 52.3
        #expect(try await importer().importProfile() == false)
        #expect(settings.needsSync == false)
    }

    /// After a reinstall the row holds defaults until the first download. Filling it in would make it look like the user's
    /// newest edit; the import fills what is missing on a later run, once the real row is here.
    @Test func profileLeavesAPlaceholderSettingsRowAlone() async throws {
        let settings = try UserSettings.current(userId: UUID(), in: context)
        fake.healthProfile = HealthProfile(birthYear: 1990, sex: "male")
        fake.restingHR = 51.6
        #expect(try await importer().importProfile() == false)
        #expect(settings.birthYear == nil)
        #expect(settings.needsSync == false)
    }

    @Test func restingHRNotWrittenWhenToggleOff() async throws {
        let settings = UserSettings(id: UUID())
        settings.serverSeq = 1
        context.insert(settings)
        defaults.set(false, forKey: HealthDefaults.useHealthRestingHR)
        fake.restingHR = 50
        _ = try await importer().importProfile()
        #expect(settings.hrRest == nil)
    }

    @Test func runReportsASummaryAndStampsLastImport() async throws {
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        let summary = try await importer().run()
        #expect(summary.activitiesAdded == 1)
        #expect(defaults.object(forKey: HealthDefaults.lastImportAt) != nil)
    }

    @Test func redeliveryUpdatesTheLiveRowNotAMergedTombstone() async throws {
        let hk = HealthWorkout.sampleRun.uuid.uuidString.lowercased()
        let tombstone = ImportedActivity(hkUuid: hk, type: "run", startedAt: .distantPast, endedAt: .distantPast)
        tombstone.deletedAt = .now
        tombstone.needsSync = false
        context.insert(tombstone)
        let live = ImportedActivity(hkUuid: hk, type: "run", startedAt: .distantPast, endedAt: .distantPast)
        live.needsSync = false
        context.insert(live)
        try context.save()
        fake.workoutBatches = [HealthWorkoutBatch(added: [.sampleRun], deleted: [], newAnchor: Data([1]))]
        let result = try await importer().importWorkouts()
        #expect(result.updated == 1)
        #expect(live.hrAvg == 165)
        #expect(live.needsSync)
        #expect(tombstone.hrAvg == nil)
        #expect(tombstone.needsSync == false)
    }

    /// perf: a first import brings years of workouts; their local rows are looked up in one fetch per batch (chunked),
    /// not one per workout. A workout delivered twice in one batch still updates the row it just inserted, and a
    /// deletion in the same batch finds it.
    @Test func aBatchLooksUpItsRowsInOneFetch() async throws {
        let runs = (0..<120).map { i in
            var run = HealthWorkout.sampleRun
            run.uuid = UUID()
            run.start = run.start.addingTimeInterval(Double(i) * 86_400)
            run.end = run.end.addingTimeInterval(Double(i) * 86_400)
            return run
        }
        var again = runs[0]
        again.hrAvg = 150
        fake.workoutBatches = [HealthWorkoutBatch(added: runs + [again], deleted: [runs[1].uuid], newAnchor: Data([1]))]
        let importer = importer()

        let result = try await importer.importWorkouts()

        #expect(importer.activityFetches == 1)
        #expect(result.added == 120)
        #expect(result.updated == 1)
        #expect(result.deleted == 1)
        let rows = try activities()
        #expect(rows.count == 120)
        #expect(rows.first { $0.hkUuid == runs[0].uuid.uuidString.lowercased() }?.hrAvg == 150)
        #expect(rows.first { $0.hkUuid == runs[1].uuid.uuidString.lowercased() }?.deletedAt != nil)

        // 1,200 more in the next delivery: three chunks, not 1,200 fetches.
        let more = (0..<1_200).map { _ in var run = HealthWorkout.sampleRun; run.uuid = UUID(); return run }
        fake.workoutBatches = [HealthWorkoutBatch(added: more, deleted: [], newAnchor: Data([2]))]
        _ = try await importer.importWorkouts()
        #expect(importer.activityFetches == 1 + 3)
    }
}
