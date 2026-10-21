import Foundation
import Observation
import SwiftData

/// The live workout. Every structural mutation is saved immediately so a crash or kill loses nothing;
/// `WorkoutSession.resume(in:)` reopens the in-progress workout on next launch. Typing in a set's field (`stage`)
/// changes the row at once and saves ~0.5 s after the last keystroke, or sooner with any other change, a set ticked,
/// finish, the app leaving the foreground or a sync (`flushPendingEdits`).
///
/// Rows of an in-progress workout have never been synced (SyncEngine holds them back), so
/// removing a set or exercise, or discarding the workout, deletes the SwiftData rows outright
/// instead of writing tombstones.
@MainActor
@Observable
final class WorkoutSession {
    let context: ModelContext
    let workout: Workout
    /// Bumped on every structural mutation so SwiftUI views re-read the fetched rows. A staged field edit does not
    /// bump it: the row's own (observed) property redraws the row.
    private(set) var revision = 0
    /// The workout's exercises, their sets and their library rows, fetched once per revision.
    @ObservationIgnored private var cache: Cache?
    /// Fetches made to fill `cache` (tests check a redraw does not fetch).
    @ObservationIgnored private(set) var fetchCount = 0
    /// The save a staged field edit waits for.
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private let saveDelay: Duration
    static let stagedSaveDelay: Duration = .milliseconds(500)

    private struct Cache {
        let revision: Int
        let exercises: [WorkoutExercise]
        let sets: [UUID: [WorkoutSet]]
        let library: [String: Exercise]
        let libraryIds: Set<String>
    }
    /// Notifications §8.1: sets skipped from the lock screen ("Skip"). The Live Activity's cursor passes over them.
    /// Kept in UserDefaults (`eddy.liveWorkout.skipped.<workoutId>`) so they survive the app being killed; never synced.
    private(set) var skippedSetIds: Set<UUID>
    /// The workout's default rest (the routine's or plan's `rest_s`, or the workout's "Rest" menu): exercises without a
    /// rest of their own use it, else Settings' default rest. Kept in UserDefaults (`eddy.liveWorkout.rest.<workoutId>`)
    /// like the skipped sets; never synced.
    private(set) var workoutRestS: Int?
    /// Exercises a coach's change brought in, marked "Coach changed" until a set on them is ticked. In memory only.
    private(set) var coachChangedIds: Set<UUID> = []
    /// What the last coach change did, for the banner on the live screen (nil once dismissed).
    private(set) var coachChangeNotice: CoachChangeNotice?
    /// Called after every saved change, so the workout Live Activity follows the session.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    /// Called with the ids of sets removed (a set, or an exercise's), so a hold on them goes.
    @ObservationIgnored var onSetsRemoved: (@MainActor (Set<UUID>) -> Void)?
    /// Called after a set is ticked or unticked and saved (live PR detection, `PRTracker`).
    @ObservationIgnored var onSetCompletionChanged: (@MainActor (WorkoutSet) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    private let clock: () -> Date

    init(workout: Workout, context: ModelContext, defaults: UserDefaults = .standard, clock: @escaping () -> Date = { .now },
         saveDelay: Duration = WorkoutSession.stagedSaveDelay) {
        self.workout = workout
        self.context = context
        self.defaults = defaults
        self.clock = clock
        self.saveDelay = saveDelay
        let stored = defaults.stringArray(forKey: Self.skippedKey(workout.id)) ?? []
        skippedSetIds = Set(stored.compactMap(UUID.init(uuidString:)))
        workoutRestS = defaults.object(forKey: Self.restKey(workout.id)) as? Int
    }

    static func skippedKey(_ workoutId: UUID) -> String { "eddy.liveWorkout.skipped.\(workoutId.wireString)" }
    static func restKey(_ workoutId: UUID) -> String { "eddy.liveWorkout.rest.\(workoutId.wireString)" }
    static func holdKey(_ workoutId: UUID) -> String { "eddy.liveWorkout.hold.\(workoutId.wireString)" }
    /// The plan revision and doc the workout was built from or last merged with (`refreshFromPlan`).
    static func planRevKey(_ workoutId: UUID) -> String { "eddy.liveWorkout.planRev.\(workoutId.wireString)" }
    static func planDocKey(_ workoutId: UUID) -> String { "eddy.liveWorkout.planDoc.\(workoutId.wireString)" }

    /// A running hold, kept in UserDefaults like the skipped sets so a relaunch (or a cold launch for the lock
    /// screen's Stop) takes it back; nil once it is over. Never synced.
    var savedHold: HoldTimerState? {
        defaults.data(forKey: Self.holdKey(workout.id)).flatMap { try? JSONDecoder().decode(HoldTimerState.self, from: $0) }
    }

    func saveHold(_ hold: HoldTimerState?) {
        if let hold, hold.isActive, let data = try? JSONEncoder().encode(hold) {
            defaults.set(data, forKey: Self.holdKey(workout.id))
        } else {
            defaults.removeObject(forKey: Self.holdKey(workout.id))
        }
    }

    /// "Skip" on the Live Activity: the cursor moves past the set; the set itself stays (and is dropped at finish if
    /// still unticked).
    func skipSet(_ id: UUID) {
        guard !skippedSetIds.contains(id) else { return }
        Breadcrumbs.add(.workout, "Set skipped")
        skippedSetIds.insert(id)
        defaults.set(skippedSetIds.map(\.wireString), forKey: Self.skippedKey(workout.id))
        revision += 1
        onChange?()
    }

    private func forgetSkipped() {
        defaults.removeObject(forKey: Self.skippedKey(workout.id))
        defaults.removeObject(forKey: Self.restKey(workout.id))
        defaults.removeObject(forKey: Self.holdKey(workout.id))
        defaults.removeObject(forKey: Self.planRevKey(workout.id))
        defaults.removeObject(forKey: Self.planDocKey(workout.id))
    }

    /// The workout's "Rest" menu: the default rest of every exercise without a rest of its own (nil: Settings').
    func setWorkoutRest(_ seconds: Int?) throws {
        workoutRestS = seconds
        if let seconds {
            defaults.set(seconds, forKey: Self.restKey(workout.id))
        } else {
            defaults.removeObject(forKey: Self.restKey(workout.id))
        }
        try commit()
    }

    // MARK: - Start / resume

    static func startEmpty(name: String = "Workout", profileId: UUID? = nil, in context: ModelContext,
                           clock: @escaping () -> Date = { .now }) throws -> WorkoutSession {
        let now = clock()
        let w = Workout(name: name, startedAt: now, equipmentProfileId: profileId, createdAt: now, updatedAt: now)
        context.insert(w)
        try context.save()
        return WorkoutSession(workout: w, context: context, clock: clock)
    }

    /// Materialises a routine's TemplateDoc into workout exercises and sets. Each set keeps its template set's values as
    /// targets (`SetTargets`): placeholders until typed, logged by a tick on an empty field.
    /// Per-side exercises get a left and a right row for each template set. `defaultRestS` is Settings' default rest:
    /// rest resolves at each set (`restSeconds(after:defaultRestS:)`), so it is not copied into the exercises.
    static func start(routine: Routine, defaultRestS: Int, profileId: UUID? = nil, in context: ModelContext,
                      clock: @escaping () -> Date = { .now }) throws -> WorkoutSession {
        try start(template: routine.doc, name: routine.name, routineId: routine.id, defaultRestS: defaultRestS,
                  profileId: profileId, in: context, clock: clock)
    }

    /// Materialises any TemplateDoc (a routine's, or a planned workout's in M4) into workout exercises and sets.
    static func start(template: TemplateDoc, name: String, routineId: UUID? = nil, plannedWorkoutId: UUID? = nil,
                      defaultRestS: Int, profileId: UUID? = nil, in context: ModelContext,
                      clock: @escaping () -> Date = { .now }) throws -> WorkoutSession {
        let session = try startEmpty(name: name, profileId: profileId, in: context, clock: clock)
        session.workout.routineId = routineId
        session.workout.plannedWorkoutId = plannedWorkoutId
        if let rest = template.restS { try session.setWorkoutRest(rest) }
        for item in template.allItems {
            try session.materialise(item, fromPlan: plannedWorkoutId != nil)
        }
        if let plannedWorkoutId {
            let rev = try PlannedWorkout.find(id: plannedWorkoutId, in: context)?.docRev ?? 0
            session.rememberPlan(rev: rev, doc: template)
        }
        try session.commit()
        return session
    }

    /// One template item as a workout exercise with its sets, each set's template values as targets. The plan's note is a
    /// cue kept apart from the athlete's own `notes`.
    @discardableResult
    private func materialise(_ item: TemplateItem, fromPlan: Bool) throws -> WorkoutExercise {
        let tracking = try Exercise.find(id: item.exerciseId, in: context)?.tracking ?? .weightReps
        let wex = try insertExercise(item.exerciseId, restS: item.restS,
                                     superset: item.superset, notes: nil, planNotes: item.notes)
        wex.fromPlan = fromPlan
        var sort = 0
        for t in item.sets {
            for side in Self.sides(for: tracking) {
                let s = WorkoutSet(workoutExerciseId: wex.id, sort: sort, type: t.type, side: side,
                                   createdAt: clock(), updatedAt: clock())
                s.targets = SetTargets(t)
                s.isMaxTest = t.maxTest ?? false
                context.insert(s)
                sort += 1
            }
        }
        return wex
    }

    static func resume(in context: ModelContext) throws -> WorkoutSession? {
        try Workout.active(in: context).map { WorkoutSession(workout: $0, context: context) }
    }

    // MARK: - Reads

    var exercises: [WorkoutExercise] {
        _ = revision
        return loaded().exercises
    }

    func sets(for wex: WorkoutExercise) -> [WorkoutSet] {
        _ = revision
        let cache = loaded()
        if let sets = cache.sets[wex.id] { return sets }
        if cache.exercises.contains(where: { $0.id == wex.id }) { return [] }
        return (try? WorkoutSet.forExercise(wex.id, in: context)) ?? []   // inserted since the last load
    }

    func exercise(for wex: WorkoutExercise) -> Exercise? {
        let cache = loaded()
        if cache.libraryIds.contains(wex.exerciseId) { return cache.library[wex.exerciseId] }
        return try? Exercise.find(id: wex.exerciseId, in: context)
    }

    /// One fetch each for the exercises, all their sets and their library rows, reused until the next mutation.
    private func loaded() -> Cache {
        if let cache, cache.revision == revision { return cache }
        let exercises = (try? WorkoutExercise.forWorkout(workout.id, in: context)) ?? []
        let wexIds = exercises.map(\.id)
        let sets = (try? context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { wexIds.contains($0.workoutExerciseId) && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))) ?? []
        let libraryIds = Array(Set(exercises.map(\.exerciseId)))
        let library = (try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { libraryIds.contains($0.id) }))) ?? []
        fetchCount += 3
        for wex in exercises { wex.coachChanged = coachChangedIds.contains(wex.id) }
        let cache = Cache(revision: revision, exercises: exercises, sets: Dictionary(grouping: sets, by: \.workoutExerciseId),
                          library: Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                          libraryIds: Set(libraryIds))
        self.cache = cache
        return cache
    }

    /// Rows were inserted or deleted: the next read fetches again.
    private func invalidate() {
        cache = nil
    }

    // MARK: - Exercises

    /// `restS` nil: the exercise follows the workout's default rest.
    @discardableResult
    func addExercise(_ exerciseId: String, restS: Int? = nil) throws -> WorkoutExercise {
        let wex = try insertExercise(exerciseId, restS: restS, superset: nil, notes: nil)
        Breadcrumbs.add(.workout, "Exercise added: \(exerciseId)")
        let tracking = exercise(for: wex)?.tracking ?? .weightReps
        for (i, side) in Self.sides(for: tracking).enumerated() {
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, side: side, createdAt: clock(), updatedAt: clock()))
        }
        try commit()
        return wex
    }

    func removeExercise(_ wex: WorkoutExercise) throws {
        Breadcrumbs.add(.workout, "Exercise removed: \(wex.exerciseId)")
        let removed = Set(sets(for: wex).map(\.id))
        for s in sets(for: wex) { context.delete(s) }
        context.delete(wex)
        try context.save()
        invalidate()
        try renumberExercises()
        try commit()
        onSetsRemoved?(removed)
    }

    /// Moves exercises like `List.onMove`.
    func moveExercises(from source: IndexSet, to destination: Int) throws {
        var list = exercises
        list.move(fromOffsets: source, toOffset: destination)
        for (i, e) in list.enumerated() where e.sort != i {
            e.sort = i
            e.touch(at: clock())
        }
        try commit()
    }

    /// Replaces the exercise but keeps the logged sets. Sets still to do drop their load targets (the plan's load was
    /// for the old exercise), so they aim for the new exercise's last load instead; reps, times and RIR stay.
    func swapExercise(_ wex: WorkoutExercise, to exerciseId: String) throws {
        Breadcrumbs.add(.workout, "Exercise swapped: \(wex.exerciseId) → \(exerciseId)")
        for s in sets(for: wex) where !s.isCompleted {
            s.targetWeightKg = nil; s.targetAddedKg = nil; s.targetAssistKg = nil; s.targetBodyweightOnly = nil
        }
        wex.exerciseId = exerciseId
        wex.fromPlan = false   // the athlete's own choice now: a coach's change leaves it be
        wex.touch(at: clock())
        try commit()
    }

    /// "Add to superset…": `wex` and `members` become one superset, moved next to each other.
    /// An empty pick takes `wex` out of its superset.
    func setSuperset(_ wex: WorkoutExercise, members: Set<UUID>) throws {
        apply(SupersetGrouping.setGroup(supersetList, anchor: wex.id, members: members))
        try commit()
    }

    /// Takes `wex` out of its superset; a superset left with one exercise is dissolved.
    func removeFromSuperset(_ wex: WorkoutExercise) throws {
        apply(SupersetGrouping.remove(supersetList, id: wex.id))
        try commit()
    }

    /// The other exercises in `wex`'s superset.
    func supersetMembers(of wex: WorkoutExercise) -> Set<UUID> {
        SupersetGrouping.members(of: wex.id, in: supersetList)
    }

    private var supersetList: [SupersetMember<UUID>] {
        exercises.map { SupersetMember(id: $0.id, label: $0.superset) }
    }

    /// Writes new superset labels and order, touching only the rows that changed.
    private func apply(_ list: [SupersetMember<UUID>]) {
        let byId = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
        for (i, member) in list.enumerated() {
            guard let e = byId[member.id] else { continue }
            if e.superset != member.label || e.sort != i {
                e.superset = member.label
                e.sort = i
                e.touch(at: clock())
            }
        }
    }

    func setNotes(_ notes: String, for wex: WorkoutExercise) throws {
        wex.notes = notes.isEmpty ? nil : notes
        wex.touch(at: clock())
        try commit()
    }

    /// Rest seconds for this exercise (local only; 0 = no timer, nil = the workout's default).
    func setRest(_ seconds: Int?, for wex: WorkoutExercise) throws {
        wex.restS = seconds
        try commit()
    }

    // MARK: - Sets

    /// Adds a set, copying load from the last set (and its targets) so the user only edits what changed.
    @discardableResult
    func addSet(to wex: WorkoutExercise, type: SetType = .normal) throws -> WorkoutSet {
        let existing = sets(for: wex)
        let last = existing.last
        let s = WorkoutSet(workoutExerciseId: wex.id, sort: (last?.sort ?? -1) + 1, type: type,
                           side: last?.setSide.map { $0 == .left ? .right : .left },
                           weightKg: last?.weightKg, addedKg: last?.addedKg, assistKg: last?.assistKg,
                           createdAt: clock(), updatedAt: clock())
        // The targets of the last set of the same type: an extra working set aims like the others, not like a warm-up.
        if let like = existing.last(where: { $0.setType == type }) { s.targets = like.targets }
        context.insert(s)
        try commit()
        return s
    }

    func removeSet(_ set: WorkoutSet) throws {
        let id = set.id
        context.delete(set)
        try commit()
        onSetsRemoved?([id])
    }

    /// What the Previous column shows for `set`: the same row of the exercise's last finished workout (`PreviousPerformance.match`).
    func previousMatch(for set: WorkoutSet, of wex: WorkoutExercise) -> SetSnapshot? {
        guard let last = try? PreviousPerformance.lastSets(exerciseId: wex.exerciseId, excludingWorkoutId: workout.id, in: context)
        else { return nil }
        let sets = sets(for: wex)
        let isWarmup = set.setType == .warmup
        let index = sets.filter { ($0.setType == .warmup) == isWarmup }.firstIndex { $0.id == set.id } ?? 0
        return PreviousPerformance.match(previous: last, type: set.setType, index: index)
    }

    /// Applies an edit to a set and saves.
    func update(_ set: WorkoutSet, _ edit: (WorkoutSet) -> Void) throws {
        edit(set)
        set.touch(at: clock())
        try commit()
    }

    /// A keystroke in a set's field: the row changes now (its observed property redraws it) and is saved
    /// `stagedSaveDelay` after the last keystroke, or with the next commit or `flushPendingEdits`. The list is not
    /// re-read and the Live Activity not rebuilt per keystroke.
    func stage(_ set: WorkoutSet, _ edit: (WorkoutSet) -> Void) {
        edit(set)
        set.touch(at: clock())
        workout.updatedAt = clock()
        pendingSave?.cancel()
        let delay = saveDelay
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flushPendingEdits()
        }
    }

    /// A staged edit is waiting for its save.
    var hasPendingEdits: Bool { pendingSave != nil }

    /// Saves staged edits now (the app leaving the foreground, a sync, finish) and lets the Live Activity follow.
    func flushPendingEdits() {
        guard let pending = pendingSave else { return }
        pending.cancel()
        pendingSave = nil
        try? context.save()
        onChange?()
    }

    /// Marks a set done. Empty inputs take the set's aim (`SetAim`): the plan's target (the top of a rep range), else
    /// the previous performance (`fallback`, tap-the-check-to-repeat).
    func complete(_ set: WorkoutSet, fallback: SetSnapshot? = nil) throws {
        let aim = set.aim(previous: fallback)
        set.weightKg = aim.weightKg; set.addedKg = aim.addedKg; set.assistKg = aim.assistKg; set.reps = aim.reps
        set.holdS = aim.holdS; set.durationS = aim.durationS; set.distanceM = aim.distanceM
        set.completedAt = clock()
        set.touch(at: clock())
        coachChangedIds.remove(set.workoutExerciseId)
        try commit()
        Breadcrumbs.add(.workout, "Set done: \(crumbName(set))")
        onSetCompletionChanged?(set)
    }

    /// The Live Activity's tick (notifications spec §8.1): the set as prescribed, as the row's tick logs it. The plan's
    /// reps (the top of a range) and load win over last time's; a value the plan left empty takes last time's.
    func completeAsPrescribed(_ set: WorkoutSet, fallback: SetSnapshot? = nil) throws {
        try complete(set, fallback: fallback)
    }

    func uncomplete(_ set: WorkoutSet) throws {
        set.completedAt = nil
        set.touch(at: clock())
        try commit()
        Breadcrumbs.add(.workout, "Set undone: \(crumbName(set))")
        onSetCompletionChanged?(set)
    }

    /// Inserts generated warm-up sets before the existing sets of an exercise, their load and reps as targets.
    func insertWarmups(_ warmups: [WarmupSet], into wex: WorkoutExercise) throws {
        let existing = sets(for: wex)
        for (i, w) in warmups.enumerated() {
            let s = WorkoutSet(workoutExerciseId: wex.id, sort: i, type: .warmup, createdAt: clock(), updatedAt: clock())
            s.targets = SetTargets(repsMin: w.reps, repsMax: w.reps, weightKg: w.weightKg)
            context.insert(s)
        }
        for (j, s) in existing.enumerated() {
            s.sort = warmups.count + j
            s.touch(at: clock())
        }
        try commit()
    }

    /// Rest to start after completing a set of `wex`, or nil for no timer. Inside a superset
    /// the timer only runs after the last exercise of the group (you move straight on otherwise).
    func restSeconds(after wex: WorkoutExercise, defaultRestS: Int) -> Int? {
        if let label = wex.superset {
            let members = exercises.filter { $0.superset == label }
            if let last = members.last, last.id != wex.id { return nil }
        }
        let rest = self.rest(for: wex, defaultRestS: defaultRestS)
        return rest > 0 ? rest : nil
    }

    /// The exercise's rest, superset or not: its own, else the workout's default, else Settings' (`defaultRestS`).
    func rest(for wex: WorkoutExercise, defaultRestS: Int) -> Int {
        RestDefaults.resolve(item: wex.restS, routine: workoutRestS, settings: defaultRestS)
    }

    // MARK: - Finish / discard

    /// Ends the workout: drops unfinished sets and empty exercises, stamps `endedAt`, and marks
    /// every remaining row dirty so the next sync pushes the whole workout.
    @discardableResult
    func finish() throws -> WorkoutSummary {
        let now = clock()
        var logs: [WorkoutSummary.ExerciseLog] = []
        for wex in exercises {
            let all = sets(for: wex)
            for s in all where !s.isCompleted { context.delete(s) }
            let done = all.filter(\.isCompleted)
            if done.isEmpty {
                context.delete(wex)
                continue
            }
            for (i, s) in done.enumerated() {
                s.sort = i
                s.touch(at: now)
            }
            wex.touch(at: now)
            let ex = exercise(for: wex)
            logs.append(.init(exerciseId: wex.exerciseId, name: ex?.name ?? wex.exerciseId,
                              tracking: ex?.tracking ?? .weightReps, sets: done.map(SetSnapshot.init)))
        }
        try context.save()
        invalidate()
        try renumberExercises()
        workout.endedAt = now
        workout.touch(at: now)
        forgetSkipped()
        try commit()
        // M6: the Health coordinator writes the session to Apple Health. Posted after the save, so the sets are stored.
        NotificationCenter.default.post(name: .eddyWorkoutFinished, object: nil, userInfo: ["workout_id": workout.id])
        let best = try WorkoutSummary.previousBest(exerciseIds: Set(logs.map(\.exerciseId)), excluding: workout.id, in: context)
        return WorkoutSummary.make(durationS: now.timeIntervalSince(workout.startedAt), logs: logs, previousBestE1rm: best)
    }

    /// Throws the workout away entirely (it was never synced).
    func discard() throws {
        for wex in (try? WorkoutExercise.forWorkout(workout.id, in: context)) ?? [] {
            for s in sets(for: wex) { context.delete(s) }
            context.delete(wex)
        }
        forgetSkipped()
        context.delete(workout)
        pendingSave?.cancel()
        pendingSave = nil
        try context.save()
        invalidate()
        revision += 1
    }

    // MARK: - A coach's change to the plan

    struct CoachChangeNotice: Equatable {
        var added: Int
        var removed: Int
    }

    enum PlanRefresh: Equatable {
        case unchanged
        case applied(added: Int, removed: Int)
    }

    func dismissCoachChangeNotice() {
        guard coachChangeNotice != nil else { return }
        coachChangeNotice = nil
        revision += 1
    }

    private func rememberPlan(rev: Int, doc: TemplateDoc) {
        defaults.set(rev, forKey: Self.planRevKey(workout.id))
        if let data = try? JSONEncoder().encode(doc) { defaults.set(data, forKey: Self.planDocKey(workout.id)) }
    }

    /// Looks at the linked plan (after a sync, or a local edit): when its doc moved on since the workout was built or
    /// last merged, applies `PlanRevisionMerge`. Exercises with a ticked set, typed values, a note or a running hold
    /// (`protecting` holds the hold timer's set ids) and the athlete's own are kept; the other plan exercises are replaced
    /// by the new doc's, marked "Coach changed".
    @discardableResult
    func refreshFromPlan(protecting protectedSetIds: Set<UUID> = []) throws -> PlanRefresh {
        guard workout.endedAt == nil, let planId = workout.plannedWorkoutId,
              let plan = try PlannedWorkout.find(id: planId, in: context), plan.deletedAt == nil,
              let newDoc = plan.templateDoc else { return .unchanged }
        // A workout from before this was tracked takes the plan as it is now.
        guard let appliedRev = defaults.object(forKey: Self.planRevKey(workout.id)) as? Int else {
            rememberPlan(rev: plan.docRev, doc: newDoc)
            return .unchanged
        }
        guard plan.docRev > appliedRev else { return .unchanged }
        let previous = defaults.data(forKey: Self.planDocKey(workout.id)).flatMap { try? JSONDecoder().decode(TemplateDoc.self, from: $0) }
        rememberPlan(rev: plan.docRev, doc: newDoc)

        let current = exercises
        let live = current.map { wex -> PlanRevisionMerge.LiveItem in
            let sets = self.sets(for: wex)
            let inProgress = sets.contains { Self.hasInput($0) || protectedSetIds.contains($0.id) }
                || !(wex.notes ?? "").isEmpty
            return .init(id: wex.id, exerciseId: wex.exerciseId, fromPlan: wex.fromPlan,
                         hasCompletedSet: sets.contains(where: \.isCompleted), inProgress: inProgress)
        }
        let steps = PlanRevisionMerge.apply(live: live, newDoc: newDoc, previousDoc: previous)
        guard PlanRevisionMerge.changes(steps) else { return .unchanged }
        Breadcrumbs.add(.workout, "Coach changed the plan")

        let byId = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var removedSetIds = Set<UUID>()
        var removed = 0
        for case .remove(let id) in steps {
            guard let wex = byId[id] else { continue }
            for s in sets(for: wex) { removedSetIds.insert(s.id); context.delete(s) }
            context.delete(wex)
            removed += 1
        }
        try context.save()
        invalidate()
        var inserted: [UUID: WorkoutExercise] = [:]   // by the template item's local id
        var added = 0
        for case .insert(let item, _, _) in steps {
            let wex = try materialise(item, fromPlan: true)
            inserted[item.id] = wex
            coachChangedIds.insert(wex.id)
            added += 1
        }
        let kept = steps.compactMap { step -> UUID? in if case .keep(let id) = step { id } else { nil } }
        for (i, place) in PlanRevisionMerge.order(of: steps, kept: kept).enumerated() {
            let wex: WorkoutExercise?
            switch place {
            case .live(let id): wex = byId[id]
            case .new(let item): wex = inserted[item.id]
            }
            if let wex, wex.sort != i {
                wex.sort = i
                wex.touch(at: clock())
            }
        }
        coachChangeNotice = CoachChangeNotice(added: (coachChangeNotice?.added ?? 0) + added,
                                              removed: (coachChangeNotice?.removed ?? 0) + removed)
        try commit()
        if !removedSetIds.isEmpty { onSetsRemoved?(removedSetIds) }
        return .applied(added: added, removed: removed)
    }

    /// A set the athlete has put values in, though not ticked yet.
    private static func hasInput(_ s: WorkoutSet) -> Bool {
        s.weightKg != nil || s.addedKg != nil || s.assistKg != nil || s.reps != nil || s.holdS != nil
            || s.durationS != nil || s.distanceM != nil
    }

    // MARK: - Private

    /// Per-side exercises log a left and a right row; everything else one row with no side.
    static func sides(for tracking: TrackingType) -> [SetSide?] {
        tracking.isPerSide ? [.left, .right] : [nil]
    }

    private func insertExercise(_ exerciseId: String, restS: Int?, superset: String?, notes: String?,
                                planNotes: String? = nil) throws -> WorkoutExercise {
        let sort = (exercises.last?.sort ?? -1) + 1
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: exerciseId, sort: sort, superset: superset,
                                  notes: notes, restS: restS, createdAt: clock(), updatedAt: clock())
        wex.planNotes = planNotes?.isEmpty == false ? planNotes : nil
        context.insert(wex)
        try context.save()
        invalidate()
        return wex
    }

    private func renumberExercises() throws {
        for (i, e) in exercises.enumerated() where e.sort != i {
            e.sort = i
            e.touch(at: clock())
        }
    }

    private func commit() throws {
        workout.updatedAt = clock()
        pendingSave?.cancel()   // this save writes the staged edits too
        pendingSave = nil
        try context.save()
        invalidate()
        revision += 1
        onChange?()
    }
}
