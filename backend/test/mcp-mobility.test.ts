import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { activateFlexGoal, flexSkillCovering, insertSession } from './fixtures/sessions';
import { callJson, connectDirect } from './mcp-harness';
import { setUserSettings } from './m4-fixtures';

type Created = { planned_workout: { id: string }; warnings: { code: string; muscle_id?: string }[] };

const GUIDED_DOC = {
  v: 1,
  guided: true,
  blocks: [
    { kind: 'warmup', items: [{ exercise_id: 'leg-swings-front-to-back', rest_s: 8, sets: [{ type: 'normal', reps_min: 10, reps_max: 10, duration_s: 30 }] }] },
    { kind: 'main', items: [{ exercise_id: 'half-split-stretch', sets: [{ type: 'normal', hold_s: 45 }, { type: 'normal', hold_s: 45 }] }] },
    { kind: 'cooldown', items: [{ exercise_id: 'supine-figure-four-stretch', sets: [{ type: 'normal', hold_s: 45 }] }] },
  ],
};

const isoDate = (offsetDays: number) => new Date(Date.now() + offsetDays * 86_400_000).toISOString().slice(0, 10);

async function setup() {
  const u = await createTestUser(env);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime: '07:00' });
  return { ...u, client: await connectDirect(u.userId) };
}

describe('MCP mobility support', () => {
  it('create_routine stores a guided doc with warmup/main/cooldown blocks verbatim', async () => {
    const { userId, client } = await setup();
    await callJson(client, 'create_routine', { name: 'Splits prep', doc: GUIDED_DOC });
    const row = await env.DB.prepare('SELECT doc FROM routines WHERE user_id = ?1 AND name = ?2').bind(userId, 'Splits prep').first<{ doc: string }>();
    expect(JSON.parse(row!.doc)).toEqual(GUIDED_DOC);
    await client.close();
  });

  it('create_routine and create_planned_workout keep a routine-level default rest', async () => {
    const { userId, client } = await setup();
    const { guided: _guided, ...rest } = GUIDED_DOC;
    const doc = { ...rest, rest_s: 20 };
    await callJson(client, 'create_routine', { name: 'Hips', doc });
    const routine = await env.DB.prepare('SELECT doc FROM routines WHERE user_id = ?1 AND name = ?2').bind(userId, 'Hips').first<{ doc: string }>();
    expect(JSON.parse(routine!.doc)).toEqual(doc);
    await callJson(client, 'create_planned_workout', { date: isoDate(1), name: 'Hips', rationale: 'Hip stretch dose is low.', doc });
    const plan = await env.DB.prepare('SELECT doc FROM planned_workouts WHERE user_id = ?1 AND name = ?2').bind(userId, 'Hips').first<{ doc: string }>();
    expect(JSON.parse(plan!.doc).rest_s).toBe(20);
    await client.close();
  });

  it('create_planned_workout accepts a guided doc and stores it', async () => {
    const { userId, client } = await setup();
    await callJson(client, 'create_planned_workout', {
      date: isoDate(1), name: 'Evening mobility', rationale: 'Hamstring stretch dose is under 10 min this week.', doc: GUIDED_DOC,
    });
    const row = await env.DB.prepare('SELECT doc FROM planned_workouts WHERE user_id = ?1 AND name = ?2').bind(userId, 'Evening mobility').first<{ doc: string }>();
    expect(JSON.parse(row!.doc).guided).toBe(true);
    await client.close();
  });

  it('stretching a fatigued muscle raises no under_recovered warning, but loading it does', async () => {
    const { accessToken, client } = await setup();
    await insertSession(accessToken, {
      at: Date.now() - 3_600_000,
      exercises: [{ exerciseId: 'romanian-deadlift', sets: Array.from({ length: 10 }, () => ({ weight_kg: 100, reps: 8, rir: 0, type: 'failure' as const })) }],
    });
    const date = isoDate(0);
    const stretchDoc = { v: 1, guided: true, blocks: [{ kind: 'cooldown', items: [{ exercise_id: 'half-split-stretch', sets: [{ type: 'normal', hold_s: 60 }] }] }] };
    const liftDoc = { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'romanian-deadlift', sets: [{ type: 'normal', reps_min: 8, reps_max: 8, weight_kg: 100 }] }] }] };
    const lift = await callJson<Created>(client, 'create_planned_workout', { date, name: 'Lift again', rationale: 'r', doc: liftDoc });
    const stretch = await callJson<Created>(client, 'create_planned_workout', { date, name: 'Stretch only', rationale: 'r', doc: stretchDoc });
    expect(lift.warnings.some((w) => w.code === 'under_recovered' && w.muscle_id === 'hamstrings')).toBe(true);
    expect(stretch.warnings.filter((w) => w.code === 'under_recovered')).toEqual([]);
    await client.close();
  });

  it('get_training_state includes stretch_min_7d for flexibility-goal muscles', async () => {
    const { accessToken, client } = await setup();
    await activateFlexGoal(env.DB, accessToken, await flexSkillCovering(env.DB, 'hamstrings'));
    await insertSession(accessToken, {
      at: Date.now() - 3_600_000,
      exercises: [{ exerciseId: 'half-split-stretch', sets: [{ side: 'left', hold_s: 90 }, { side: 'right', hold_s: 90 }] }],
    });
    const state = await callJson<{ muscles: { id: string; stretch_min_7d?: number }[] }>(client, 'get_training_state');
    expect(state.muscles.find((m) => m.id === 'hamstrings')!.stretch_min_7d).toBe(3);
    await client.close();
  });

  it('search_exercises finds the curated stretches by category', async () => {
    const { client } = await setup();
    const res = await callJson(client, 'search_exercises', { q: 'pigeon', category: 'stretch' });
    expect(JSON.stringify(res)).toContain('pigeon-stretch');
    await client.close();
  });

  it('server instructions explain the stretch dose and timed mobility sets, and retire guided', async () => {
    const { client } = await setup();
    const instructions = client.getInstructions() ?? '';
    expect(instructions).toContain('stretch_min_7d');
    expect(instructions).toContain('hold timer');
    expect(instructions).not.toContain('guided: true');
    expect(instructions).toContain('guided: it is deprecated and ignored');
    await client.close();
  });
});
