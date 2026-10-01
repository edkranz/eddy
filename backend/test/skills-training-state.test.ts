import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { DAY as FDAY, T0, engineInput, goal, measurement, skill } from '../src/engine/__fixtures__/skills';
import { computeTrainingState } from '../src/engine/state';
import { TrainingState } from '../src/shared/training-state';
import { loadEngineSkillData } from '../src/skills/repo';
import { createTestUser } from './helpers';
import { DAY, authedGet, goalChange, sync, workoutChanges } from './skills-helpers';

describe('computeTrainingState.skills', () => {
  it('summarises each active goal in the TrainingState shape', () => {
    const splits = skill(
      'splits',
      [
        { id: 'splits-30', sort: 1, exerciseId: null, name: '30', requires: [],
          criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 30 } },
        { id: 'splits-15', sort: 2, exerciseId: null, name: '15', requires: ['splits-30'],
          criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 15 } },
      ],
      { kind: 'flexibility' },
    );
    const state = computeTrainingState(
      engineInput({
        skillGoals: [goal(splits, 'splits-15', { history: [['splits-15', T0 - 20 * FDAY]] })],
        skillMeasurements: [
          measurement('splits', 'hip_to_floor', 30, T0 - 21 * FDAY),
          measurement('splits', 'hip_to_floor', 18, T0 - FDAY),
        ],
      }),
    );
    expect(state.skills).toEqual([
      { skill_id: 'splits', current_step: 'splits-15', progress_pct: 80, ready_to_advance: false, stalled: false },
    ]);
    expect(() => TrainingState.parse(state)).not.toThrow();
  });
});

describe('loadEngineSkillData', () => {
  it('loads goals with their ladders and skips deleted goals and unknown skills', async () => {
    const { userId } = await createTestUser(env);
    const insert = (id: string, skillId: string, deletedAt: string | null) =>
      env.DB.prepare(
        `INSERT INTO user_skill_goals (id, skill_id, current_step_id, active, started_at, step_history, user_id, created_at, updated_at, deleted_at, server_seq)
         VALUES (?, ?, ?, 1, '2026-09-01T00:00:00.000Z', ?, ?, '2026-09-01T00:00:00.000Z', '2026-09-02T00:00:00.000Z', ?, 1)`,
      )
        .bind(id, skillId, `${skillId}-tuck`, JSON.stringify([{ step_id: `${skillId}-tuck`, at: '2026-09-01T00:00:00.000Z' }]), userId, deletedAt)
        .run();
    await insert('g-live', 'planche', null);
    await insert('g-deleted', 'front-lever', '2026-09-03T00:00:00.000Z');
    await insert('g-unknown', 'juggling', null);
    await env.DB.prepare(
      `INSERT INTO skill_measurements (id, skill_id, step_id, metric, value, unit, at, user_id, created_at, updated_at, deleted_at, server_seq)
       VALUES ('m-1', 'toe-touch', NULL, 'fingertip_to_floor', 12, 'cm', '2026-09-05T00:00:00.000Z', ?, '2026-09-05T00:00:00.000Z', '2026-09-05T00:00:00.000Z', NULL, 1)`,
    )
      .bind(userId)
      .run();

    const data = await loadEngineSkillData(env.DB, userId);
    expect(data.skillGoals.map((g) => g.id)).toEqual(['g-live']);
    const planche = data.skillGoals[0]!;
    expect(planche.skill.steps.map((s) => s.id).slice(0, 2)).toEqual(['planche-lean', 'planche-frog-stand']);
    expect(planche.skill.steps[0]!.requires).toEqual(['dips-bar-dip']);
    expect(planche.skill.straightArm).toBe(true);
    expect(planche.stepHistory).toEqual([{ stepId: 'planche-tuck', at: Date.parse('2026-09-01T00:00:00.000Z') }]);
    expect(data.skillMeasurements).toEqual([
      { id: 'm-1', skillId: 'toe-touch', stepId: null, metric: 'fingertip_to_floor', value: 12, unit: 'cm', at: Date.parse('2026-09-05T00:00:00.000Z') },
    ]);
  });
});

describe('GET /v1/training-state skills', () => {
  it('reports progress on the planche tuck from synced workouts', async () => {
    const { accessToken } = await createTestUser(env);
    const now = Date.now();
    await sync(accessToken, [
      goalChange({ skill_id: 'planche', current_step_id: 'planche-tuck', started_at: now - 30 * DAY, history: [['planche-tuck', now - 30 * DAY]] }),
      ...workoutChanges({ at: now - 2 * DAY, exercise_id: 'tuck-planche', sets: [{ hold_s: 11 }, { hold_s: 11 }, { hold_s: 11 }] }),
    ]);
    const res = await authedGet(accessToken, '/v1/training-state');
    expect(res.status).toBe(200);
    const body = (await res.json()) as { skills: unknown[] };
    expect(body.skills).toEqual([
      { skill_id: 'planche', current_step: 'planche-tuck', progress_pct: 73, ready_to_advance: false, stalled: false },
    ]);
  });
});
