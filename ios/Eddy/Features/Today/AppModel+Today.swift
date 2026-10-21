import Foundation

/// The Today tab's bridge to M1's live workout and sync.
extension AppModel: TodayWorkoutHost {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        guard activeSession == nil else { throw TodayActionError.workoutInProgress }
        activeSession = try WorkoutSession.start(
            template: template, name: name, plannedWorkoutId: plannedWorkoutId,
            defaultRestS: settings?.defaultRestS ?? 120, profileId: equipmentProfileId ?? todaysProfileId(), in: context)
        prepareRestTimer()
    }

    func syncSoon() {
        requestSync()
    }

    func pullBeforeStart(timeout: TimeInterval) async {
        await syncNow(timeout: timeout)
    }
}
