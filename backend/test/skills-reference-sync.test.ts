import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { loadSkillReference } from '../src/skills/reference';
import { createTestUser } from './helpers';
import { authedGet, goalChange, measurementChange, sync } from './skills-helpers';

interface ReferenceBody {
  version: number;
  skills?: { id: string; kind: string; straight_arm: boolean }[];
  skill_steps?: { id: string; skill_id: string; sort: number; exercise_id: string | null; criterion: unknown }[];
  skill_step_prereqs?: { step_id: string; requires_step_id: string }[];
}

describe('GET /v1/reference skills', () => {
  it('includes skills, steps and prerequisites in a full download', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await authedGet(accessToken, '/v1/reference?since=0');
    expect(res.status).toBe(200);
    const body = (await res.json()) as ReferenceBody;
    expect(body.skills).toHaveLength(25);
    expect(body.skills?.find((s) => s.id === 'planche')).toMatchObject({ kind: 'strength', straight_arm: true });
    expect(body.skill_steps?.find((s) => s.id === 'planche-lean')).toMatchObject({
      skill_id: 'planche',
      sort: 1,
      exercise_id: 'planche-lean',
      criterion: { type: 'hold', sets: 3, target: 30 },
    });
    expect(body.skill_step_prereqs).toContainEqual({ step_id: 'planche-lean', requires_step_id: 'dips-bar-dip' });
  });

  it('returns only the version when the client is current', async () => {
    const { accessToken } = await createTestUser(env);
    const { version } = (await (await authedGet(accessToken, '/v1/reference?since=0')).json()) as ReferenceBody;
    const res = await authedGet(accessToken, `/v1/reference?since=${version}`);
    expect(await res.json()).toEqual({ version });
  });

  it('returns nothing newer than the given version', async () => {
    expect(await loadSkillReference(env.DB, 1_000_000)).toEqual({ skills: [], skill_steps: [], skill_step_prereqs: [] });
  });
});

describe('sync: user_skill_goals and skill_measurements', () => {
  it('round-trips a goal with JSON history and a boolean flag', async () => {
    const { accessToken } = await createTestUser(env);
    const at = Date.parse('2026-09-20T07:00:00.000Z');
    const goal = goalChange({ skill_id: 'planche', current_step_id: 'planche-tuck', started_at: at, history: [['planche-tuck', at]] });
    const m = measurementChange({ skill_id: 'toe-touch', metric: 'fingertip_to_floor', value: 12.5, unit: 'cm', at });
    const res = await sync(accessToken, [goal, m]);
    expect(res.rejected).toEqual([]);

    const pulledGoal = res.changes.find((c) => c.table === 'user_skill_goals' && c.row.id === goal.row.id)?.row;
    expect(pulledGoal).toMatchObject({
      skill_id: 'planche',
      current_step_id: 'planche-tuck',
      active: true,
      step_history: [{ step_id: 'planche-tuck', at: '2026-09-20T07:00:00.000Z' }],
    });
    const pulledMeasurement = res.changes.find((c) => c.table === 'skill_measurements' && c.row.id === m.row.id)?.row;
    expect(pulledMeasurement).toMatchObject({ metric: 'fingertip_to_floor', value: 12.5, unit: 'cm', step_id: null });

    const stored = await env.DB.prepare('SELECT active, step_history FROM user_skill_goals WHERE id = ?')
      .bind(goal.row.id)
      .first<{ active: number; step_history: string }>();
    expect(stored?.active).toBe(1);
    expect(JSON.parse(stored?.step_history ?? '[]')).toEqual([{ step_id: 'planche-tuck', at: '2026-09-20T07:00:00.000Z' }]);
  });
});
