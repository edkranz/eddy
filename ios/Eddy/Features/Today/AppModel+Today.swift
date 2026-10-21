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
    /// coach's edit would: push-ups go, a curl comes in and the bench press gets a fourth set (so an untouched bench
    /// would be replaced).
    static let planRevisionArgument = "-eddy-ui-plan-revision"

    private func scheduleUITestPlanRevision(_ planId: UUID) {
        guard ProcessInfo.processInfo.arguments.contains(Self.planRevisionArgument) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard let plan = try? PlannedWorkout.find(id: planId, in: context), var doc = plan.templateDoc,
                  !doc.blocks.isEmpty else { return }
            doc.blocks[0].items.removeAll { $0.exerciseId == "pushups" }
            if let bench = doc.blocks[0].items.firstIndex(where: { $0.exerciseId.contains("bench-press") }),
               let last = doc.blocks[0].items[bench].sets.last {
                doc.blocks[0].items[bench].sets.append(last)
            }
            doc.blocks[0].items.append(TemplateItem(exerciseId: "dumbbell-bicep-curl", restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 12, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 10, repsMax: 12, weightKg: 12, rirTarget: 2),
            ]))
            plan.editDoc(doc)
            try? context.save()
            applyPlanChanges()
            requestSync()   // the edit is the plan's newest doc: pushed like any local edit
        }
    }

    func syncSoon() {
        requestSync()
    }

    func pullBeforeStart(timeout: TimeInterval) async {
        await syncNow(timeout: timeout)
    }
}
