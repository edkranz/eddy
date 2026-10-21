import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadEngineInput } from '../src/engine/load';
import { createTestUser } from './helpers';
import {
  hoursAgo, insertBodyweight, insertExercise, insertOverride, insertPlan, insertRoutine, insertWorkout,
} from './recovery-fixtures';

describe('loadEngineInput (D1)', () => {
  it('reads overrides, custom exercises, windowed sets and the latest bodyweight', async () => {
    const { userId } = await createTestUser(env);
    const now = Date.now();
    await insertExercise(userId, 'm3-load-press', [{ muscle_id: 'chest', role: 'primary' }]);
    await insertOverride(userId, 'chest', { tau_h: 40 }, hoursAgo(2, now));
    await insertOverride(userId, 'chest', { tau_h: 24, weekly_target_min: 12 }, hoursAgo(1, now)); // latest wins
    await insertWorkout(userId, { startedAt: hoursAgo(24, now), exerciseId: 'm3-load-press', sets: [
      { type: 'warmup', weightKg: 60, reps: 8, rir: 4 },
      { weightKg: 100, reps: 8, rir: 2 },
      { weightKg: 101, reps: 8, rir: 2, deleted: true },           // tombstoned → excluded
    ] });
    await insertWorkout(userId, { startedAt: hoursAgo(24 * 57, now), exerciseId: 'm3-load-press',
      sets: [{ weightKg: 70, reps: 8, rir: 2 }] });                  // older than 56 days → excluded
    await insertWorkout(userId, { startedAt: hoursAgo(2, now), exerciseId: 'm3-load-press',
      sets: [{ weightKg: 80, reps: 8, rir: 2, completedAt: null }] }); // app set never ticked → excluded
    await insertWorkout(userId, { startedAt: hoursAgo(3, now), exerciseId: 'm3-load-press', source: 'hevy_import',
      sets: [{ weightKg: 90, reps: 5, rir: null, completedAt: null }] }); // imported, no completed_at → included
    await insertWorkout(userId, { startedAt: hoursAgo(4, now), exerciseId: 'm3-load-press', source: 'other',
      sets: [{ weightKg: 85, reps: 5, rir: 2, completedAt: null }] }); // not an import, never ticked → excluded
    await insertBodyweight(userId, 82, hoursAgo(48, now));
    await insertBodyweight(userId, 80, hoursAgo(12, now));

    const input = await loadEngineInput(env.DB, userId, now);

    expect(input.sets.map((s) => s.weightKg!).sort((a, b) => a - b)).toEqual([60, 90, 100]);
    const imported = input.sets.find((s) => s.weightKg === 90)!;
    expect(imported.at).toBe(imported.workoutStartedAt);
    expect(input.muscles.find((m) => m.id === 'chest')).toMatchObject({ tauH: 24, weeklyMin: 12 });
    expect(input.muscles.length).toBeGreaterThanOrEqual(22); // reference muscles from the seed
    expect(input.exercises.get('m3-load-press')?.muscles).toEqual([{ muscleId: 'chest', role: 'primary' }]);
    expect([...input.exercises.keys()]).toEqual(['m3-load-press']); // only exercises that appear in the sets
    expect(input.bodyweightKg).toBe(80);
    expect(input.trainingStatus).toBe('trained');
  });

  it('reads dumbbell_increment_kg into the plate inventory (default 2 kg per dumbbell)', async () => {
    const { userId } = await createTestUser(env);
    expect((await loadEngineInput(env.DB, userId, Date.now())).plateInventory.dumbbellIncrementKg).toBe(2);
    await env.DB.prepare('UPDATE user_settings SET dumbbell_increment_kg = 2.5 WHERE id = ?').bind(userId).run();
    expect((await loadEngineInput(env.DB, userId, Date.now())).plateInventory.dumbbellIncrementKg).toBe(2.5);
  });

  it("never reads another user's rows", async () => {
    const me = await createTestUser(env);
    const other = await createTestUser(env);
    const now = Date.now();
    await insertExercise(other.userId, 'm3-other-press', [{ muscle_id: 'chest', role: 'primary' }]);
    await insertOverride(other.userId, 'chest', { tau_h: 99 });
    await insertWorkout(other.userId, { startedAt: hoursAgo(5, now), exerciseId: 'm3-other-press',
      sets: [{ weightKg: 100, reps: 8, rir: 2 }] });
    await insertBodyweight(other.userId, 120, hoursAgo(1, now));

    const input = await loadEngineInput(env.DB, me.userId, now);

    expect(input.sets).toEqual([]);
    expect(input.exercises.has('m3-other-press')).toBe(false);
    expect(input.muscles.find((m) => m.id === 'chest')?.tauH).not.toBe(99);
    expect(input.bodyweightKg).toBeNull();
  });

  it("takes rep ranges from the workout's routine doc", async () => {
    const { userId } = await createTestUser(env);
    const now = Date.now();
    await insertExercise(userId, 'm3-routine-press', [{ muscle_id: 'chest', role: 'primary' }]);
    const routineId = crypto.randomUUID();
    await insertRoutine(userId, routineId, { v: 1, blocks: [{ kind: 'main', items: [
      { exercise_id: 'm3-routine-press', sets: [{ type: 'normal', reps_min: 8, reps_max: 12, rir_target: 1 }] },
    ] }] });
    await insertWorkout(userId, { startedAt: hoursAgo(24, now), exerciseId: 'm3-routine-press', routineId,
      sets: [{ weightKg: 100, reps: 12, rir: 1 }] });

    const input = await loadEngineInput(env.DB, userId, now);

    expect(input.templateTargets.get('m3-routine-press')).toEqual({ repsMin: 8, repsMax: 12, holdS: null, rirTarget: 1 });
  });

  describe('plan docs as rep-range sources (#31 - next_target rep range)', () => {
    const press = (id: string, min: number, max: number) =>
      ({ v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: id, sets: [{ type: 'normal', reps_min: min, reps_max: max }] }] }] });

    it('a workout started from a plan feeds its doc reps_min/reps_max', async () => {
      const { userId } = await createTestUser(env);
      const now = Date.now();
      await insertExercise(userId, 'g2-plan-press', [{ muscle_id: 'chest', role: 'primary' }]);
      const planId = crypto.randomUUID();
      await insertPlan(userId, planId, press('g2-plan-press', 8, 12));
      await insertWorkout(userId, { startedAt: hoursAgo(24, now), exerciseId: 'g2-plan-press', plannedWorkoutId: planId,
        sets: [{ weightKg: 30, reps: 10, rir: 2 }] });

      const input = await loadEngineInput(env.DB, userId, now);

      expect(input.templateTargets.get('g2-plan-press')).toEqual({ repsMin: 8, repsMax: 12, holdS: null, rirTarget: null });
    });

    it('the newest source containing the exercise wins, whether it is a plan or a routine', async () => {
      const { userId } = await createTestUser(env);
      const now = Date.now();
      await insertExercise(userId, 'g2-mixed-press', [{ muscle_id: 'chest', role: 'primary' }]);
      const routineId = crypto.randomUUID();
      const planId = crypto.randomUUID();
      await insertRoutine(userId, routineId, press('g2-mixed-press', 5, 5));
      await insertPlan(userId, planId, press('g2-mixed-press', 8, 12));
      await insertWorkout(userId, { startedAt: hoursAgo(72, now), exerciseId: 'g2-mixed-press', routineId, sets: [{ weightKg: 30, reps: 5, rir: 2 }] });
      await insertWorkout(userId, { startedAt: hoursAgo(24, now), exerciseId: 'g2-mixed-press', plannedWorkoutId: planId, sets: [{ weightKg: 30, reps: 10, rir: 2 }] });

      const input = await loadEngineInput(env.DB, userId, now);

      expect(input.templateTargets.get('g2-mixed-press')).toMatchObject({ repsMin: 8, repsMax: 12 });
    });

    it('skips a run or rest plan whose doc is not a template, and never reads another user\'s plan', async () => {
      const me = await createTestUser(env);
      const other = await createTestUser(env);
      const now = Date.now();
      await insertExercise(me.userId, 'g2-skip-press', [{ muscle_id: 'chest', role: 'primary' }]);
      const restId = crypto.randomUUID();
      const foreignId = crypto.randomUUID();
      await insertPlan(me.userId, restId, { v: 1, rest: { note: 'off' } }, 'rest');
      await insertPlan(other.userId, foreignId, press('g2-skip-press', 1, 2));
      await insertWorkout(me.userId, { startedAt: hoursAgo(48, now), exerciseId: 'g2-skip-press', plannedWorkoutId: restId, sets: [{ weightKg: 30, reps: 10, rir: 2 }] });
      await insertWorkout(me.userId, { startedAt: hoursAgo(24, now), exerciseId: 'g2-skip-press', plannedWorkoutId: foreignId, sets: [{ weightKg: 30, reps: 10, rir: 2 }] });

      const input = await loadEngineInput(env.DB, me.userId, now);

      expect(input.templateTargets.has('g2-skip-press')).toBe(false);
    });
  });

  it('reads exercise settings and the cable and machine steps', async () => {
    const { userId } = await createTestUser(env);
    const empty = await loadEngineInput(env.DB, userId, Date.now());
    expect(empty.exerciseSettings?.size ?? 0).toBe(0);
    expect(empty.plateInventory.cableIncrementKg).toBeUndefined();
    expect(empty.plateInventory.machineIncrementKg).toBeUndefined();

    await env.DB.prepare('UPDATE user_settings SET cable_increment_kg = 5, machine_increment_kg = 10 WHERE id = ?').bind(userId).run();
    const now = new Date().toISOString();
    await env.DB.prepare(
      `INSERT INTO user_exercise_settings (id, exercise_id, reps_min, reps_max, load_increment_kg, user_id, created_at, updated_at, server_seq)
       VALUES (?, 'g2-any', 5, 8, 2, ?, ?, ?, 1)`,
    ).bind(crypto.randomUUID(), userId, now, now).run();

    const input = await loadEngineInput(env.DB, userId, Date.now());

    expect(input.plateInventory).toMatchObject({ cableIncrementKg: 5, machineIncrementKg: 10 });
    expect(input.exerciseSettings?.get('g2-any')).toMatchObject({ repsMin: 5, repsMax: 8, loadIncrementKg: 2 });
  });

  it('leaves out a cable or machine step that is not above 0 (a stored 0 would make every grid NaN)', async () => {
    const { userId } = await createTestUser(env);
    await env.DB.prepare('UPDATE user_settings SET cable_increment_kg = 0, machine_increment_kg = -1 WHERE id = ?').bind(userId).run();
    const input = await loadEngineInput(env.DB, userId, Date.now());
    expect(input.plateInventory.cableIncrementKg).toBeUndefined();
    expect(input.plateInventory.machineIncrementKg).toBeUndefined();
  });

  it('reads only the reference exercises the sets name, and none for a user with no history (#1 - Cloudflare free tier)', async () => {
    const ref = await env.DB.prepare('SELECT id FROM exercises WHERE user_id IS NULL ORDER BY id LIMIT 1').first<{ id: string }>();
    const total = await env.DB.prepare('SELECT COUNT(*) AS n FROM exercises WHERE user_id IS NULL').first<{ n: number }>();
    expect(total!.n).toBeGreaterThan(100);
    const { userId } = await createTestUser(env);
    const now = Date.now();
    await insertWorkout(userId, { startedAt: hoursAgo(5, now), exerciseId: ref!.id, sets: [{ weightKg: 60, reps: 8, rir: 2 }] });
    expect([...(await loadEngineInput(env.DB, userId, now)).exercises.keys()]).toEqual([ref!.id]);
    const empty = await createTestUser(env);
    expect((await loadEngineInput(env.DB, empty.userId, now)).exercises.size).toBe(0);
  });
});
