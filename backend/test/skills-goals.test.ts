import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { setSkillGoals } from '../src/skills/goals';
import { loadSkillGoalRows } from '../src/skills/repo';
import { createTestUser } from './helpers';
import { sync, workoutChanges } from './skills-helpers';

const T = Date.parse('2026-10-01T00:00:00.000Z');
const DAY = 86_400_000;

describe('setSkillGoals', () => {
  it('creates a goal at the first step when no step is given', async () => {
    const { userId } = await createTestUser(env);
    const r = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche' }], T);
    expect(r.warnings).toEqual([]);
    expect(r.goals).toEqual([
      {
        id: expect.any(String),
        skill_id: 'planche',
        current_step_id: 'planche-lean',
        active: true,
        started_at: '2026-10-01T00:00:00.000Z',
        step_history: [{ step_id: 'planche-lean', at: '2026-10-01T00:00:00.000Z' }],
      },
    ]);
    const row = await env.DB.prepare('SELECT user_id, server_seq, updated_at, deleted_at FROM user_skill_goals WHERE id = ?')
      .bind(r.goals[0]!.id)
      .first<{ user_id: string; server_seq: number; updated_at: string; deleted_at: string | null }>();
    expect(row?.user_id).toBe(userId);
    expect(row?.server_seq).toBeGreaterThan(0);
    // M4's writeSyncedRow stamps updated_at with the wall clock, so the app's last-writer-wins sees a fresh edit.
    expect(Date.parse(row?.updated_at ?? '')).toBeGreaterThan(T);
    expect(row?.deleted_at).toBeNull();
  });

  it('starts a new goal past what the history already shows (dumbbell Bulgarian split squats count)', async () => {
    const { userId, accessToken } = await createTestUser(env);
    const now = Date.now();
    const res = await sync(accessToken, workoutChanges({ at: now - 3 * DAY, exercise_id: 'dumbbell-bulgarian-split-squat',
      sets: [{ reps: 8, added_kg: 10 }, { reps: 8, added_kg: 10 }, { reps: 8, added_kg: 10 }] }));
    expect(res.rejected).toEqual([]);
    const r = await setSkillGoals(env.DB, userId, [{ skill_id: 'pistol-shrimp' }], now);
    expect(r.goals[0]).toMatchObject({ current_step_id: 'pistol-shrimp-box-pistol' });
    expect(r.goals[0]!.step_history).toEqual([{ step_id: 'pistol-shrimp-box-pistol', at: new Date(now).toISOString() }]);
    // An explicit step still wins.
    const pinned = await setSkillGoals(env.DB, userId, [{ skill_id: 'pistol-shrimp', current_step_id: 'pistol-shrimp-squat' }], now);
    expect(pinned.goals[0]!.current_step_id).toBe('pistol-shrimp-squat');
  });

  it('updates the existing goal instead of duplicating', async () => {
    const { userId } = await createTestUser(env);
    const first = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche' }], T);
    const second = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-frog-stand' }], T + DAY);
    expect(second.goals[0]!.id).toBe(first.goals[0]!.id);
    expect(second.goals[0]!.started_at).toBe(first.goals[0]!.started_at);
    expect(second.goals[0]!.step_history.map((h) => h.step_id)).toEqual(['planche-lean', 'planche-frog-stand']);
    expect(await loadSkillGoalRows(env.DB, userId)).toHaveLength(1);
  });

  it('warns when moving two or more steps at once', async () => {
    const { userId } = await createTestUser(env);
    await setSkillGoals(env.DB, userId, [{ skill_id: 'planche' }], T - 30 * DAY);
    const r = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-straight-arm-frog' }], T);
    expect(r.warnings).toEqual([{ code: 'skill_step_jump', message: expect.stringContaining('moved 2 steps ahead') }]);
    expect(r.goals[0]!.current_step_id).toBe('planche-straight-arm-frog');
  });

  it('warns on a second advance within 14 days', async () => {
    const { userId } = await createTestUser(env);
    await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-tuck' }], T - 10 * DAY);
    const once = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-advanced-tuck' }], T - 5 * DAY);
    expect(once.warnings).toEqual([]);
    const twice = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-straddle' }], T);
    expect(twice.warnings).toHaveLength(1);
    expect(twice.warnings[0]!.message).toContain('second step advance within 14 days');
    expect(twice.warnings[0]!.message).toContain('Straight-arm tendons adapt slowly');
  });

  it('does not warn when regressing', async () => {
    const { userId } = await createTestUser(env);
    await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-tuck' }], T - DAY);
    const r = await setSkillGoals(env.DB, userId, [{ skill_id: 'planche', current_step_id: 'planche-lean' }], T);
    expect(r.warnings).toEqual([]);
  });

  it('pauses a goal without changing its step', async () => {
    const { userId } = await createTestUser(env);
    await setSkillGoals(env.DB, userId, [{ skill_id: 'toe-touch' }], T - DAY);
    const r = await setSkillGoals(env.DB, userId, [{ skill_id: 'toe-touch', active: false }], T);
    expect(r.goals[0]!).toMatchObject({ active: false, current_step_id: 'toe-touch-20cm' });
    expect(r.goals[0]!.step_history).toHaveLength(1);
  });

  it('rejects unknown skills with suggestions', async () => {
    const { userId } = await createTestUser(env);
    await expect(setSkillGoals(env.DB, userId, [{ skill_id: 'plance' }], T)).rejects.toMatchObject({
      status: 404,
      code: 'not_found',
      message: "skill 'plance' not found",
      details: { suggestions: expect.arrayContaining(['planche']) },
    });
  });

  it('rejects a foreign step and duplicate skills without writing anything', async () => {
    const { userId } = await createTestUser(env);
    await expect(
      setSkillGoals(env.DB, userId, [{ skill_id: 'toe-touch' }, { skill_id: 'planche', current_step_id: 'front-lever-tuck' }], T),
    ).rejects.toMatchObject({ status: 400, message: "step 'front-lever-tuck' is not part of skill 'planche'" });
    await expect(setSkillGoals(env.DB, userId, [{ skill_id: 'planche' }, { skill_id: 'planche' }], T)).rejects.toMatchObject({
      status: 400,
      message: "skill 'planche' appears more than once",
    });
    expect(await loadSkillGoalRows(env.DB, userId)).toEqual([]);
  });
});
