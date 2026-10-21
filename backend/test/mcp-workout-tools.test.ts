import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, planDoc, seedTestExercises } from './m4-fixtures';

async function insertCustomExercise(userId: string, id: string, trackingType: string, category = 'calisthenics'): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, bw_factor, eccentric_heavy,
       straight_arm, muscles, media, aliases, created_at, updated_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, '[]', '[]', ?, NULL, 0, 0, '[{"muscle_id":"abs","role":"primary"}]', '[]', '[]', ?, ?, 1)`,
  ).bind(id, userId, `Test ${trackingType} ${id}`, category, trackingType, now, now).run();
}

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  const s = u.userId.replace(/-/g, '').slice(-8);
  const more = { plank: `t-plank-${s}`, split: `t-split-${s}`, sidePlank: `t-sideplank-${s}`, bike: `t-bike-${s}`, run: `t-run-${s}` };
  await insertCustomExercise(u.userId, more.plank, 'hold');
  await insertCustomExercise(u.userId, more.split, 'reps_per_side', 'strength');
  await insertCustomExercise(u.userId, more.sidePlank, 'hold_per_side');
  await insertCustomExercise(u.userId, more.bike, 'duration', 'cardio');
  await insertCustomExercise(u.userId, more.run, 'distance_duration', 'cardio');
  return { ...u, ex: { ...ex, ...more }, client: await connectDirect(u.userId) };
}

type SetOut = { id: string; type: string; side: string | null; weight_kg: number | null; added_kg: number | null; assist_kg: number | null; reps: number | null;
  hold_s: number | null; duration_s: number | null; distance_m: number | null; rir: number | null; is_max_test: boolean; completed_at: string | null };
type WorkoutOut = { id: string; name: string; started_at: string; ended_at: string; source: string; notes: string | null; planned_workout_id: string | null;
  equipment_profile_id: string | null; exercises: { workout_exercise_id: string; exercise_id: string; name: string; sets: SetOut[] }[] };

const STARTED = '2026-10-04T06:00:00.000Z';
const ENDED = '2026-10-04T07:00:00.000Z';

describe('log_workout', () => {
  it('logs every tracking type, set type, RIR, max tests and per-side sets', async () => {
    const { client, ex, userId } = await setup();
    const res = await callJson<{ workout: WorkoutOut }>(client, 'log_workout', {
      name: 'Mixed session', started_at: STARTED, ended_at: ENDED, notes: 'felt good',
      exercises: [
        { exercise_id: ex.bench, sets: [
          { type: 'warmup', weight_kg: 40, reps: 10 },
          { weight_kg: 80, reps: 8, rir: 2 },
          { type: 'failure', weight_kg: 80, reps: 9 },
          { type: 'drop', weight_kg: 60, reps: 10, rir: 0 },
        ] },
        { exercise_id: ex.pushup, sets: [{ reps: 15, added_kg: 10, rir: 1 }, { reps: 20, assist_kg: 14 }, { reps: 30, is_max_test: true, rir: 0 }] },
        { exercise_id: ex.plank, sets: [{ hold_s: 60 }] },
        { exercise_id: ex.split, sets: [{ reps: 10, weight_kg: 20 }, { reps: 8, weight_kg: 20, side: 'left' }] },
        { exercise_id: ex.sidePlank, sets: [{ hold_s: 30, side: 'both' }] },
        { exercise_id: ex.bike, sets: [{ duration_s: 600 }] },
        { exercise_id: ex.run, sets: [{ distance_m: 5000, duration_s: 1500 }] },
      ],
    });
    const w = res.workout;
    expect(w).toMatchObject({ name: 'Mixed session', started_at: STARTED, ended_at: ENDED, source: 'claude', notes: 'felt good' });
    expect(w.exercises.map((e) => e.exercise_id)).toEqual([ex.bench, ex.pushup, ex.plank, ex.split, ex.sidePlank, ex.bike, ex.run]);
    const [bench, pushup, plank, split, sidePlank, bike, run] = w.exercises;
    expect(bench!.sets.map((s) => [s.type, s.weight_kg, s.reps, s.rir])).toEqual([['warmup', 40, 10, null], ['normal', 80, 8, 2], ['failure', 80, 9, null], ['drop', 60, 10, 0]]);
    expect(pushup!.sets.map((s) => [s.added_kg, s.assist_kg, s.reps, s.is_max_test])).toEqual([[10, null, 15, false], [null, 14, 20, false], [null, null, 30, true]]);
    expect(plank!.sets[0]).toMatchObject({ hold_s: 60 });
    expect(split!.sets.map((s) => s.side)).toEqual(['left', 'right', 'left']);
    expect(sidePlank!.sets.map((s) => [s.side, s.hold_s])).toEqual([['left', 30], ['right', 30]]);
    expect(bike!.sets[0]).toMatchObject({ duration_s: 600 });
    expect(run!.sets[0]).toMatchObject({ distance_m: 5000, duration_s: 1500 });
    // Every set is completed inside the session, in order.
    const times = w.exercises.flatMap((e) => e.sets.map((s) => s.completed_at!));
    expect(times.every((t) => t > STARTED && t <= ENDED)).toBe(true);
    expect([...times].sort()).toEqual(times);

    const rows = await env.DB.prepare(`SELECT COUNT(*) AS n, MIN(server_seq) AS seq FROM sets WHERE user_id = ?`).bind(userId).first<{ n: number; seq: number }>();
    expect(rows).toMatchObject({ n: 15 });
    expect(rows!.seq).toBeGreaterThan(0);

    const history = await callJson<{ workouts: { id: string; exercises: { workout_exercise_id: string; sets: { id: string }[] }[] }[] }>(
      client, 'get_workout_history', { from: '2026-10-04', to: '2026-10-04', format: 'full' });
    expect(history.workouts.map((h) => h.id)).toEqual([w.id]);
    expect(history.workouts[0]!.exercises[0]!.sets[0]!.id).toBe(bench!.sets[0]!.id);
    expect(history.workouts[0]!.exercises[0]!.workout_exercise_id).toBe(bench!.workout_exercise_id);
  });

  it('defaults the times so the session ends now and never leaves ended_at empty', async () => {
    const { client, ex } = await setup();
    const before = Date.now();
    const { workout } = await callJson<{ workout: WorkoutOut }>(client, 'log_workout', { exercises: [{ exercise_id: ex.bench, sets: [{ weight_kg: 60, reps: 5 }] }] });
    expect(workout.name).toBe('Workout');
    expect(Date.parse(workout.ended_at)).toBeGreaterThanOrEqual(before - 1000);
    expect(Date.parse(workout.started_at)).toBeLessThan(Date.parse(workout.ended_at));
  });

  it('links a planned workout, marks it done and inherits its name and equipment profile', async () => {
    const { client, ex, userId } = await setup();
    const gym = await insertEquipmentProfile(userId, { name: 'Gym', equipment: ['barbell'] });
    const plan = await callJson<{ planned_workout: { id: string } }>(client, 'create_planned_workout', {
      date: '2026-10-04', name: 'Push A', doc: planDoc(ex.bench, 2), rationale: 'Chest is recovered.', equipment_profile: 'Gym',
    });
    const planId = plan.planned_workout.id;
    const { workout, planned_workout } = await callJson<{ workout: WorkoutOut; planned_workout: { id: string; status: string } }>(client, 'log_workout', {
      planned_workout_id: planId, started_at: STARTED, ended_at: ENDED, exercises: [{ exercise_id: ex.bench, sets: [{ weight_kg: 80, reps: 8, rir: 2 }] }],
    });
    expect(workout).toMatchObject({ name: 'Push A', planned_workout_id: planId, equipment_profile_id: gym });
    expect(planned_workout).toMatchObject({ id: planId, status: 'done' });
    const stored = await env.DB.prepare('SELECT status FROM planned_workouts WHERE id = ?').bind(planId).first<{ status: string }>();
    expect(stored?.status).toBe('done');
    expect(await callError(client, 'log_workout', { planned_workout_id: planId, exercises: [{ exercise_id: ex.bench, sets: [{ weight_kg: 80, reps: 8 }] }] }))
      .toMatch(/already done/);
  });

  it('gives actionable errors', async () => {
    const { client, ex } = await setup();
    const one = (exercise_id: string, set: Record<string, unknown>) => ({ exercises: [{ exercise_id, sets: [set] }] });
    expect(await callError(client, 'log_workout', one('t-bench-pres', { weight_kg: 60, reps: 5 }))).toMatch(/exercise 't-bench-pres' not found; did you mean/);
    expect(await callError(client, 'log_workout', one(ex.pushup, { weight_kg: 10, reps: 5 }))).toMatch(/exercises\[0\]\.sets\[0\]: .*bodyweight.*added_kg/);
    expect(await callError(client, 'log_workout', one(ex.pushup, { added_kg: 10, assist_kg: 5, reps: 5 }))).toMatch(/not both/);
    expect(await callError(client, 'log_workout', one(ex.bench, { weight_kg: 60 }))).toMatch(/needs reps/);
    expect(await callError(client, 'log_workout', one(ex.plank, { reps: 5 }))).toMatch(/needs hold_s/);
    expect(await callError(client, 'log_workout', one(ex.run, {}))).toMatch(/distance_m or duration_s/);
    expect(await callError(client, 'log_workout', { ...one(ex.bench, { weight_kg: 60, reps: 5 }), started_at: ENDED, ended_at: STARTED })).toMatch(/ended_at .* before started_at/);
    expect(await callError(client, 'log_workout', { ...one(ex.bench, { weight_kg: 60, reps: 5 }), planned_workout_id: 'nope' })).toMatch(/planned workout 'nope' not found/);
    expect(await callError(client, 'log_workout', { ...one(ex.bench, { weight_kg: 60, reps: 5 }), equipment_profile: 'Moon' })).toMatch(/equipment profile 'Moon' not found/);
    expect(await callError(client, 'log_workout', { ...one(ex.bench, { weight_kg: 60, reps: 5 }), started_at: '2999-01-01T00:00:00Z' })).toMatch(/create_planned_workout/);
  });
});

describe('editing logged workouts', () => {
  async function logged() {
    const s = await setup();
    const { workout } = await callJson<{ workout: WorkoutOut }>(s.client, 'log_workout', {
      name: 'Upper', started_at: STARTED, ended_at: ENDED,
      exercises: [{ exercise_id: s.ex.bench, sets: [{ weight_kg: 80, reps: 8 }, { weight_kg: 80, reps: 7 }] }],
    });
    return { ...s, workout };
  }

  it('update_workout changes the fields passed', async () => {
    const { client, workout, userId } = await logged();
    const home = await insertEquipmentProfile(userId, { name: 'Home', equipment: [] });
    const res = await callJson<{ workout: WorkoutOut }>(client, 'update_workout', {
      id: workout.id, name: 'Upper B', notes: 'short on time', ended_at: '2026-10-04T06:45:00.000Z', equipment_profile: 'home',
    });
    expect(res.workout).toMatchObject({ name: 'Upper B', notes: 'short on time', started_at: STARTED, ended_at: '2026-10-04T06:45:00.000Z', equipment_profile_id: home });
    expect(res.workout.exercises[0]!.sets).toHaveLength(2);
    const cleared = await callJson<{ workout: WorkoutOut }>(client, 'update_workout', { id: workout.id, notes: null, equipment_profile: null });
    expect(cleared.workout).toMatchObject({ notes: null, equipment_profile_id: null });
    expect(await callError(client, 'update_workout', { id: workout.id, started_at: '2026-10-04T08:00:00.000Z' })).toMatch(/before started_at/);
    expect(await callError(client, 'update_workout', { id: 'nope', name: 'x' })).toMatch(/workout 'nope' not found; call get_workout_history/);
  });

  it('add_sets appends to an exercise or adds a new one; update_set and delete_set edit sets', async () => {
    const { client, workout, ex, userId } = await logged();
    const benchWex = workout.exercises[0]!.workout_exercise_id;
    const added = await callJson<{ workout: WorkoutOut; added_set_ids: string[] }>(client, 'add_sets', {
      workout_id: workout.id, exercise_id: ex.bench, sets: [{ weight_kg: 70, reps: 10, rir: 1 }],
    });
    expect(added.workout.exercises).toHaveLength(1);
    expect(added.workout.exercises[0]!.sets.map((s) => s.weight_kg)).toEqual([80, 80, 70]);
    expect(added.added_set_ids).toHaveLength(1);

    const fresh = await callJson<{ workout: WorkoutOut }>(client, 'add_sets', { workout_id: workout.id, exercise_id: ex.pushup, sets: [{ reps: 20 }] });
    expect(fresh.workout.exercises.map((e) => e.exercise_id)).toEqual([ex.bench, ex.pushup]);

    const viaWex = await callJson<{ workout: WorkoutOut }>(client, 'add_sets', { workout_id: workout.id, workout_exercise_id: benchWex, sets: [{ weight_kg: 60, reps: 12 }] });
    expect(viaWex.workout.exercises[0]!.sets).toHaveLength(4);

    const setId = added.added_set_ids[0]!;
    const upd = await callJson<{ set: SetOut }>(client, 'update_set', { set_id: setId, reps: 11, rir: null, type: 'failure', is_max_test: true });
    expect(upd.set).toMatchObject({ id: setId, reps: 11, rir: null, type: 'failure', is_max_test: true, weight_kg: 70 });
    expect(await callError(client, 'update_set', { set_id: setId, hold_s: 5, reps: null })).toMatch(/needs reps/);

    await callJson(client, 'delete_set', { set_id: setId });
    const row = await env.DB.prepare('SELECT deleted_at, server_seq FROM sets WHERE id = ?').bind(setId).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();

    // Deleting the only set of an exercise also removes the exercise from the workout.
    const pushupSet = fresh.workout.exercises[1]!.sets[0]!.id;
    const del = await callJson<{ workout_exercise_deleted: boolean }>(client, 'delete_set', { set_id: pushupSet });
    expect(del.workout_exercise_deleted).toBe(true);
    const wexCount = await env.DB.prepare('SELECT COUNT(*) AS n FROM workout_exercises WHERE workout_id = ? AND user_id = ? AND deleted_at IS NULL')
      .bind(workout.id, userId).first<{ n: number }>();
    expect(wexCount?.n).toBe(1);

    expect(await callError(client, 'add_sets', { workout_id: workout.id, sets: [{ reps: 5 }] })).toMatch(/exercise_id or workout_exercise_id/);
    expect(await callError(client, 'update_set', { set_id: 'nope', reps: 1 })).toMatch(/set 'nope' not found; call get_workout_history/);
  });

  it('delete_workout tombstones the workout, its exercises and sets, and reopens its plan', async () => {
    const { client, ex, userId } = await setup();
    const plan = await callJson<{ planned_workout: { id: string } }>(client, 'create_planned_workout', {
      date: '2026-10-04', name: 'Push A', doc: planDoc(ex.bench, 2), rationale: 'Chest is recovered.',
    });
    const { workout } = await callJson<{ workout: WorkoutOut }>(client, 'log_workout', {
      planned_workout_id: plan.planned_workout.id, started_at: STARTED, ended_at: ENDED,
      exercises: [{ exercise_id: ex.bench, sets: [{ weight_kg: 80, reps: 8 }, { weight_kg: 80, reps: 8 }] }],
    });
    const res = await callJson<{ deleted: { workouts: number; workout_exercises: number; sets: number }; planned_workout_reopened: string | null }>(
      client, 'delete_workout', { id: workout.id });
    expect(res).toEqual({ deleted: { workouts: 1, workout_exercises: 1, sets: 2 }, planned_workout_reopened: plan.planned_workout.id });
    for (const table of ['workouts', 'workout_exercises', 'sets']) {
      const live = await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ? AND deleted_at IS NULL`).bind(userId).first<{ n: number }>();
      expect(live?.n, table).toBe(0);
    }
    const stored = await env.DB.prepare('SELECT status FROM planned_workouts WHERE id = ?').bind(plan.planned_workout.id).first<{ status: string }>();
    expect(stored?.status).toBe('planned');
    expect(await callError(client, 'delete_workout', { id: workout.id })).toMatch(/not found/);
  });

  it("never reads or changes another user's workouts or sets", async () => {
    const { workout } = await logged();
    const other = await setup();
    const setId = workout.exercises[0]!.sets[0]!.id;
    expect(await callError(other.client, 'update_workout', { id: workout.id, name: 'hijack' })).toMatch(/not found/);
    expect(await callError(other.client, 'delete_workout', { id: workout.id })).toMatch(/not found/);
    expect(await callError(other.client, 'add_sets', { workout_id: workout.id, exercise_id: other.ex.bench, sets: [{ weight_kg: 1, reps: 1 }] })).toMatch(/not found/);
    expect(await callError(other.client, 'update_set', { set_id: setId, reps: 1 })).toMatch(/not found/);
    expect(await callError(other.client, 'delete_set', { set_id: setId })).toMatch(/not found/);
    const row = await env.DB.prepare('SELECT name, deleted_at FROM workouts WHERE id = ?').bind(workout.id).first<{ name: string; deleted_at: string | null }>();
    expect(row).toEqual({ name: 'Upper', deleted_at: null });
    const history = await callJson<{ workouts: unknown[] }>(other.client, 'get_workout_history', { from: '2026-10-04', to: '2026-10-04' });
    expect(history.workouts).toEqual([]);
  });
});
