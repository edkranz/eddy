import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import {
  CreatePlanInput, createPlannedWorkout, deletePlannedWorkout, getPlannedWorkout, listPlannedWorkouts, updatePlannedWorkout,
} from '../src/plans/service';
import type { TemplateDoc } from '../src/shared/template-doc';
import { setExerciseSettings } from '../src/exercises/settings';
import { countQueries } from '../src/lib/query-count';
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

  it('refuses deletion once a plan is started or done', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    await expect(deletePlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 409 });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'done' }, NOW);
    await expect(deletePlannedWorkout(env.DB, userId, p.id)).rejects.toMatchObject({ status: 409 });
    expect((await getPlannedWorkout(env.DB, userId, p.id)).status).toBe('done');
  });

  it('a started plan accepts a doc change and bumps doc_rev', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    expect(p.doc_rev).toBe(0);
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    const r = await updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.pushup, 2), name: 'Push B', rationale: 'Swapped bench for push-ups.' }, NOW);
    expect(r.planned_workout).toMatchObject({ status: 'started', name: 'Push B', rationale: 'Swapped bench for push-ups.', doc_rev: 1 });
    expect((r.planned_workout.doc as TemplateDoc).blocks[0]!.items[0]!.exercise_id).toBe(ex.pushup);
    expect(r.note).toBe('The app applies this to exercises with no logged sets; exercises already started keep what was logged.');
    const again = await updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.bench, 3) }, NOW);
    expect(again.planned_workout.doc_rev).toBe(2);
    expect((await getPlannedWorkout(env.DB, userId, p.id)).doc_rev).toBe(2);
  });

  it('attaches the started-plan note only when a started plan\'s doc changes', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, name: 'Renamed' }, NOW)).note).toBeUndefined();
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, rationale: 'Because.' }, NOW)).note).toBeUndefined();
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.pushup, 2) }, NOW)).note).toMatch(/exercises already started keep what was logged/);
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'done' }, NOW)).note).toBeUndefined();
  });

  it('a doc change to a started plan recomputes its safety warnings; other edits keep the stored ones', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p, warnings } = await createPlannedWorkout(env.DB, userId, input(ex.bench, { equipment_profile: 'home' }), { createdBy: 'claude', now: NOW });
    expect(warnings.map((w) => w.code)).toContain('equipment_missing');
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    // No doc change: the stored warnings stay.
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, name: 'Push B' }, NOW)).warnings).toEqual(warnings);
    // The athlete avoids push-ups; the coach swaps bench (no barbell at home) for push-ups.
    await setExerciseSettings(env.DB, userId, { exercise_id: ex.pushup, preference: 'avoid' }, NOW);
    const counted = countQueries(env.DB);
    const r = await updatePlannedWorkout(counted.db, userId, { id: p.id, doc: planDoc(ex.pushup, 2) }, NOW);
    expect(counted.queries).toBeLessThanOrEqual(50);
    const codes = r.warnings.map((w) => w.code);
    expect(codes).toContain('avoided_exercise');
    expect(codes).not.toContain('equipment_missing');
    expect(r.planned_workout.engine_warnings).toEqual(r.warnings);
    expect((await getPlannedWorkout(env.DB, userId, p.id)).engine_warnings).toEqual(r.warnings);
  });

  it('bumps doc_rev on a doc change to a plan that is still planned, and not on other edits', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    expect((await updatePlannedWorkout(env.DB, userId, { id: p.id, name: 'Renamed' }, NOW)).planned_workout.doc_rev).toBe(0);
    const r = await updatePlannedWorkout(env.DB, userId, { id: p.id, doc: planDoc(ex.pushup, 2) }, NOW);
    expect(r.planned_workout.doc_rev).toBe(1);
    expect(r.note).toBeUndefined();
  });

  it('a started plan still rejects a date, kind, status, profile or variant change', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    const locked = /already started.*Create a new plan instead/;
    for (const change of [
      { date: '2026-10-05' }, { kind: 'rest' as const }, { status: 'planned' as const }, { status: 'skipped' as const },
      { equipment_profile: 'home' }, { variant_group: 'x' }, { start_time: '10:00' },
    ]) {
      await expect(updatePlannedWorkout(env.DB, userId, { id: p.id, ...change }, NOW), JSON.stringify(change))
        .rejects.toMatchObject({ status: 409, code: 'conflict', message: expect.stringMatching(locked) });
    }
    expect((await getPlannedWorkout(env.DB, userId, p.id))).toMatchObject({ date: '2026-10-02', kind: 'strength', status: 'started', doc_rev: 0 });
  });

  it('a done plan rejects a doc change', async () => {
    const { userId, ex } = await user();
    const { planned_workout: p } = await createPlannedWorkout(env.DB, userId, input(ex.bench), { createdBy: 'claude', now: NOW });
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'started' }, NOW);
    await updatePlannedWorkout(env.DB, userId, { id: p.id, status: 'done' }, NOW);
    for (const change of [{ doc: planDoc(ex.pushup, 1) }, { name: 'Other' }, { rationale: 'x' }]) {
      await expect(updatePlannedWorkout(env.DB, userId, { id: p.id, ...change }, NOW), JSON.stringify(change))
        .rejects.toMatchObject({ status: 409, message: expect.stringMatching(/already done.*Create a new plan instead/) });
    }
    expect((await getPlannedWorkout(env.DB, userId, p.id)).doc_rev).toBe(0);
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
