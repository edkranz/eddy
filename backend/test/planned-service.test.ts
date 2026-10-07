import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, getPlannedWorkout, listPlannedWorkouts, updatePlannedWorkout,
} from '../src/plans/service';
import type { TemplateDoc } from '../src/shared/template-doc';
import { createTestUser } from './helpers';
import { apiFetch, insertEquipmentProfile, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = Date.parse('2026-10-01T06:00:00.000Z');

async function user() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC' });
  await insertEquipmentProfile(u.userId, { name: 'Home', equipment: ['dumbbell'] });
  return { ...u, ex };
}

const input = (exId: string, extra: Record<string, unknown> = {}) =>
  CreatePlanInput.parse({ date: '2026-10-02', name: 'Push', doc: planDoc(exId, 3), rationale: 'Chest is 100% recovered and at 4/10 weekly sets.', ...extra });

describe('planned workout service', () => {
  it('creates a plan with warnings, resolving the profile by name', async () => {
    const { userId, accessToken, ex } = await user();
    const r = await createPlannedWorkout(env.DB, userId, input(ex.bench, { equipment_profile: 'home' }), { createdBy: 'claude', now: NOW });
    expect(r.planned_workout).toMatchObject({ status: 'planned', created_by: 'claude', date: '2026-10-02', name: 'Push' });
    expect(r.warnings.map((w) => w.code)).toContain('equipment_missing');
    expect(r.planned_workout.engine_warnings).toEqual(r.warnings);
    expect(r.other_plans_on_date).toEqual([]);

    const pull = await apiFetch('/v1/sync', accessToken, { method: 'POST', body: JSON.stringify({ cursor: 0, changes: [] }) });
    const body = await pull.json<{ changes: { table: string; row: { id: string } }[] }>();
    expect(body.changes.some((c) => c.table === 'planned_workouts' && c.row.id === r.planned_workout.id)).toBe(true);
  });

  it('reports other plans on the same date', async () => {
    const { userId, ex } = await user();
    const first = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    const second = await createPlannedWorkout(env.DB, userId, input(ex.pushup), { createdBy: 'claude', now: NOW });
    expect(second.other_plans_on_date.map((p) => p.id)).toEqual([first.planned_workout.id]);
  });

  it('requires a rationale', () => {
    expect(CreatePlanInput.safeParse({ date: '2026-10-02', name: 'x', doc: planDoc('a', 1) }).success).toBe(false);
  });

  it('lists a date range and validates the range', async () => {
    const { userId, ex } = await user();
    await createPlannedWorkout(env.DB, userId, input(ex.bench, { date: '2026-10-02' }), { createdBy: 'claude', now: NOW });
    await createPlannedWorkout(env.DB, userId, input(ex.bench, { date: '2026-10-09' }), { createdBy: 'claude', now: NOW });
    expect((await listPlannedWorkouts(env.DB, userId, '2026-10-01', '2026-10-03')).map((p) => p.date)).toEqual(['2026-10-02']);
    await expect(listPlannedWorkouts(env.DB, userId, '2026-10-03', '2026-10-01')).rejects.toMatchObject({ status: 400 });
    await expect(listPlannedWorkouts(env.DB, userId, '2026-10-01', '2026-12-31')).rejects.toMatchObject({ status: 400 });
  });

  it('updates status without revalidating and re-validates doc changes', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    const renamed = await updatePlannedWorkout(env.DB, userId, { id: p.id, name: 'Push B', doc: planDoc(ex.pushup, 2) }, NOW);
    expect(renamed.planned_workout.name).toBe('Push B');
    expect((renamed.planned_workout.doc as TemplateDoc).blocks[0]!.items[0]!.exercise_id).toBe(ex.pushup);
    const skipped = await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'skipped' }, NOW);
    expect(skipped.planned_workout.status).toBe('skipped');
  });

  it('refuses content edits and deletion once a plan is started or done', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    await expect(updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.pushup, 1) }, NOW))
      .rejects.toMatchObject({ status: 409, code: 'conflict', message: expect.stringMatching(/already started.*Create a new plan instead/) });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'done' }, NOW);
    await expect(deletePlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 409 });
    expect((await getPlannedWorkout(env.DB, userId, p.id)).status).toBe('done');
  });

  it('tombstones deleted plans and explains unknown ids', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    expect(await deletePlannedWorkout(env.DB, userId, p.id)).toEqual({ deleted: p.id });
    expect(await listPlannedWorkouts(env.DB, userId, '2026-10-02', '2026-10-02')).toEqual([]);
    const row = await env.DB.prepare('SELECT deleted_at FROM planned_workouts WHERE id = ?').bind(p.id).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();
    await expect(getPlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 404, message: expect.stringMatching(/get_planned_workouts/) });
  });
});
