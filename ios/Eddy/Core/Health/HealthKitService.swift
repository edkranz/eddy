import CoreLocation
import Foundation
import HealthKit
import os

/// The only type in the app that talks to HealthKit.
final class HealthKitService: HealthService, @unchecked Sendable {
    static let shared = HealthKitService()

    private let store = HKHealthStore()
    private let observing = OSAllocatedUnfairLock(initialState: false)
    /// Route-derived descent is only worth computing for recent workouts (engine windows are 14–21 days).
    private static let routeLookback: TimeInterval = 35 * 86_400
    private static var bpm: HKUnit { .count().unitDivided(by: .minute()) }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var readTypes: Set<HKObjectType> {
        [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute(),
            HKQuantityType(.heartRate),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.bodyMass),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKCharacteristicType(.dateOfBirth),
            HKCharacteristicType(.biologicalSex),
        ]
    }

    static var shareTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = [HKObjectType.workoutType()]
        #if DEBUG
        // Only for saveDebugSampleRun (simulator testing).
        types.insert(HKQuantityType(.heartRate))
        types.insert(HKQuantityType(.distanceWalkingRunning))
        #endif
        return types
    }

    private static var includeOwnSource: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: HealthDefaults.debugIncludeOwnSource)
        #else
        false
        #endif
    }

    static func decodeAnchor(_ data: Data?) -> HKQueryAnchor? {
        guard let data else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    static func encodeAnchor(_ anchor: HKQueryAnchor) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    // MARK: Authorization

    func requestAuthorization() async throws {
        guard isAvailable else { return }
        try await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
    }

    // MARK: Workouts

    func workouts(after anchor: Data?) async throws -> HealthWorkoutBatch {
        let descriptor = HKAnchoredObjectQueryDescriptor(predicates: [.workout()], anchor: Self.decodeAnchor(anchor))
        let result = try await descriptor.result(for: store)
        let ownBundle = HKSource.default().bundleIdentifier
        var added: [HealthWorkout] = []
        for workout in result.addedSamples {
            if workout.sourceRevision.source.bundleIdentifier == ownBundle && !Self.includeOwnSource { continue }
            guard let type = ImportedActivityType(hk: workout.workoutActivityType) else { continue }
            added.append(await map(workout, type: type))
        }
        return HealthWorkoutBatch(
            added: added,
            deleted: result.deletedObjects.map(\.uuid),
            newAnchor: Self.encodeAnchor(result.newAnchor)
        )
    }

    private func map(_ workout: HKWorkout, type: ImportedActivityType) async -> HealthWorkout {
        let heartRate = await heartRate(for: workout)
        let metadataAscent = (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        var descent = (workout.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity)?.doubleValue(for: .meter())
        var routeAscent: Double?
        let recent = workout.startDate > Date.now.addingTimeInterval(-Self.routeLookback)
        // Best effort too: a missing or unreadable route leaves descent to the server's "descent = ascent" fallback.
        if descent == nil, recent, type == .run || type == .walk, let route = (try? await elevationFromRoute(of: workout)) ?? nil {
            descent = route.descentM
            routeAscent = route.ascentM
        }
        return HealthWorkout(
            uuid: workout.uuid,
            type: type,
            start: workout.startDate,
            end: workout.endDate,
            distanceM: distance(for: workout, type: type),
            hrAvg: heartRate.avg,
            hrMax: heartRate.max,
            ascentM: metadataAscent ?? routeAscent,
            descentM: descent,
            meta: ActivityMeta(
                sourceBundleId: workout.sourceRevision.source.bundleIdentifier,
                sourceName: workout.sourceRevision.source.name,
                deviceName: workout.device?.name,
                deviceModel: workout.device?.model,
                productType: workout.sourceRevision.productType
            )
        )
    }

    private func distance(for workout: HKWorkout, type: ImportedActivityType) -> Double? {
        let identifier: HKQuantityTypeIdentifier
        switch type {
        case .run, .walk: identifier = .distanceWalkingRunning
        case .cycle: identifier = .distanceCycling
        case .swim: identifier = .distanceSwimming
        case .yoga, .flexibility, .other: return nil
        }
        return workout.statistics(for: HKQuantityType(identifier))?.sumQuantity()?.doubleValue(for: .meter())
    }

    private func heartRate(for workout: HKWorkout) async -> (avg: Double?, max: Double?) {
        let type = HKQuantityType(.heartRate)
        if let stats = workout.statistics(for: type), let avg = stats.averageQuantity() {
            return (avg.doubleValue(for: Self.bpm), stats.maximumQuantity()?.doubleValue(for: Self.bpm))
        }
        // Some third-party apps do not associate HR samples with the workout: average everything in its interval.
        let interval = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate, options: .strictStartDate)
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: interval),
            options: [.discreteAverage, .discreteMax]
        )
        // Best effort: a workout logged without a watch has no HR samples, and HealthKit may report "no data" as an
        // error. One such workout must not fail the whole import (the anchor would never advance).
        let stats = (try? await query.result(for: store)) ?? nil
        return (stats?.averageQuantity()?.doubleValue(for: Self.bpm), stats?.maximumQuantity()?.doubleValue(for: Self.bpm))
    }

    private func elevationFromRoute(of workout: HKWorkout) async throws -> (ascentM: Double, descentM: Double)? {
        let routes = try await HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: []
        ).result(for: store)
        var points: [AltitudePoint] = []
        for route in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                points.append(AltitudePoint(altitude: location.altitude, verticalAccuracy: location.verticalAccuracy))
            }
        }
        return ElevationCalculator.gainAndLoss(points)
    }

    // MARK: Body mass, resting HR, profile

    func bodyMass(after anchor: Data?) async throws -> HealthBodyMassBatch {
        let descriptor = HKAnchoredObjectQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass))],
            anchor: Self.decodeAnchor(anchor)
        )
        let result = try await descriptor.result(for: store)
        let kg = HKUnit.gramUnit(with: .kilo)
        return HealthBodyMassBatch(
            added: result.addedSamples.map { HealthBodyMassSample(uuid: $0.uuid, kg: $0.quantity.doubleValue(for: kg), at: $0.startDate) },
            deleted: result.deletedObjects.map(\.uuid),
            newAnchor: Self.encodeAnchor(result.newAnchor)
        )
    }

    func latestRestingHeartRate() async throws -> Double? {
        let lastMonth = HKQuery.predicateForSamples(withStart: Date.now.addingTimeInterval(-30 * 86_400), end: nil)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: lastMonth)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        return try await descriptor.result(for: store).first?.quantity.doubleValue(for: Self.bpm)
    }

    func profile() async throws -> HealthProfile {
        let year = (try? store.dateOfBirthComponents())?.year
        let sex: String?
        switch (try? store.biologicalSex())?.biologicalSex {
        case .male?: sex = "male"
        case .female?: sex = "female"
        default: sex = nil
        }
        return HealthProfile(birthYear: year, sex: sex)
    }

    // MARK: Writing

    func save(_ workout: HealthWorkoutToSave) async throws {
        // Idempotent: Health is shared between a user's iPhones (and survives a reinstall), so a workout another
        // install already wrote, tagged with the Eddy workout id, is not written twice.
        let externalId = workout.eddyWorkoutId.uuidString.lowercased()
        let existing = try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [externalId]))],
            sortDescriptors: [],
            limit: 1
        ).result(for: store)
        if !existing.isEmpty { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = workout.kind.hkActivityType
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: workout.start)
        try await builder.addMetadata([
            HKMetadataKeyExternalUUID: workout.eddyWorkoutId.uuidString.lowercased(),
            HKMetadataKeyIndoorWorkout: true,
        ])
        try await builder.endCollection(at: workout.end)
        _ = try await builder.finishWorkout()
    }

    // MARK: Observing

    /// What wakes the app in the background, and how often at most. Hourly for workouts too (was `.immediate`):
    /// `.immediate` woke the app for every workout any app saved, edited or deleted (each wake a launch, an import
    /// and a sync); hourly caps that at one wake an hour and coalesces several changes into it. Nothing waits on it:
    /// opening the app imports straight away, and the server's view (recovery, Claude's plans) is at most an hour
    /// behind instead of minutes.
    static var backgroundDeliveries: [(type: HKSampleType, frequency: HKUpdateFrequency)] {
        [
            (HKObjectType.workoutType(), .hourly),
            (HKQuantityType(.bodyMass), .hourly),
        ]
    }

    func startObserving(onChange: @escaping @Sendable () async -> Void) async {
        guard isAvailable else { return }
        let alreadyObserving = observing.withLock { started -> Bool in
            defer { started = true }
            return started
        }
        guard !alreadyObserving else { return }
        for (type, frequency) in Self.backgroundDeliveries {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
                let done = ObserverCompletion(completionHandler)
                guard error == nil else {
                    done.call()
                    return
                }
                Task {
                    await onChange()
                    done.call()
                }
            }
            store.execute(query)
            try? await store.enableBackgroundDelivery(for: type, frequency: frequency)
        }
    }

    #if DEBUG
    /// Simulator helper: writes a 50 min, 10 km run with HR 165 and 120 m climb.
    /// Eddy skips its own workouts on import, so turn on "Import Eddy's own workouts (debug)" first.
    func saveDebugSampleRun(end: Date = .now) async throws {
        let start = end.addingTimeInterval(-50 * 60)
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: start)
        var samples: [HKSample] = (0..<50).map { minute in
            let t = start.addingTimeInterval(Double(minute) * 60)
            return HKQuantitySample(
                type: HKQuantityType(.heartRate), quantity: HKQuantity(unit: Self.bpm, doubleValue: 165),
                start: t, end: t.addingTimeInterval(60)
            )
        }
        samples.append(HKQuantitySample(
            type: HKQuantityType(.distanceWalkingRunning), quantity: HKQuantity(unit: .meter(), doubleValue: 10_000),
            start: start, end: end
        ))
        try await builder.addSamples(samples)
        try await builder.addMetadata([HKMetadataKeyElevationAscended: HKQuantity(unit: .meter(), doubleValue: 120)])
        try await builder.endCollection(at: end)
        _ = try await builder.finishWorkout()
    }
    #endif
}

/// HealthKit's observer completion handler must be called once the update is handled, which happens in a Task.
/// HealthKit allows calling it from any thread; the box only carries it across the concurrency boundary.
private final class ObserverCompletion: @unchecked Sendable {
    let call: () -> Void
    init(_ call: @escaping () -> Void) { self.call = call }
}
