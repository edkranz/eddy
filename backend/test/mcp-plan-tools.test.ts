import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { insertEquipmentProfile, insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

type Plan = { id: string; status: string; created_by: string; rationale: string; variant_group: string | null; engine_warnings: { code: string }[] };
type Created = { planned_workout: Plan; warnings: { code: string; muscle_id?: string; exercise_id?: string }[]; other_plans_on_date: { id: string }[] };

function isoDate(offsetDays: number): string {
  return new Date(Date.now() + offsetDays * 86_400_000).toISOString().slice(0, 10);
}

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime: '07:00' });
  await insertEquipmentProfile(u.userId, { name: 'Home', equipment: ['dumbbell'] });
  await insertEquipmentProfile(u.userId, { name: 'Gym', equipment: ['barbell', 'cable'] });
  return { ...u, ex, client: await connectDirect(u.userId) };
}

describe('planned workout tools', () => {
  it('creates variants for two profiles and returns engine warnings', async () => {
    const { client, ex } = await setup();
    const date = isoDate(2);
    const atGym = await callJson<Created>(client, 'create_planned_workout', {
      date, name: 'Push (gym)', doc: planDoc(ex.bench, 3), rationale: 'Chest is recovered.', equipment_profile: 'Gym', variant_group: date,
    });
    expect(atGym.planned_workout).toMatchObject({ status: 'planned', created_by: 'claude', variant_group: date });
    expect(atGym.warnings).toEqual([]);

    const atHome = await callJson<Created>(client, 'create_planned_workout', {
      date, name: 'Push (home)', doc: planDoc(ex.bench, 3), rationale: 'Same session, home kit.', equipment_profile: 'home', variant_group: date,
    });
    expect(atHome.warnings).toContainEqual(expect.objectContaining({ code: 'equipment_missing', exercise_id: ex.bench }));
    expect(atHome.other_plans_on_date.map((p) => p.id)).toEqual([atGym.planned_workout.id]);

    const listed = await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date });
    expect(listed.planned_workouts).toHaveLength(2);
  });

  it('warns about a muscle trained hard earlier the same morning', async () => {
    const { client, userId, ex } = await setup();
    await insertWorkout(userId, { startedAt: new Date(Date.now() - 3_600_000).toISOString(), exerciseId: ex.bench, sets: Array.from({ length: 6 }, () => ({ reps: 8, rir: 0 })) });
    const r = await callJson<Created>(client, 'create_planned_workout', { date: isoDate(0), name: 'Chest again', doc: planDoc(ex.fly, 3), rationale: 'Testing.' });
    expect(r.warnings).toContainEqual(expect.objectContaining({ code: 'under_recovered', muscle_id: 'chest' }));
    expect(r.planned_workout.engine_warnings.map((w) => w.code)).toContain('under_recovered');
  });

  it('updates, skips and deletes plans', async () => {
    const { client, ex } = await setup();
    const date = isoDate(3);
    const { planned_workout: p } = await callJson<Created>(client, 'create_planned_workout', { date, name: 'Legs', doc: planDoc(ex.squat, 4), rationale: 'Quads fresh.' });
    const updated = await callJson<{ planned_workout: Plan }>(client, 'update_planned_workout', { id: p.id, rationale: 'Quads fresh; squat e1RM rising.' });
    expect(updated.planned_workout.rationale).toBe('Quads fresh; squat e1RM rising.');
    const skipped = await callJson<{ planned_workout: Plan }>(client, 'update_planned_workout', { id: p.id, status: 'skipped' });
    expect(skipped.planned_workout.status).toBe('skipped');
    expect(await callJson(client, 'delete_planned_workout', { id: p.id })).toEqual({ deleted: p.id });
    expect((await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date })).planned_workouts).toEqual([]);
  });

  it('returns actionable errors', async () => {
    const { client, ex } = await setup();
    const date = isoDate(1);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc('bench-pres', 3), rationale: 'r' }))
      .toMatch(/exercise 'bench-pres' not found; did you mean '/);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3), rationale: 'r', equipment_profile: 'Office' }))
      .toMatch(/equipment profile 'Office' not found; available profiles: Gym \(id .*\), Home \(id .*\)/);
    expect(await callError(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3) })).toMatch(/Input validation error/);
    expect(await callError(client, 'update_planned_workout', { id: 'nope', name: 'Y' })).toMatch(/call get_planned_workouts/);

    const { planned_workout: p } = await callJson<Created>(client, 'create_planned_workout', { date, name: 'X', doc: planDoc(ex.bench, 3), rationale: 'r' });
    // The app marks a plan done through sync; Claude cannot.
    expect(await callError(client, 'update_planned_workout', { id: p.id, status: 'done' })).toMatch(/Input validation error/);
    await env.DB.prepare("UPDATE planned_workouts SET status = 'done' WHERE id = ?").bind(p.id).run();
    expect(await callError(client, 'update_planned_workout', { id: p.id, doc: planDoc(ex.fly, 2) })).toMatch(/already done/);
    expect(await callError(client, 'update_planned_workout', { id: p.id, status: 'planned' })).toMatch(/already done/);
    expect(await callError(client, 'update_planned_workout', { id: p.id, status: 'skipped' })).toMatch(/already done/);
    expect(await callError(client, 'delete_planned_workout', { id: p.id })).toMatch(/cannot be deleted/);
    expect((await callJson<{ planned_workouts: Plan[] }>(client, 'get_planned_workouts', { from: date, to: date })).planned_workouts[0]!.status).toBe('done');
  });
});
