import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { DOCUMENT_SECTIONS } from '../src/account/format';
import { deleteBody, exportOf, rowCounts, seedEverything } from './account-helpers';
import { api, authed, createTestUser } from './helpers';

describe('the batch\'s tables in the account export and deletion', () => {
  it('exports and deletes weekly schedule, limitations, coach tasks and exercise settings', async () => {
    const u = await createTestUser();
    const other = await createTestUser();
    await seedEverything(u.userId);
    await seedEverything(other.userId);

    const { doc } = await exportOf(u.accessToken);
    expect(DOCUMENT_SECTIONS).toEqual(expect.arrayContaining(['user_exercise_settings', 'weekly_schedule_slots', 'limitations', 'coach_tasks']));
    expect(doc.user_exercise_settings).toEqual([expect.objectContaining({
      exercise_id: 'pullups', reps_min: 5, reps_max: 8, load_increment_kg: 1.25, ignore_next_target: true,
      suppress_warnings: ['e1rm_stall'], preference: 'prefer', max_test_interval_days: 21, reason: 'Follows the GTG policy',
    })]);
    expect(doc.weekly_schedule_slots).toEqual([expect.objectContaining({
      weekday: 2, kind: 'run', routine_id: null, run: { type: 'easy', distance_km: 6 }, start_time: '06:30', note: 'Easy', sort: 0,
    })]);
    expect(doc.limitations).toEqual([expect.objectContaining({
      area: 'lower back', muscle_ids: ['erectors'], exercise_ids: ['deadlift'], status: 'active', rule: 'No loaded spinal flexion',
      started_on: '2026-10-01', resolved_on: null,
    })]);
    expect(doc.coach_tasks).toEqual([expect.objectContaining({
      title: 'Retest pull-up max', due_on: '2026-11-01', condition: null, status: 'open', outcome: null, done_at: null,
    })]);
    for (const section of ['weekly_schedule_slots', 'limitations', 'coach_tasks'] as const) {
      for (const row of doc[section] as Record<string, unknown>[]) {
        expect(row).not.toHaveProperty('user_id');
        expect(row).toHaveProperty('created_at');
        expect(row).toHaveProperty('updated_at');
      }
    }
    expect(JSON.stringify(doc)).not.toContain(other.userId);

    const before = await rowCounts(u.userId);
    for (const t of ['user_exercise_settings', 'weekly_schedule_slots', 'limitations', 'coach_tasks']) expect(before[t], t).toBe(1);
    const otherBefore = await rowCounts(other.userId);

    const res = await authed(api, u.accessToken)('/v1/account', deleteBody());
    expect(res.status).toBe(200);
    const after = await rowCounts(u.userId);
    for (const t of ['user_exercise_settings', 'weekly_schedule_slots', 'limitations', 'coach_tasks']) expect(after[t], t).toBe(0);
    expect(await rowCounts(other.userId)).toEqual(otherBefore);
    expect(
      (await env.DB.prepare('SELECT COUNT(*) AS n FROM coach_tasks WHERE user_id = ?').bind(u.userId).first<{ n: number }>())!.n,
    ).toBe(0);
  });

  it('imports the coach records back after the account is deleted, and refuses another account\'s ids', async () => {
    const u = await createTestUser();
    await seedEverything(u.userId);
    const { doc } = await exportOf(u.accessToken);
    const slot = (doc.weekly_schedule_slots as { id: string }[])[0]!;
    const part = { format: doc.format, version: doc.version, weekly_schedule_slots: doc.weekly_schedule_slots, limitations: doc.limitations, coach_tasks: doc.coach_tasks };
    const post = (token: string, body: unknown) =>
      authed(api, token)('/v1/account/import', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

    // The ids are the account's: another account cannot take them over while the account exists.
    const other = await createTestUser();
    const refused = await (await post(other.accessToken, part)).json<{ errors: { section: string; reason: string }[] }>();
    expect(refused).toMatchObject({ totals: { received: 3, applied: 0, rejected: 3 } });
    expect(refused.errors.map((e) => e.reason)).toEqual(Array(3).fill('id_used_by_another_account'));
    const stolen = { format: doc.format, version: doc.version, weekly_schedule_slots: [{ ...slot, note: 'Stolen', updated_at: '2099-01-01T00:00:00.000Z' }] };
    await post(other.accessToken, stolen);
    expect(await env.DB.prepare('SELECT note, user_id FROM weekly_schedule_slots WHERE id = ?').bind(slot.id).first()).toEqual({ note: 'Easy', user_id: u.userId });

    // After the account is gone the same file restores them in a new account, and a second import changes nothing.
    expect((await authed(api, u.accessToken)('/v1/account', deleteBody())).status).toBe(200);
    const fresh = await createTestUser();
    const first = await (await post(fresh.accessToken, part)).json<{ errors: unknown[] }>();
    expect(first.errors).toEqual([]);
    expect(first).toMatchObject({ totals: { received: 3, applied: 3, skipped: 0, rejected: 0 } });
    expect(await (await post(fresh.accessToken, part)).json()).toMatchObject({ totals: { received: 3, applied: 0, skipped: 3, rejected: 0 } });
    const again = await exportOf(fresh.accessToken);
    expect(again.doc.weekly_schedule_slots).toEqual(doc.weekly_schedule_slots);
    expect(again.doc.limitations).toEqual(doc.limitations);
    expect(again.doc.coach_tasks).toEqual(doc.coach_tasks);

    // A row with a bad value is refused by name, the rest lands.
    const bad = { format: doc.format, version: doc.version, coach_tasks: [{ ...(doc.coach_tasks as object[])[0], id: 'task-bad', due_on: null, condition: null }] };
    expect(await (await post(fresh.accessToken, bad)).json()).toMatchObject({ errors: [{ section: 'coach_tasks', id: 'task-bad', reason: 'invalid_coach_task' }] });
  });
});
