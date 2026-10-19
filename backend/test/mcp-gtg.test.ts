import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { syncRows, wireGtgSet } from './gtg-helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

interface Program { id: string; reps_per_set: number; active: boolean; max_tested_at: string | null; [k: string]: unknown }

describe('GTG MCP tools', () => {
  it('lists the three tools', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const { tools } = await client.listTools();
    const names = tools.map((t) => t.name);
    for (const n of ['create_gtg_program', 'get_gtg_summary', 'update_gtg_program']) expect(names).toContain(n);
    expect(tools.find((t) => t.name === 'get_gtg_summary')?.annotations?.readOnlyHint).toBe(true);
    await client.close();
  });

  it('creates a program, deriving reps from current_max and applying defaults', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const res = await callJson<{ program: Program; note: string }>(client, 'create_gtg_program', { exercise_id: 'pullups', current_max: 11 });
    expect(res.program).toMatchObject({
      exercise_id: 'pullups', reps_per_set: 6, window_start: '09:00', window_end: '17:00',
      interval_min: 60, weekdays: [1, 2, 3, 4, 5], active: true, current_max: 11,
    });
    const row = await env.DB.prepare('SELECT server_seq, active, user_id FROM gtg_programs WHERE id = ?1')
      .bind(res.program.id).first<{ server_seq: number; active: number; user_id: string }>();
    expect(row?.server_seq).toBeGreaterThan(0);
    expect(row?.active).toBe(1);
    expect(row?.user_id).toBe(userId);
    await client.close();
  });

  it('rejects unknown exercises with suggestions, midnight-crossing windows and missing reps', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    expect(await callError(client, 'create_gtg_program', { exercise_id: 'pulups', reps_per_set: 5 })).toContain("'pullups'");
    expect(await callError(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5, window_start: '22:00', window_end: '01:00' }))
      .toContain('cross midnight');
    expect(await callError(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '09:00' }))
      .toContain('cross midnight');
    expect(await callError(client, 'create_gtg_program', { exercise_id: 'pullups' })).toContain('current_max');
    await client.close();
  });

  it('updates max without changing reps until confirmed, then updates reps; another user cannot see it', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const created = await callJson<{ program: Program }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5 });
    const id = created.program.id;
    const maxed = await callJson<{ program: Program; suggested_reps_per_set: number }>(client, 'update_gtg_program', { program_id: id, current_max: 14 });
    expect(maxed.suggested_reps_per_set).toBe(7);
    expect(maxed.program.reps_per_set).toBe(5);
    expect(maxed.program.max_tested_at).not.toBeNull();
    const confirmed = await callJson<{ program: Program }>(client, 'update_gtg_program', { program_id: id, reps_per_set: 7, active: false });
    expect(confirmed.program).toMatchObject({ reps_per_set: 7, active: false });
    expect(await callError(client, 'update_gtg_program', { program_id: id, window_start: '18:00' })).toContain('cross midnight');
    expect(await callError(client, 'update_gtg_program', { program_id: '01928f3e-0000-7000-8000-000000000000', active: true }))
      .toContain('get_gtg_summary');
    await client.close();

    const other = await createTestUser(env);
    const otherClient = await connectDirect(other.userId);
    expect(await callError(otherClient, 'update_gtg_program', { program_id: id, active: true })).toContain('not found');
    await otherClient.close();
  });

  it('deletes a program with a tombstone', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const created = await callJson<{ program: Program }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5 });
    await callJson(client, 'update_gtg_program', { program_id: created.program.id, deleted: true });
    const summary = await callJson<{ programs: unknown[] }>(client, 'get_gtg_summary', {});
    expect(summary.programs).toEqual([]);
    const row = await env.DB.prepare('SELECT deleted_at FROM gtg_programs WHERE id = ?1').bind(created.program.id).first<{ deleted_at: string | null }>();
    expect(row?.deleted_at).not.toBeNull();
    await client.close();
  });

  it("summarises today's sets and workout max tests", async () => {
    const { userId, accessToken } = await createTestUser(env);
    const client = await connectDirect(userId);
    const created = await callJson<{ program: Program }>(client, 'create_gtg_program', { exercise_id: 'pullups', reps_per_set: 5, weekdays: [1, 2, 3, 4, 5, 6, 7] });
    const programId = created.program.id;
    const at = new Date(Date.now() - 1000).toISOString();
    const workoutId = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c9a01';
    const wexId = '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c9a02';
    const common = { created_at: at, updated_at: at, deleted_at: null };
    const sync = await syncRows(accessToken, [
      { table: 'gtg_sets', row: wireGtgSet({ program_id: programId, at, ...common }) },
      { table: 'workouts', row: { id: workoutId, name: 'Max test', started_at: at, ended_at: at, routine_id: null,
        planned_workout_id: null, equipment_profile_id: null, source: 'app', notes: null, external_ref: null, ...common } },
      { table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: 'pullups', sort: 0, superset: null, notes: null, ...common } },
      { table: 'sets', row: { id: '01928f3e-5c1a-7b2c-8d3e-4f5a6b7c9a03', workout_exercise_id: wexId, sort: 0, type: 'failure',
        side: null, weight_kg: null, added_kg: null, assist_kg: null, reps: 12, hold_s: null, duration_s: null,
        distance_m: null, rir: 0, rir_estimated: false, completed_at: at, is_max_test: true, ...common } },
    ]);
    expect(sync.rejected).toEqual([]);
    const summary = await callJson<{ programs: Record<string, unknown>[] }>(client, 'get_gtg_summary', {});
    const p = summary.programs[0]!;
    expect(p.exercise_name).toBeTruthy();
    expect(p.today).toMatchObject({ sets: 1, reps: 5 });
    expect(p.days).toHaveLength(7);
    expect(p.latest_max_test).toMatchObject({ reps: 12, source: 'workout' });
    expect(p.suggested_reps_per_set).toBe(6);
    await client.close();
  });

  it('create/update take max_test_interval_days (7..60, default 14); the summary shows it and max_test_due', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const created = await callJson<{ program: { id: string; max_test_interval_days: number } }>(client, 'create_gtg_program',
      { exercise_id: 'pullups', reps_per_set: 5 });
    expect(created.program.max_test_interval_days).toBe(14);
    const updated = await callJson<{ program: { max_test_interval_days: number } }>(client, 'update_gtg_program',
      { program_id: created.program.id, max_test_interval_days: 30 });
    expect(updated.program.max_test_interval_days).toBe(30);
    expect(await callError(client, 'update_gtg_program', { program_id: created.program.id, max_test_interval_days: 6 })).toMatch(/max_test_interval_days/);
    expect(await callError(client, 'update_gtg_program', { program_id: created.program.id, max_test_interval_days: 61 })).toMatch(/max_test_interval_days/);
    const summary = await callJson<{ programs: Record<string, unknown>[] }>(client, 'get_gtg_summary', {});
    expect(summary.programs[0]).toMatchObject({ max_test_interval_days: 30, max_test_due: true });
    await client.close();
  });
});
