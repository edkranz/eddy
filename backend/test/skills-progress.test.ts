import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { HOLD15, engineInput, linearSkill } from '../src/engine/__fixtures__/skills';
import { SkillProgress } from '../src/shared/skills';
import { buildSkillProgress } from '../src/skills/service';
import { suggestIds } from '../src/skills/suggest';
import { createTestUser } from './helpers';
import { DAY, authedGet, goalChange, measurementChange, sync, workoutChanges } from './skills-helpers';

describe('suggestIds', () => {
  const items = [
    { id: 'planche', name: 'Planche' },
    { id: 'front-lever', name: 'Front lever' },
    { id: 'pancake', name: 'Pancake' },
  ];
  // Reuses M1's trigram ranking (lib/fuzzy.ts rankByName) on the id and the name.
  it('ranks by similarity to the id and the name', () => {
    expect(suggestIds('plance', items)[0]).toBe('planche');
    expect(suggestIds('Front Lever', items)[0]).toBe('front-lever');
    expect(suggestIds('x', items, 2)).toHaveLength(2);
  });
});

describe('buildSkillProgress', () => {
  it('marks root steps as next when there is no goal', () => {
    const p = buildSkillProgress(linearSkill('lever', 3, HOLD15), null, engineInput());
    expect(p.goal).toBeNull();
    expect(p.next_step_id).toBe('lever-s1');
    expect(p.steps.map((s) => s.status)).toEqual(['next', 'locked', 'locked']);
    expect(p.steps[0]!.criterion_label).toBe('3 × 15 s');
    expect(() => SkillProgress.parse(p)).not.toThrow();
  });
});

describe('GET /v1/skills/:id/progress', () => {
  it('shows ready to advance on the planche ladder', async () => {
    const { accessToken } = await createTestUser(env);
    const now = Date.now();
    await sync(accessToken, [
      goalChange({
        skill_id: 'planche',
        current_step_id: 'planche-tuck',
        started_at: now - 30 * DAY,
        history: [['planche-lean', now - 30 * DAY], ['planche-tuck', now - 20 * DAY]],
      }),
      ...workoutChanges({ at: now - 3 * DAY, exercise_id: 'tuck-planche', sets: [{ hold_s: 15 }, { hold_s: 16 }, { hold_s: 15 }] }),
      ...workoutChanges({ at: now - DAY, exercise_id: 'tuck-planche', sets: [{ hold_s: 15 }, { hold_s: 15 }, { hold_s: 15 }] }),
    ]);

    const res = await authedGet(accessToken, '/v1/skills/planche/progress');
    expect(res.status).toBe(200);
    const body = SkillProgress.parse(await res.json());
    expect(body).toMatchObject({
      current_step_id: 'planche-tuck',
      next_step_id: 'planche-advanced-tuck',
      progress_pct: 100,
      ready_to_advance: true,
      stalled: false,
      advances_14d: 0,
    });
    expect(body.skill).toMatchObject({ id: 'planche', straight_arm: true });
    expect(body.best_recent?.summary).toBe('3 × 15 s of 3 × 15 s');
    expect(body.history).toHaveLength(2);
    const status = Object.fromEntries(body.steps.map((s) => [s.id, s.status]));
    expect(status).toMatchObject({
      'planche-lean': 'done',
      'planche-straight-arm-frog': 'done',
      'planche-tuck': 'current',
      'planche-advanced-tuck': 'next',
      'planche-full': 'locked',
    });
    expect(body.goal?.step_history.map((h) => h.step_id)).toEqual(['planche-lean', 'planche-tuck']);
  });

  it('returns the ladder for a skill without a goal', async () => {
    const { accessToken } = await createTestUser(env);
    const body = SkillProgress.parse(await (await authedGet(accessToken, '/v1/skills/front-splits-left/progress')).json());
    expect(body).toMatchObject({ goal: null, current_step_id: null, next_step_id: 'front-splits-left-30cm', progress_pct: 0 });
    expect(body.steps[0]).toMatchObject({ status: 'next', criterion_label: 'hip to floor ≤ 30 cm' });
  });

  it('includes flexibility measurements and scores them', async () => {
    const { accessToken } = await createTestUser(env);
    const now = Date.now();
    await sync(accessToken, [
      goalChange({ skill_id: 'toe-touch', current_step_id: 'toe-touch-10cm', started_at: now - 30 * DAY, history: [['toe-touch-10cm', now - 20 * DAY]] }),
      measurementChange({ skill_id: 'toe-touch', metric: 'fingertip_to_floor', value: 20, unit: 'cm', at: now - 25 * DAY }),
      measurementChange({ skill_id: 'toe-touch', metric: 'fingertip_to_floor', value: 15, unit: 'cm', at: now - 2 * DAY }),
    ]);
    const body = SkillProgress.parse(await (await authedGet(accessToken, '/v1/skills/toe-touch/progress')).json());
    expect(body.measurements.map((m) => m.value)).toEqual([20, 15]);
    expect(body.progress_pct).toBe(50);
    expect(body.best_recent?.summary).toBe('15 cm (target ≤ 10 cm)');
  });

  it('returns 404 with suggestions for unknown skills', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await authedGet(accessToken, '/v1/skills/plance/progress');
    expect(res.status).toBe(404);
    const body = (await res.json()) as { error: { code: string; message: string; details: { suggestions: string[] } } };
    expect(body.error.code).toBe('not_found');
    expect(body.error.message).toBe("skill 'plance' not found");
    expect(body.error.details.suggestions[0]).toBe('planche');
  });

  it('requires authentication', async () => {
    const res = await authedGet('not-a-token', '/v1/skills/planche/progress');
    expect(res.status).toBe(401);
  });
});
