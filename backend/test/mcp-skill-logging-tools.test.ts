import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { seedTestExercises } from './m4-fixtures';

async function setup() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  return { ...u, ex, client: await connectDirect(u.userId) };
}

type Logged = { measurement: { id: string; skill_id: string; step_id: string | null; metric: string; value: number; unit: string }; progress: { current_step_id: string; ready_to_advance: boolean } };

describe('log_skill_measurement', () => {
  it("defaults metric, unit and step from the goal's current step", async () => {
    const { client, userId } = await setup();
    await callJson(client, 'set_skill_goals', { goals: [{ skill_id: 'ankle-dorsiflexion' }] });
    const res = await callJson<Logged>(client, 'log_skill_measurement', { skill_id: 'ankle-dorsiflexion', value: 7 });
    expect(res.measurement).toMatchObject({ skill_id: 'ankle-dorsiflexion', step_id: 'ankle-dorsiflexion-6cm', metric: 'knee_to_wall', unit: 'cm', value: 7 });
    expect(res.progress.current_step_id).toBe('ankle-dorsiflexion-6cm');
    const row = await env.DB.prepare('SELECT user_id, server_seq FROM skill_measurements WHERE id = ?').bind(res.measurement.id).first<{ user_id: string; server_seq: number }>();
    expect(row?.user_id).toBe(userId);
    expect(row!.server_seq).toBeGreaterThan(0);
    const progress = await callJson<{ measurements: { id: string }[] }>(client, 'get_skill_progress', { skill_id: 'ankle-dorsiflexion' });
    expect(progress.measurements.map((m) => m.id)).toContain(res.measurement.id);
  });

  it('explains unknown skills, metrics, units and strength skills', async () => {
    const { client } = await setup();
    expect(await callError(client, 'log_skill_measurement', { skill_id: 'ankle-dorsiflexon', value: 7 })).toMatch(/did you mean 'ankle-dorsiflexion'/);
    expect(await callError(client, 'log_skill_measurement', { skill_id: 'ankle-dorsiflexion', value: 7, metric: 'hip_to_floor' })).toMatch(/measures 'knee_to_wall'/);
    expect(await callError(client, 'log_skill_measurement', { skill_id: 'ankle-dorsiflexion', value: 7, unit: 'deg' })).toMatch(/measured in cm, not deg/);
    expect(await callError(client, 'log_skill_measurement', { skill_id: 'front-lever', value: 7 })).toMatch(/no measurement steps/);
  });
});

describe('delete_skill_goal', () => {
  it('tombstones the goal and keeps measurements', async () => {
    const { client, userId } = await setup();
    await callJson(client, 'set_skill_goals', { goals: [{ skill_id: 'ankle-dorsiflexion' }, { skill_id: 'planche' }] });
    await callJson(client, 'log_skill_measurement', { skill_id: 'ankle-dorsiflexion', value: 7 });
    const res = await callJson<{ deleted: string[] }>(client, 'delete_skill_goal', { skill_id: 'ankle-dorsiflexion' });
    expect(res.deleted).toHaveLength(1);
    const goals = await callJson<{ goals: { skill: { id: string } }[] }>(client, 'get_skill_progress');
    expect(goals.goals.map((g) => g.skill.id)).toEqual(['planche']);
    const kept = await env.DB.prepare('SELECT COUNT(*) AS n FROM skill_measurements WHERE user_id = ? AND deleted_at IS NULL').bind(userId).first<{ n: number }>();
    expect(kept?.n).toBe(1);
    expect(await callError(client, 'delete_skill_goal', { skill_id: 'ankle-dorsiflexion' })).toMatch(/there is no goal for skill/);
  });
});

describe('log_gtg_set', () => {
  it('logs done and skipped sets by program or exercise', async () => {
    const { client, ex } = await setup();
    const { program } = await callJson<{ program: { id: string } }>(client, 'create_gtg_program', { exercise_id: ex.pushup, reps_per_set: 8 });
    const a = await callJson<{ set: { reps: number; status: string }; day: { sets: number; reps: number } }>(client, 'log_gtg_set', { program_id: program.id });
    expect(a.set).toMatchObject({ reps: 8, status: 'done' });
    const b = await callJson<{ set: { reps: number }; day: { sets: number; reps: number } }>(client, 'log_gtg_set', { exercise_id: ex.pushup, reps: 6 });
    expect(b.day).toMatchObject({ sets: 2, reps: 14 });
    const c = await callJson<{ set: { reps: number; status: string }; day: { sets: number } }>(client, 'log_gtg_set', { program_id: program.id, skipped: true });
    expect(c.set).toMatchObject({ reps: 0, status: 'skipped' });
    expect(c.day.sets).toBe(2);
    expect(await callError(client, 'log_gtg_set', { exercise_id: ex.squat })).toMatch(/no GTG program for/);
    expect(await callError(client, 'log_gtg_set', {})).toMatch(/pass program_id/);
  });
});

describe('skill and GTG logging isolation', () => {
  it("never touches another user's goals or programs", async () => {
    const a = await setup();
    const b = await setup();
    await callJson(a.client, 'set_skill_goals', { goals: [{ skill_id: 'planche' }] });
    const { program } = await callJson<{ program: { id: string } }>(a.client, 'create_gtg_program', { exercise_id: a.ex.pushup, reps_per_set: 8 });
    expect(await callError(b.client, 'delete_skill_goal', { skill_id: 'planche' })).toMatch(/there is no goal/);
    expect(await callError(b.client, 'log_gtg_set', { program_id: program.id })).toMatch(/not found/);
    const goals = await callJson<{ goals: unknown[] }>(a.client, 'get_skill_progress');
    expect(goals.goals).toHaveLength(1);
    const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM gtg_sets WHERE program_id = ?').bind(program.id).first<{ n: number }>();
    expect(n?.n).toBe(0);
  });
});
