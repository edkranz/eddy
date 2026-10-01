import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createPlannedWorkout } from '../src/plans/service';
import { loadOtherPlanned } from '../src/plans/other-planned';
import { api, authed, createTestUser, jsonBody } from './helpers';
import { setHealthSettings } from './health-helpers';

async function insertCustomExercise(userId: string, id: string, category: string, muscles: { muscle_id: string; role: string }[]) {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases,
       created_at, updated_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, '[]', '[]', ?, ?, '[]', '[]', ?, ?, 0)`,
  )
    .bind(id, userId, id, category, category === 'cardio' ? 'distance_duration' : 'weight_reps', JSON.stringify(muscles), now, now)
    .run();
}

async function insertPlanned(userId: string, p: { id: string; date: string; status?: string; variant_group?: string | null; doc: unknown; deleted_at?: string | null }) {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO planned_workouts (id, date, name, status, created_by, rationale, equipment_profile_id, variant_group, doc, engine_warnings,
       user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, ?, 'claude', 'test', NULL, ?, ?, '[]', ?, ?, ?, ?, 0)`,
  )
    .bind(p.id, p.date, p.id, p.status ?? 'planned', p.variant_group ?? null, JSON.stringify(p.doc), userId, now, now, p.deleted_at ?? null)
    .run();
}

const runDoc = (id: string, minutes: number) => ({ v: 1 as const, blocks: [{ kind: 'main' as const, items: [{ exercise_id: id, sets: [{ type: 'normal' as const, duration_s: minutes * 60 }] }] }] });
const heavyDoc = (id: string) => ({
  v: 1 as const,
  blocks: [{ kind: 'main' as const, items: [{ exercise_id: id, sets: Array.from({ length: 6 }, () => ({ type: 'normal' as const, reps_min: 5, rir_target: 2 })) }] }],
});
const inTwoDays = () => new Date(Date.now() + 2 * 86_400_000).toLocaleDateString('en-CA', { timeZone: 'Australia/Sydney' });

async function legAndRunUser() {
  const user = await createTestUser(env);
  await setHealthSettings(user.userId, { timezone: 'Australia/Sydney', preferred_training_time: '07:00' });
  await insertCustomExercise(user.userId, 'm6-squat', 'strength', [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'glutes', role: 'primary' }]);
  await insertCustomExercise(user.userId, 'm6-running', 'cardio', [{ muscle_id: 'quads', role: 'primary' }, { muscle_id: 'calves', role: 'primary' }]);
  return user;
}

describe('loadOtherPlanned', () => {
  it('returns live planned sessions within ±1 day, excluding the same plan, other variants and finished plans', async () => {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { timezone: 'Australia/Sydney', preferred_training_time: '07:00' });
    const doc = runDoc('x', 10);
    await insertPlanned(userId, { id: 'same-day', date: '2026-10-01', doc });
    await insertPlanned(userId, { id: 'next-day', date: '2026-10-02', doc });
    await insertPlanned(userId, { id: 'two-days', date: '2026-10-03', doc });
    await insertPlanned(userId, { id: 'deleted', date: '2026-10-01', doc, deleted_at: '2026-09-30T00:00:00.000Z' });
    await insertPlanned(userId, { id: 'done', date: '2026-10-01', status: 'done', doc });
    await insertPlanned(userId, { id: 'variant', date: '2026-10-01', variant_group: 'vg1', doc });
    await insertPlanned(userId, { id: 'self', date: '2026-10-01', variant_group: 'vg1', doc });
    const refs = await loadOtherPlanned(env.DB, userId, '2026-10-01', { excludeId: 'self', variantGroup: 'vg1' });
    expect(refs.map((r) => r.id).sort()).toEqual(['next-day', 'same-day']);
    expect(new Date(refs.find((r) => r.id === 'same-day')!.at).toISOString()).toBe('2026-09-30T21:00:00.000Z');
    expect(refs[0]!.doc).toEqual(doc);
  });

  it('skips days before today and never places a session before now', async () => {
    const { userId } = await createTestUser(env);
    await setHealthSettings(userId, { timezone: 'Australia/Sydney', preferred_training_time: '07:00' });
    const doc = runDoc('x', 10);
    await insertPlanned(userId, { id: 'yesterday', date: '2026-09-30', doc });
    await insertPlanned(userId, { id: 'today', date: '2026-10-01', doc });
    const now = Date.parse('2026-10-01T03:00:00.000Z'); // 13:00 in Sydney, after the 07:00 slot
    const refs = await loadOtherPlanned(env.DB, userId, '2026-10-01', { excludeId: null, variantGroup: null, now });
    expect(refs.map((r) => r.id)).toEqual(['today']);
    expect(refs[0]!.at).toBe(now);
  });
});

describe('POST /v1/plans/validate interference', () => {
  it('warns when a heavy leg plan shares its date with a planned 70 min run', async () => {
    const { userId, accessToken } = await legAndRunUser();
    const date = inTwoDays();
    await insertPlanned(userId, { id: 'run-plan', date, doc: runDoc('m6-running', 70) });

    const res = await authed(api, accessToken)('/v1/plans/validate', jsonBody({ date, doc: heavyDoc('m6-squat') }));
    expect(res.status).toBe(200);
    const body = (await res.json()) as { warnings: { code: string; message: string }[] };
    const interference = body.warnings.filter((w) => w.code === 'interference');
    expect(interference).toHaveLength(1);
    expect(interference[0]!.message).toContain('run-plan');
  });

  it('does not compare a plan with its own alternatives (same variant_group)', async () => {
    const { userId } = await legAndRunUser();
    const date = inTwoDays();
    await insertPlanned(userId, { id: 'run-variant', date, variant_group: 'day-a', doc: runDoc('m6-running', 70) });
    const alt = await createPlannedWorkout(env.DB, userId, { date, name: 'Legs', doc: heavyDoc('m6-squat'), rationale: 'alt', variant_group: 'day-a' }, { createdBy: 'claude', now: Date.now() });
    expect(alt.warnings.filter((w) => w.code === 'interference')).toEqual([]);
    const separate = await createPlannedWorkout(env.DB, userId, { date, name: 'Legs', doc: heavyDoc('m6-squat'), rationale: 'extra' }, { createdBy: 'claude', now: Date.now() });
    expect(separate.warnings.filter((w) => w.code === 'interference')).toHaveLength(1);
  });
});
