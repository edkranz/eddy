import Foundation

extension AppModel {
    /// Checks a guided session can start and, for a planned workout, marks the plan started (like `TodayActions.start`).
    /// Refused while a live workout is in progress: both would be unfinished app workouts at once.
    @discardableResult
    func beginGuided(_ session: GuidedSession) throws -> GuidedSession {
        guard activeSession == nil else { throw TodayActionError.workoutInProgress }
        if let planId = session.plannedWorkoutId, let plan = try? PlannedWorkout.find(id: planId, in: context),
           plan.statusValue == .planned {
            plan.statusValue = .started
            plan.touch()
            try? context.save()
            requestSync()
        }
        // M8: GTG prompts pause for the rest of the day while the session plays.
        gtg.guidedSessionStartedAt = .now
        Task { await notifications.rescheduleAll(reason: "guided") }
        return session
    }

    /// Spec §10 finish pipeline: the plan is done, M6's exporter writes the session to Apple Health (its classifier
    /// makes a stretch/mobility session a flexibility workout), then the workout is pushed and recovery refreshed.
    func guidedWorkoutFinished(_ workout: Workout) async {
        gtg.guidedSessionStartedAt = nil
        await notifications.rescheduleAll(reason: "guided")
        if let planId = workout.plannedWorkoutId, PlanStatusReconciler.markDone(planId: planId, in: context) {
            try? context.save()
        }
        NotificationCenter.default.post(name: .eddyWorkoutFinished, object: nil, userInfo: ["workout_id": workout.id])
        await refresh(afterLocalChange: true)
    }

    /// A discarded guided session leaves no history, so its plan is planned again.
    func guidedWorkoutDiscarded(plannedWorkoutId: UUID?) {
        gtg.guidedSessionStartedAt = nil
        Task { await notifications.rescheduleAll(reason: "guided") }
        guard let planId = plannedWorkoutId, PlanStatusReconciler.release(planId: planId, in: context) else { return }
        try? context.save()
        requestSync()
    }
}
