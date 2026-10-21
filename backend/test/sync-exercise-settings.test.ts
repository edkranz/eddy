import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { SUPPRESSIBLE_CODES } from '../src/shared/exercise-settings';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';

const T0 = '2026-10-21T09:00:00.000Z';
const T1 = '2026-10-21T10:00:00.000Z';
const T2 = '2026-10-21T11:00:00.000Z';

function settings(id: string, extra: Record<string, unknown> = {}, updated_at = T1) {
  return { table: 'user_exercise_settings', row: { id, exercise_id: 'pullups', created_at: T0, updated_at, ...extra } };
}

const stored = (id: string) => env.DB.prepare('SELECT * FROM user_exercise_settings WHERE id = ?').bind(id).first<Record<string, unknown>>();

describe('user_exercise_settings sync', () => {
  it('accepts and pulls an exercise settings row', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const row = settings(id, {
      reps_min: 5, reps_max: 8, load_increment_kg: 1.25, ignore_next_target: true, suppress_warnings: ['e1rm_stall', 'rir_drift'],
      preference: 'prefer', max_test_interval_days: 21, reason: 'Pull-ups follow the GTG policy',
    });
    expect(await applyChanges(env.DB, userId, [row])).toEqual({ applied: 1, rejected: [] });
    expect(await stored(id)).toMatchObject({ ignore_next_target: 1, suppress_warnings: '["e1rm_stall","rir_drift"]', user_id: userId });

    const pulled = (await pullChanges(env.DB, userId, 0)).changes.find((c) => c.table === 'user_exercise_settings');
    expect(pulled!.row).toMatchObject({
      id, exercise_id: 'pullups', reps_min: 5, reps_max: 8, load_increment_kg: 1.25, ignore_next_target: true,
      suppress_warnings: ['e1rm_stall', 'rir_drift'], preference: 'prefer', max_test_interval_days: 21,
      reason: 'Pull-ups follow the GTG policy', user_id: userId,
    });
    expect(pulled!.row.server_seq).toBeGreaterThan(0);
  });

  it('defaults a row that sends only its exercise', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    expect((await applyChanges(env.DB, userId, [settings(id)])).rejected).toEqual([]);
    expect(await stored(id)).toMatchObject({
      ignore_next_target: 0, suppress_warnings: '[]', reps_min: null, preference: null, max_test_interval_days: null, reason: null,
    });
  });

  it('rejects a row that suppresses without a reason', async () => {
    const { userId } = await createTestUser();
    const a = uuidv7();
    const b = uuidv7();
    const c = uuidv7();
    const res = await applyChanges(env.DB, userId, [
      settings(a, { suppress_warnings: ['e1rm_stall'] }),
      settings(b, { ignore_next_target: true }),
      settings(c, { ignore_next_target: true, reason: '' }),
    ]);
    expect(res.applied).toBe(0);
    expect(res.rejected.map((r) => [r.id, r.reason])).toEqual([[a, 'invalid_exercise_settings'], [b, 'invalid_exercise_settings'], [c, 'invalid_exercise_settings']]);
    expect(await stored(a)).toBeNull();
  });

  it('accepts a reason on a row that suppresses nothing, and a row that clears both switches without one', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    expect((await applyChanges(env.DB, userId, [settings(id, { suppress_warnings: ['e1rm_stall'], reason: 'Max-test only' })])).rejected).toEqual([]);
    expect((await applyChanges(env.DB, userId, [settings(id, { suppress_warnings: [], ignore_next_target: false, reason: null }, T2)])).rejected).toEqual([]);
    expect(await stored(id)).toMatchObject({ suppress_warnings: '[]', ignore_next_target: 0, reason: null });
  });

  it('rejects under_recovered in suppress_warnings', async () => {
    const { userId } = await createTestUser();
    expect(SUPPRESSIBLE_CODES).not.toContain('under_recovered');
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [settings(id, { suppress_warnings: ['under_recovered'], reason: 'I feel fine' })]);
    expect(res.rejected).toEqual([{ table: 'user_exercise_settings', id, reason: 'invalid_exercise_settings' }]);
  });

  it.each([
    ['reps_min above reps_max', { reps_min: 9, reps_max: 5 }],
    ['an interval under 7', { max_test_interval_days: 6 }],
    ['an interval over 56', { max_test_interval_days: 57 }],
    ['a fractional interval', { max_test_interval_days: 14.5 }],
    ['an unknown preference', { preference: 'hate' }],
    ['a reason over 300 characters', { reason: 'x'.repeat(301) }],
    ['a zero load step', { load_increment_kg: 0 }],
    ['suppress_warnings that is not a list', { suppress_warnings: 'e1rm_stall', reason: 'r' }],
  ])('rejects %s', async (_name, extra) => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [settings(id, extra)]);
    expect(res.rejected.map((r) => r.reason)).toEqual(['invalid_exercise_settings']);
  });

  it('accepts the interval bounds 7 and 56', async () => {
    const { userId } = await createTestUser();
    const res = await applyChanges(env.DB, userId, [
      settings(uuidv7(), { max_test_interval_days: 7 }),
      { table: 'user_exercise_settings', row: { id: uuidv7(), exercise_id: 'dips', created_at: T0, updated_at: T1, max_test_interval_days: 56 } },
    ]);
    expect(res).toEqual({ applied: 2, rejected: [] });
  });

  it('an omitted column keeps the stored value', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, userId, [settings(id, {
      reps_min: 5, reps_max: 8, ignore_next_target: true, suppress_warnings: ['rir_drift'], reason: 'Coach call', max_test_interval_days: 28,
    })]);
    // A build that does not send the newer columns: only the load step.
    expect((await applyChanges(env.DB, userId, [settings(id, { load_increment_kg: 2.5 }, T2)])).rejected).toEqual([]);
    expect(await stored(id)).toMatchObject({
      reps_min: 5, reps_max: 8, load_increment_kg: 2.5, ignore_next_target: 1, suppress_warnings: '["rir_drift"]', reason: 'Coach call',
      max_test_interval_days: 28, updated_at: T2,
    });
    // A null for a NOT NULL column is "not sent", too.
    await applyChanges(env.DB, userId, [settings(id, { ignore_next_target: null, suppress_warnings: null, reason: 'Coach call' }, '2026-10-21T12:00:00.000Z')]);
    expect(await stored(id)).toMatchObject({ ignore_next_target: 1, suppress_warnings: '["rir_drift"]' });
  });

  it('keeps one live row per exercise: a second id is a duplicate, a deleted one makes way', async () => {
    const { userId } = await createTestUser();
    const first = uuidv7();
    const second = uuidv7();
    await applyChanges(env.DB, userId, [settings(first)]);
    const res = await applyChanges(env.DB, userId, [settings(second, {}, T2)]);
    expect(res.rejected.map((r) => r.reason)).toEqual([expect.stringMatching(/^duplicate:/)]);
    await applyChanges(env.DB, userId, [settings(first, { deleted_at: T2 }, T2)]);
    expect((await applyChanges(env.DB, userId, [settings(second, {}, '2026-10-21T12:00:00.000Z')])).rejected).toEqual([]);
  });

  it('is private to the user', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const id = uuidv7();
    await applyChanges(env.DB, a.userId, [settings(id)]);
    const res = await applyChanges(env.DB, b.userId, [settings(id, { reps_min: 1 }, T2)]);
    expect(res.rejected).toEqual([{ table: 'user_exercise_settings', id, reason: 'forbidden' }]);
    expect((await pullChanges(env.DB, b.userId, 0)).changes.filter((c) => c.table === 'user_exercise_settings')).toEqual([]);
  });
});

describe('the batch\'s other synced columns', () => {
  it('takes and pulls exclude_from_trends, plan_notes, doc_rev, equipment_alternatives and the load steps', async () => {
    const { userId } = await createTestUser();
    const exerciseId = uuidv7();
    const folder = uuidv7();
    const routine = uuidv7();
    const workout = uuidv7();
    const wex = uuidv7();
    const plan = uuidv7();
    const doc = { v: 1, rest_s: 90, blocks: [{ kind: 'main', items: [{ exercise_id: 'pushups', sets: [{ type: 'normal', reps_min: 8, reps_max: 12 }] }] }] };
    const res = await applyChanges(env.DB, userId, [
      { table: 'exercises', row: {
        id: exerciseId, name: 'Step calf raise', source: 'custom', category: 'strength', equipment: ['box'], mechanic: null, force: null,
        level: null, instructions: [], tracking_type: 'weight_reps', bw_factor: null, eccentric_heavy: false, straight_arm: false,
        muscles: [{ muscle_id: 'calves', role: 'primary' }], media: [], aliases: [], ref_version: null,
        equipment_alternatives: [['machine'], ['dumbbell', 'box'], []], created_at: T0, updated_at: T1,
      } },
      { table: 'routine_folders', row: { id: folder, name: 'F', sort: 0, created_at: T0, updated_at: T1 } },
      { table: 'routines', row: { id: routine, folder_id: folder, name: 'R', notes: null, doc, sort: 0, created_at: T0, updated_at: T1 } },
      { table: 'workouts', row: { id: workout, name: 'W', started_at: T0, ended_at: null, routine_id: null, planned_workout_id: null, equipment_profile_id: null, source: 'app', notes: null, external_ref: null, created_at: T0, updated_at: T1 } },
      { table: 'workout_exercises', row: { id: wex, workout_id: workout, exercise_id: exerciseId, sort: 0, superset: null, notes: null, exclude_from_trends: true, plan_notes: 'Slow tempo', created_at: T0, updated_at: T1 } },
      { table: 'planned_workouts', row: {
        id: plan, date: '2026-10-22', name: 'P', status: 'planned', created_by: 'claude', rationale: 'r', equipment_profile_id: null,
        variant_group: null, doc, engine_warnings: [], start_time: null, remind_before_min: null, kind: 'strength', activity_id: null,
        match_locked: 0, doc_rev: 3, created_at: T0, updated_at: T1,
      } },
      { table: 'user_settings', row: { id: userId, cable_increment_kg: 2.5, machine_increment_kg: 5, updated_at: '2030-01-01T00:00:00.000Z' } },
    ]);
    expect(res.rejected).toEqual([]);
    const rows = Object.fromEntries((await pullChanges(env.DB, userId, 0)).changes.map((c) => [`${c.table}:${c.row.id}`, c.row]));
    expect(rows[`exercises:${exerciseId}`]).toMatchObject({ equipment_alternatives: [['machine'], ['dumbbell', 'box'], []] });
    expect(rows[`workout_exercises:${wex}`]).toMatchObject({ exclude_from_trends: true, plan_notes: 'Slow tempo' });
    expect(rows[`planned_workouts:${plan}`]).toMatchObject({ doc_rev: 3 });
    expect(rows[`user_settings:${userId}`]).toMatchObject({ cable_increment_kg: 2.5, machine_increment_kg: 5 });
  });

  it('refuses a cable or machine step that is not above 0 or is over 20 kg; null resets it', async () => {
    const { userId } = await createTestUser();
    const push = (row: Record<string, unknown>, at: string) => applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: at, ...row } }]);
    for (const [i, bad] of [{ cable_increment_kg: 0 }, { machine_increment_kg: -2.5 }, { cable_increment_kg: 25 }, { machine_increment_kg: 'x' }].entries()) {
      expect((await push(bad, `2030-01-0${i + 1}T00:00:00.000Z`)).rejected, JSON.stringify(bad))
        .toEqual([{ table: 'user_settings', id: userId, reason: 'invalid_load_increment' }]);
    }
    expect((await push({ cable_increment_kg: 20, machine_increment_kg: null }, '2030-02-01T00:00:00.000Z')).rejected).toEqual([]);
  });

  it('defaults the NOT NULL columns, and a null from an older build keeps the stored value', async () => {
    const { userId } = await createTestUser();
    const folder = uuidv7();
    const workout = uuidv7();
    const wex = uuidv7();
    const plan = uuidv7();
    const doc = { v: 1, rest_s: 90, blocks: [{ kind: 'main', items: [{ exercise_id: 'pushups', sets: [{ type: 'normal', reps_min: 8, reps_max: 12 }] }] }] };
    const wexRow = (extra: Record<string, unknown>, updated_at = T1) => ({ table: 'workout_exercises', row: { id: wex, workout_id: workout, exercise_id: 'pushups', sort: 0, superset: null, notes: null, created_at: T0, updated_at, ...extra } });
    const planRow = (extra: Record<string, unknown>, updated_at = T1) => ({ table: 'planned_workouts', row: { id: plan, date: '2026-10-22', name: 'P', status: 'planned', created_by: 'claude', rationale: 'r', doc, engine_warnings: [], created_at: T0, updated_at, ...extra } });
    await applyChanges(env.DB, userId, [
      { table: 'routine_folders', row: { id: folder, name: 'F', sort: 0, created_at: T0, updated_at: T1 } },
      { table: 'workouts', row: { id: workout, name: 'W', started_at: T0, source: 'app', created_at: T0, updated_at: T1 } },
      wexRow({}), planRow({}),
    ]);
    const get = (t: string, id: string) => env.DB.prepare(`SELECT * FROM ${t} WHERE id = ?`).bind(id).first<Record<string, unknown>>();
    expect(await get('workout_exercises', wex)).toMatchObject({ exclude_from_trends: 0, plan_notes: null });
    expect(await get('planned_workouts', plan)).toMatchObject({ doc_rev: 0 });

    await applyChanges(env.DB, userId, [wexRow({ exclude_from_trends: true }, T2), planRow({ doc_rev: 4 }, T2)]);
    await applyChanges(env.DB, userId, [wexRow({ exclude_from_trends: null }, '2026-10-21T12:00:00.000Z'), planRow({ doc_rev: null }, '2026-10-21T12:00:00.000Z')]);
    expect(await get('workout_exercises', wex)).toMatchObject({ exclude_from_trends: 1 });
    expect(await get('planned_workouts', plan)).toMatchObject({ doc_rev: 4 });
  });
});
