import Foundation
import SwiftData
import UIKit

/// The live workout's lock-screen side (notifications spec §8): the workout Live Activity, the rest that follows a
/// completed set, and the Live Activity buttons (`LiveWorkoutCommandHandling`).
extension AppModel {
    func restAlertConfig() -> RestAlertConfig {
        let prefs = notificationPrefs
        let snapshot = permissions.snapshot
        return RestAlertConfig(
            schedules: prefs.schedulesRestAlert && snapshot.status != .denied && NotificationDeviceSettings.deliversOnThisDevice(defaults),
            silent: prefs.restAlert == .silent,
            timeSensitive: prefs.timeSensitive && snapshot.timeSensitive,
            leadSeconds: prefs.restAlertLeadS,
            eddySound: FeedbackSettings.soundsEnabled())
    }

    /// Hooks the session to the Live Activity and starts it (when the settings and iOS allow).
    /// A coach's change to the plan the live workout came from (a sync pulled it, or the phone edited it): merged into
    /// the workout. A running hold keeps its exercise. Nothing happens without a workout from a plan.
    func applyPlanChanges() {
        guard let session = activeSession else { return }
        let state = holdTimer.state
        let holding = state.isActive ? Set(state.segments.map(\.setId)) : []
        _ = try? session.refreshFromPlan(protecting: holding)
    }

    func attach(_ session: WorkoutSession) {
        session.onChange = { [weak self] in self?.refreshWorkoutActivity() }
        session.onSetsRemoved = { [weak self] in self?.holdTimer.discard(ifCovers: $0) }
        attachAchievements(session)
        refreshWorkoutActivity()
    }

    /// A workout found on disk (at launch, or by a Live Activity button after a cold background launch): the rest
    /// timer's name, last time's sets for every exercise (the live screen, which loads them, may never show), the
    /// activity adopted again instead of a second one, the rest that activity still counts down (the timer lived in
    /// memory, so Pause, +N s and Skip rest act on it), and the session hooked to the activity.
    func resumeLiveWorkout(_ session: WorkoutSession) {
        restTimer.workoutName = session.workout.name
        for wex in session.exercises where activityPrevious[wex.exerciseId] == nil {
            activityPrevious[wex.exerciseId] = (try? PreviousPerformance.lastSets(
                exerciseId: wex.exerciseId, excludingWorkoutId: session.workout.id, in: context)) ?? []
        }
        workoutActivity.reconcile(liveWorkoutId: session.workout.id.wireString)
        if let shown = workoutActivity.adoptedState() {
            let restored = RestTimerState.restored(
                endsAt: shown.phase == .resting ? shown.restEndsAt : nil,
                pausedRemaining: shown.phase == .restPaused ? shown.restRemainingS.map({ TimeInterval($0) }) : nil,
                totalSeconds: TimeInterval(shown.restTotalS ?? 0), now: .now)
            restTimer.restore(restored, detail: nextSetDetail(in: session))
        }
        attach(session)
        restoreHold(in: session)
    }

    /// Starts or updates the workout Live Activity from the live session and the rest timer. Cheap to call often: the
    /// state is built only when the throttled update is sent (once per burst), and an unchanged one is not sent.
    func refreshWorkoutActivity() {
        guard let session = activeSession, session.workout.endedAt == nil else { return }
        guard notificationPrefs.showsWorkoutActivity, permissions.liveActivitiesEnabled else {
            workoutActivity.endAll()
            return
        }
        let attributes = WorkoutActivityAttributes(workoutId: session.workout.id.wireString, workoutName: session.workout.name,
                                                   startedAt: session.workout.startedAt)
        workoutActivity.startOrUpdate(attributes) { [weak self, weak session] in
            guard let self, let session, self.activeSession === session, session.workout.endedAt == nil else { return nil }
            return self.workoutActivityState(for: session)
        }
    }

    /// The workout activity's state now (the rest timer, the cursor, last time's sets).
    func workoutActivityState(for session: WorkoutSession) -> WorkoutActivityAttributes.ContentState {
        workoutActivityBuilds += 1
        return WorkoutActivityState.make(session: session, timer: restTimer.state, hold: holdTimer.state, now: .now,
                                         formatter: formatter,
                                         restAdjustS: notificationPrefs.restAdjustS, previous: activityPrevious,
                                         showRIR: tracksRIR)
    }

    /// Settings → Appearance changed: update the running workout and GTG Live Activities with their current content, so
    /// the widget redraws them in the newly shared paper.
    func redrawLiveActivities() {
        refreshWorkoutActivity()
        refreshGTGDayActivity()
    }

    /// Finish: a final "Workout done" state, dismissed after `finished_dismiss_min` (by default 0: at once).
    func finishWorkoutActivity(_ session: WorkoutSession, summary: WorkoutSummary?) {
        guard workoutActivity.activityId != nil else { return }
        var state = WorkoutActivityState.make(session: session, timer: .idle, now: .now, formatter: formatter,
                                              restAdjustS: notificationPrefs.restAdjustS, previous: activityPrevious,
                                              showRIR: tracksRIR)
        state.phase = .finished
        state.summary = summary.map { WorkoutActivityState.finishedSummary($0, formatter: formatter) }
        workoutActivity.finish(state, dismissAfter: Double(notificationPrefs.finishedDismissMin) * 60)
        activityPrevious = [:]
    }

    /// After a set of `wex` is completed (in the app or from the lock screen): the rest timer, if the exercise rests,
    /// with "Next: Bench Press · set 3 of 4 · 80 kg × 6–8" for the rest-over alert. `since`: when the set ended, if
    /// earlier (a hold that ran out while the app was in the background); the rest counts from then.
    func startRest(after wex: WorkoutExercise, in session: WorkoutSession, since: Date? = nil) {
        guard let rest = session.restSeconds(after: wex, defaultRestS: defaultRestS) else {
            refreshWorkoutActivity()
            return
        }
        restTimer.start(seconds: rest, detail: nextSetDetail(in: session), from: since)
    }

    /// The rest-over body: the next set by the cursor, or "" (the alert then says "Time for your next set.").
    /// `assumingDone`: sets the cursor passes as if ticked (a running hold's, whose rest is scheduled ahead).
    func nextSetDetail(in session: WorkoutSession, assumingDone: Set<UUID> = []) -> String {
        let state = WorkoutActivityState.make(session: session, timer: .idle, now: .now, formatter: formatter,
                                              restAdjustS: notificationPrefs.restAdjustS, previous: activityPrevious,
                                              showRIR: tracksRIR, assumingDone: assumingDone)
        guard state.nextSetId != nil else { return "" }
        return "Next: " + [state.exerciseName, state.setLabel.lowercased(), state.target].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Plan reminders (notification actions)

    /// Reminder "Start": a single plan starts like Today's Start button; a variant group opens Today to pick. So does
    /// a plan for another day (a day-before reminder from an older build, or its snooze, has Start too).
    func startPlanFromReminder(_ ids: [UUID], isVariantGroup: Bool) async {
        guard !isVariantGroup, ids.count == 1, let plan = try? PlannedWorkout.find(id: ids[0], in: context),
              plan.date == DayKey.string(.now, timeZone: timeZone) else {
            open(.today)
            return
        }
        do {
            try await TodayActions(host: self).start(plan)
            try? context.save()
        } catch {
            open(.today)   // not startable (already started elsewhere, or a workout is open): Today explains
        }
    }

    /// Reminder "Skip today": the plan, or each planned variant. Saved and rescheduled before this returns; the push
    /// runs after it under a background-task assertion (the action runs in the background and iOS would otherwise
    /// suspend the app right after), like `syncAfterGTGLog`.
    func skipPlansFromReminder(_ ids: [UUID]) async {
        let actions = TodayActions(host: self)
        for id in ids {
            guard let plan = try? PlannedWorkout.find(id: id, in: context), plan.statusValue == .planned else { continue }
            try? actions.skip(plan)
        }
        try? context.save()
        await notifications.rescheduleAll(reason: "reminder skipped")
        pushInBackground(reason: "reminder-skip")
    }

    func open(_ route: AppRoute) {
        pendingRoute = route
    }

    /// Permission or Live Activity enablement changed (spec §5.3): reschedule, and stop activities iOS turned off.
    func notificationPermissionChanged() {
        if !permissions.liveActivitiesEnabled {
            workoutActivity.endAll()
            gtgDayActivity.endAll()
        }
        guard !isUITesting, auth.userId != nil else { return }
        Task { await notifications.rescheduleAll(reason: "permission") }
    }

    /// Settings → Sounds changed: pending notifications take Eddy's sounds or the system sound (spec §8.3, §9.1).
    func feedbackSettingsChanged() {
        restTimer.refreshAlert()
        holdTimer.refreshAlerts()
        syncHoldRestAlert()
        guard !isUITesting, auth.userId != nil else { return }
        Task { await notifications.rescheduleAll(reason: "sounds") }
    }

    /// Settings changed (notifications or time zone): every schedule and both activities follow.
    func notificationSettingsChanged() {
        requestSync()
        refreshWorkoutActivity()
        restTimer.refreshAlert()   // spec §12: switching notifications off mid-workout removes the pending rest-over
        holdTimer.refreshAlerts()
        syncHoldRestAlert()
        guard !isUITesting else { return }
        Task { await notifications.rescheduleAll(reason: "settings") }
    }
}

// MARK: - Live Activity buttons

extension AppModel: LiveWorkoutCommandHandling {
    /// The live session for an intent: the open one, or the one on disk after a cold background launch. Nil for a
    /// stale or mismatched workout id (a finished or discarded workout, or a double tap), after reconciling.
    /// Reads iOS's notification settings first: after a launch in the background no view has, and the rest-over
    /// alert would lose Time Sensitive.
    private func sessionForIntent(_ workoutId: String) async -> WorkoutSession? {
        await permissions.refresh()
        if activeSession == nil, let resumed = try? WorkoutSession.resume(in: context) {
            activeSession = resumed
            resumeLiveWorkout(resumed)
        }
        guard let session = activeSession, session.workout.id.wireString == workoutId, session.workout.endedAt == nil else {
            workoutActivity.reconcile(liveWorkoutId: activeSession?.workout.id.wireString)
            return nil
        }
        return session
    }

    func completeSet(workoutId: String, setId: String) async {
        if let session = await sessionForIntent(workoutId), let id = UUID(uuidString: setId) {
            complete(id, in: session)
        }
        await settleIntent()
    }

    private func complete(_ id: UUID, in session: WorkoutSession) {
        for wex in session.exercises {
            let sets = session.sets(for: wex)
            guard let set = sets.first(where: { $0.id == id }) else { continue }
            guard !set.isCompleted else { refreshWorkoutActivity(); return }
            // The set's hold is running: Done stops it, logging the time so far (its rest follows the hold). Counting
            // down or switching sides to it, the hold goes and the set is ticked as usual.
            if holdTimer.setTicked(id) { return }
            let previous = activityPrevious[wex.exerciseId]
                ?? ((try? PreviousPerformance.lastSets(exerciseId: wex.exerciseId, excludingWorkoutId: session.workout.id,
                                                       in: context)) ?? [])
            activityPrevious[wex.exerciseId] = previous
            let match = PreviousPerformance.match(previous: previous, type: set.setType,
                                                  index: LiveWorkoutView.typeIndex(of: set, in: sets))
            // The tick logs the set as prescribed: the plan's reps and load, else last time's.
            try? session.completeAsPrescribed(set, fallback: match)
            Feedback.setLogged()
            startRest(after: wex, in: session)
            return
        }
        refreshWorkoutActivity()
    }

    func skip(workoutId: String, setId: String?) async {
        if let session = await sessionForIntent(workoutId) {
            if restTimer.isActive {
                restTimer.skip()
            } else if let setId, let id = UUID(uuidString: setId) {
                session.skipSet(id)
            }
            refreshWorkoutActivity()
        }
        await settleIntent()
    }

    func endRest(workoutId: String, nextSetId: String?, restEndsAt: Date?) async {
        if let session = await sessionForIntent(workoutId) {
            if restTimer.isActive {
                restTimer.skip()
            } else if let end = restEndsAt, Date.now.timeIntervalSince(end) >= RestTimerController.alertGrace,
                      let id = nextSetId.flatMap(UUID.init(uuidString:)) {
                // The rest ran out while the app slept and iOS still drew it at 0:00: the tap is for the set after it,
                // as on Go. Within a moment of the end the tap was meant for the running rest, so it only ends it.
                complete(id, in: session)
            }
            refreshWorkoutActivity()
        }
        await settleIntent()
    }

    func adjustRest(workoutId: String, seconds: Int) async {
        if await sessionForIntent(workoutId) != nil { restTimer.adjust(by: seconds) }
        await settleIntent()
    }

    func toggleRestPause(workoutId: String) async {
        if await sessionForIntent(workoutId) != nil { restTimer.togglePause() }
        await settleIntent()
    }

    /// The lock screen's tick while holding, counting down or switching sides. A hold that ran out while the app slept
    /// is caught up first; the stop then only applies if the hold is still on that set in the phase it was tapped in,
    /// so a tap made while counting down or switching (`switching`) never stops the side that has since started.
    func stopHold(workoutId: String, setId: String, switching: Bool) async {
        if await sessionForIntent(workoutId) != nil {
            holdTimer.checkBoundary()
            if holdTimer.state.currentSetId?.wireString == setId, let phase = holdTimer.state.phase {
                let isHolding = if case .holding = phase { true } else { false }
                if isHolding != switching { holdTimer.stop() }
            }
            refreshWorkoutActivity()
        }
        await settleIntent()
    }

    /// Before a button's intent returns (iOS may suspend the app it launched for the tap right after): the Live
    /// Activity has the change, past the 0.5 s update throttle, and the rest-over notification is scheduled.
    private func settleIntent() async {
        await achievements.settle()   // a PR set's notification
        await workoutActivity.flushNow()
        await restTimer.alertSettled()
        await holdTimer.alertSettled()
    }

    func logGTGSet(programId: String) async {
        guard let id = UUID(uuidString: programId) else { return }
        await logGTGSetNow(programId: id, playFeedback: true)
    }
}
