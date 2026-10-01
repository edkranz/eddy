import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { FLEX_SKILL_MUSCLES } from '../src/engine/stretch';
import { createTestUser } from './helpers';
import { activateFlexGoal, flexSkillCovering, flexSkillMuscles, insertSession } from './fixtures/sessions';
import { authedGet } from './skills-helpers';

type Muscle = { id: string; stretch_min_7d?: number };

async function trainingState(accessToken: string): Promise<{ muscles: Muscle[] }> {
  const res = await authedGet(accessToken, '/v1/training-state');
  expect(res.status).toBe(200);
  return res.json();
}

describe('GET /v1/training-state stretch_min_7d', () => {
  it('every seeded flexibility skill resolves to at least one muscle and has a curated entry', async () => {
    const skills = await env.DB.prepare("SELECT id FROM skills WHERE kind = 'flexibility'").all<{ id: string }>();
    expect(skills.results.length).toBeGreaterThan(0);
    const empty: string[] = [];
    for (const s of skills.results) if ((await flexSkillMuscles(env.DB, s.id)).length === 0) empty.push(s.id);
    expect(empty).toEqual([]);
    expect(skills.results.map((s) => s.id).filter((id) => !FLEX_SKILL_MUSCLES[id])).toEqual([]);
  });

  it('reports stretch minutes only for muscles of active flexibility goals', async () => {
    const { accessToken } = await createTestUser(env);
    const skillId = await flexSkillCovering(env.DB, 'hamstrings');
    const goalMuscles = await flexSkillMuscles(env.DB, skillId);
    await activateFlexGoal(env.DB, accessToken, skillId);
    await insertSession(accessToken, {
      at: Date.now() - 3_600_000,
      exercises: [{ exerciseId: 'half-split-stretch', sets: [{ side: 'left', hold_s: 60 }, { side: 'right', hold_s: 60 }] }],
    });

    const state = await trainingState(accessToken);
    expect(state.muscles.find((m) => m.id === 'hamstrings')!.stretch_min_7d).toBe(2);
    for (const m of state.muscles) {
      if (goalMuscles.includes(m.id)) expect(typeof m.stretch_min_7d, m.id).toBe('number');
      else expect(m, m.id).not.toHaveProperty('stretch_min_7d');
    }
  });

  it('resolves step exercises the user never logged (their muscles come from D1)', async () => {
    const { accessToken } = await createTestUser(env);
    await activateFlexGoal(env.DB, accessToken, 'deep-squat');
    const state = await trainingState(accessToken);
    const withDose = state.muscles.filter((m) => 'stretch_min_7d' in m).map((m) => m.id).sort();
    expect(withDose).toEqual(await flexSkillMuscles(env.DB, 'deep-squat'));
    expect(state.muscles.find((m) => m.id === 'calves')!.stretch_min_7d).toBe(0);
  });

  it('omits stretch_min_7d everywhere when the user has no active flexibility goal', async () => {
    const { accessToken } = await createTestUser(env);
    await insertSession(accessToken, {
      at: Date.now() - 3_600_000,
      exercises: [{ exerciseId: 'pigeon-stretch', sets: [{ side: 'left', hold_s: 45 }, { side: 'right', hold_s: 45 }] }],
    });
    const state = await trainingState(accessToken);
    expect(state.muscles.some((m) => 'stretch_min_7d' in m)).toBe(false);
  });
});
