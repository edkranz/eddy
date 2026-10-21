import Foundation

/// The Today tab's bridge to M1's live workout and sync.
extension AppModel: TodayWorkoutHost {
    func startPlannedWorkout(name: String, template: TemplateDoc, plannedWorkoutId: UUID, equipmentProfileId: UUID?) throws {
        guard activeSession == nil else { throw TodayActionError.workoutInProgress }
        activeSession = try WorkoutSession.start(
            template: template, name: name, plannedWorkoutId: plannedWorkoutId,
            defaultRestS: settings?.defaultRestS ?? 120, profileId: equipmentProfileId ?? todaysProfileId(), in: context)
        prepareRestTimer()
        if isUITesting { scheduleUITestPlanRevision(plannedWorkoutId) }
    }

    /// With `-eddy-ui-plan-revision` (UI tests only): two seconds into a plan's workout the plan's doc changes as a
    /// coach's edit would: push-ups go and a curl comes in. The bench press is left as it is.
    static let planRevisionArgument = "-eddy-ui-plan-revision"

    private func scheduleUITestPlanRevision(_ planId: UUID) {
        guard ProcessInfo.processInfo.arguments.contains(Self.planRevisionArgument) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard let plan = try? PlannedWorkout.find(id: planId, in: context), var doc = plan.templateDoc,
                  !doc.blocks.isEmpty else { return }
            doc.blocks[0].items.removeAll { $0.exerciseId == "pushups" }
            doc.blocks[0].items.append(TemplateItem(exerciseId: "dumbbell-bicep-curl", restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 12, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 12, rirTarget: 2),
            ]))
            plan.editDoc(doc)
            try? context.save()
            applyPlanChanges()
        }
    }

    func syncSoon() {
        requestSync()
    }

    func pullBeforeStart(timeout: TimeInterval) async {
        await syncNow(timeout: timeout)
    }
}
