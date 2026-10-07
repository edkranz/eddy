import Foundation
import Observation
import SwiftData

/// Owns the Health lifecycle: authorization, import → export → sync, observers and background refresh.
@MainActor
@Observable
final class HealthSyncCoordinator {
    private(set) var isRunning = false
    /// True while the Health permission sheet is up (Settings and onboarding show a spinner).
    private(set) var isAuthorizing = false
    /// Stored (not read from defaults on demand) so views update the moment authorization completes.
    private(set) var hasRequestedAuthorization: Bool
    private(set) var lastImportAt: Date?
    private(set) var lastError: String?

    @ObservationIgnored private let service: any HealthService
    @ObservationIgnored private let importer: HealthImporter
    @ObservationIgnored private let exporter: WorkoutHealthExporter
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let syncNow: @MainActor () async -> Void
    @ObservationIgnored private var finishObserver: (any NSObjectProtocol)?

    init(
        service: any HealthService,
        context: ModelContext,
        defaults: UserDefaults = .standard,
        syncNow: @escaping @MainActor () async -> Void,
        importer: HealthImporter? = nil,
        exporter: WorkoutHealthExporter? = nil
    ) {
        self.service = service
        self.defaults = defaults
        self.syncNow = syncNow
        self.importer = importer ?? HealthImporter(service: service, context: context, defaults: defaults)
        self.exporter = exporter ?? WorkoutHealthExporter(service: service, context: context, defaults: defaults)
        self.hasRequestedAuthorization = defaults.bool(forKey: HealthDefaults.requested)
        self.lastImportAt = (defaults.object(forKey: HealthDefaults.lastImportAt) as? Double).map(Date.init(timeIntervalSince1970:))
        self.finishObserver = NotificationCenter.default.addObserver(forName: .eddyWorkoutFinished, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.workoutFinished() }
        }
    }

    var isAvailable: Bool { service.isAvailable }
    func requestAuthorization() async {
        guard service.isAvailable else {
            lastError = "Apple Health isn't available on this device."
            return
        }
        isAuthorizing = true
        do {
            try await service.requestAuthorization()
        } catch {
            isAuthorizing = false
            lastError = error.localizedDescription
            return
        }
        defaults.set(true, forKey: HealthDefaults.requested)
        hasRequestedAuthorization = true
        isAuthorizing = false
        if defaults.object(forKey: HealthDefaults.exportSince) == nil {
            defaults.set(Date.now.timeIntervalSince1970, forKey: HealthDefaults.exportSince)
        }
        await startBackgroundObservation()
        await importAndSync()
    }

    /// Pull first on a fresh install so re-imported workouts merge with server rows, then import, export and push.
    func importAndSync() async {
        guard hasRequestedAuthorization, service.isAvailable, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        if defaults.integer(forKey: HealthDefaults.syncCursor) == 0 { await syncNow() }
        var imported = false
        do {
            let summary = try await importer.run()
            imported = summary != HealthImportSummary()
            lastImportAt = .now
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        let exported = await exporter.exportPending()
        // Push only when the import changed rows (a run with nothing new no longer costs a sync; the app's own
        // refresh pulls on activation and in background refresh).
        if imported || exported > 0 { await syncNow() }
    }

    func workoutFinished() async {
        guard hasRequestedAuthorization else { return }
        _ = await exporter.exportPending()
    }

    /// Pushes local edits such as an intensity override.
    func pushEdits() async { await syncNow() }

    func startBackgroundObservation() async {
        guard hasRequestedAuthorization, service.isAvailable else { return }
        await service.startObserving { [weak self] in
            await self?.importAndSync()
        }
    }

    func backgroundRefresh() async {
        await importAndSync()
        BackgroundRefresh.schedule()
    }
}
