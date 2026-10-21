import { equipmentMissingRule } from '../src/engine/validate-plan';
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { writeSyncedRow } from '../src/db/server-write';
import { validatePlanForUser } from '../src/plans/validation-service';
import { resolveEquipmentProfile } from '../src/profiles/service';
import { createTestUser } from './helpers';
import { apiFetch, insertEquipmentProfile, insertWorkout, planDoc, seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = Date.parse('2026-10-01T06:00:00.000Z');

async function user() {
  const u = await createTestUser(env);
  const ex = await seedTestExercises(u.userId);
  await setUserSettings(u.userId, { timezone: 'UTC', preferredTrainingTime: '07:00' });
  return { ...u, ex };
}

async function insertPlanned(userId: string, date: string, doc: unknown, extra: Record<string, unknown> = {}) {
  await writeSyncedRow(env.DB, userId, 'planned_workouts', {
    id: crypto.randomUUID(), date, name: 'Earlier', status: 'planned', created_by: 'claude', rationale: 'r',
    equipment_profile_id: null, variant_group: null, doc, engine_warnings: [], ...extra,
  });
}

const codes = (w: { code: string; muscle_id?: string }[]) => w.map((x) => `${x.code}:${x.muscle_id ?? ''}`);

describe('validatePlanForUser', () => {
  it('projects to the preferred training time and flags recent hard work', async () => {
    const { userId, ex } = await user();
    await insertWorkout(userId, { startedAt: '2026-10-01T04:00:00.000Z', exerciseId: ex.bench, sets: Array.from({ length: 6 }, () => ({ reps: 8, rir: 0 })) });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(r.at).toBe(Date.parse('2026-10-01T07:00:00.000Z'));
    expect(codes(r.warnings)).toContain('under_recovered:chest');
  });

  it('does not flag a muscle that has recovered', async () => {
    const { userId, ex } = await user();
    await insertWorkout(userId, { startedAt: '2026-09-20T06:00:00.000Z', exerciseId: ex.bench, sets: [{ reps: 8, rir: 3 }, { reps: 8, rir: 3 }] });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(r.warnings)).not.toContain('under_recovered:chest');
  });

  it('flags weekly volume over the max', async () => {
    const { userId, ex } = await user();
    for (const day of ['26', '27', '28', '29', '30']) {
      await insertWorkout(userId, { startedAt: `2026-09-${day}T06:00:00.000Z`, exerciseId: ex.bench, sets: Array.from({ length: 4 }, () => ({ reps: 8, rir: 2 })) });
    }
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 4), profile: null }, NOW);
    expect(codes(r.warnings)).toContain('over_weekly_max:chest');
  });

  it('flags equipment the profile lacks', async () => {
    const { userId, ex } = await user();
    const profileId = await insertEquipmentProfile(userId, { name: 'Home', equipment: ['dumbbell'] });
    const profile = await resolveEquipmentProfile(env.DB, userId, profileId);
    const doc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [
      { exercise_id: ex.bench, sets: [{ type: 'normal' as const, reps_max: 8 }] },
      { exercise_id: ex.pushup, sets: [{ type: 'normal' as const, reps_max: 15 }] },
    ] }] };
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc, profile }, NOW);
    const eq = r.warnings.filter((w) => w.code === 'equipment_missing');
    expect(eq).toHaveLength(1);
    expect(eq[0]!.exercise_id).toBe(ex.bench);
  });

  it('flags other when the profile lacks it', () => {
    const ctx = {
      profile: { name: 'Gym', equipment: ['barbell'] },
      plan: { doc: { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: 'x', sets: [{ type: 'normal' }] }] }] } },
      exercises: new Map([['x', { id: 'x', name: 'Odd Move', equipment: ['other'], equipmentAlternatives: [] }]]),
    } as unknown as Parameters<typeof equipmentMissingRule>[0];
    const w = equipmentMissingRule(ctx);
    expect(w).toHaveLength(1);
    expect(w[0]!.message).toBe('Gym has no other. Add it to the profile if the gym has one, or pick another exercise.');
  });

  async function seededEquipmentWarnings(profileEquipment: string[], exerciseId: string) {
    const { userId } = await user();
    const profileId = await insertEquipmentProfile(userId, { name: 'Gym', equipment: profileEquipment });
    const profile = await resolveEquipmentProfile(env.DB, userId, profileId);
    const doc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [{ exercise_id: exerciseId, sets: [{ type: 'normal' as const, reps_max: 10 }] }] }] };
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc, profile }, NOW);
    return r.warnings.filter((w) => w.code === 'equipment_missing');
  }

  it('warns for back extensions on a Gym without back_extension_bench or ghd', async () => {
    const eq = await seededEquipmentWarnings(['barbell', 'dumbbell', 'cable', 'machine', 'bench'], 'hyperextensions-back-extensions');
    expect(eq).toHaveLength(1);
    expect(eq[0]!.message).toContain('back_extension_bench (or ghd)');
    expect(eq[0]!.message).toBe('Gym has no back_extension_bench (or ghd). Add it to the profile if the gym has one, or pick another exercise.');
  });

  it('no warning when an alternative set is available', async () => {
    // Standing calf raise is a machine move; dumbbell + box is a listed alternative set.
    expect(await seededEquipmentWarnings(['dumbbell', 'box'], 'standing-calf-raises')).toEqual([]);
    expect(await seededEquipmentWarnings(['dumbbell'], 'standing-calf-raises')).toHaveLength(1);
  });

  it('does not require squat_rack for barbell squat or bench', async () => {
    expect(await seededEquipmentWarnings(['barbell', 'bench'], 'barbell-bench-press-medium-grip')).toEqual([]);
    expect(await seededEquipmentWarnings(['barbell'], 'barbell-full-squat')).toEqual([]);
  });

  it('includes earlier planned sessions, but not skipped ones', async () => {
    const { userId, ex } = await user();
    const before = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(before.warnings)).not.toContain('under_recovered:chest');

    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { status: 'skipped' });
    const skipped = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(skipped.warnings)).not.toContain('under_recovered:chest');

    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8));
    const after = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(after.warnings)).toContain('under_recovered:chest');
  });

  it('counts only one variant of an earlier variant group', async () => {
    const { userId, ex } = await user();
    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { variant_group: '2026-10-02' });
    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { variant_group: '2026-10-02' });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 6), profile: null }, NOW);
    expect(codes(r.warnings)).not.toContain('over_weekly_max:chest'); // 8 + 6 = 14, not 22
  });

  it('projects the fatigue of exercises the user has never logged', async () => {
    const { userId, ex } = await user();
    await insertPlanned(userId, '2026-10-02', planDoc(ex.fly, 8));
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(r.warnings)).toContain('under_recovered:chest');
  });

  it('does not count a started plan on top of its logged workout', async () => {
    const { userId, ex } = await user();
    await insertPlanned(userId, '2026-10-02', planDoc(ex.bench, 8), { status: 'started' });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-03', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(codes(r.warnings)).not.toContain('under_recovered:chest');
  });

  it('falls back to the default timezone when the stored one is invalid', async () => {
    const { userId, ex } = await user();
    await setUserSettings(userId, { timezone: 'Not/AZone', preferredTrainingTime: '07:00' });
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: planDoc(ex.bench, 3), profile: null }, NOW);
    expect(r.timezone).toBe('Australia/Sydney');
  });

  it('projects to now when the preferred time has already passed today', async () => {
    const { userId, ex } = await user();
    const late = Date.parse('2026-10-01T10:00:00.000Z');
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc(ex.bench, 3), profile: null }, late);
    expect(r.at).toBe(late);
  });

  it('rejects unknown exercises with suggestions', async () => {
    const { userId } = await user();
    await expect(validatePlanForUser(env.DB, userId, { date: '2026-10-01', doc: planDoc('bench-pres', 3), profile: null }, NOW))
      .rejects.toMatchObject({ status: 400, code: 'bad_request', message: expect.stringMatching(/exercise 'bench-pres' not found; did you mean/) });
  });
});

describe('POST /v1/plans/validate', () => {
  it('returns warnings', async () => {
    const { accessToken, ex } = await user();
    const res = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc(ex.bench, 3) }) });
    expect(res.status).toBe(200);
    expect(Array.isArray((await res.json<{ warnings: unknown[] }>()).warnings)).toBe(true);
  });

  it('explains unknown exercises and profiles', async () => {
    const { accessToken, ex } = await user();
    const badEx = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc('bench-pres', 3) }) });
    expect(badEx.status).toBe(400);
    const body = await badEx.json<{ error: { details: { unknown_exercises: { exercise_id: string }[] } } }>();
    expect(body.error.details.unknown_exercises[0]!.exercise_id).toBe('bench-pres');

    const badProfile = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-10-05', doc: planDoc(ex.bench, 3), equipment_profile_id: 'nope' }) });
    expect(badProfile.status).toBe(404);
  });

  it('rejects impossible dates', async () => {
    const { accessToken, ex } = await user();
    const res = await apiFetch('/v1/plans/validate', accessToken, { method: 'POST', body: JSON.stringify({ date: '2026-02-30', doc: planDoc(ex.bench, 3) }) });
    expect(res.status).toBe(400);
  });
});

describe('validatePlanForUser: straight-arm spacing (M5)', () => {
  const leverDoc = { v: 1 as const, blocks: [{ kind: 'main' as const, items: [{ exercise_id: 'tuck-front-lever', sets: [{ type: 'normal' as const, hold_s: 10 }] }] }] };

  it('flags a straight-arm plan the day before another planned straight-arm session', async () => {
    const { userId } = await user();
    await insertPlanned(userId, '2026-10-06', leverDoc);
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: leverDoc, profile: null }, NOW);
    expect(r.warnings.find((w) => w.code === 'straight_arm_spacing')?.message).toContain('planned 24h before another straight-arm session');
  });

  it('is quiet when the next straight-arm session is three days later', async () => {
    const { userId } = await user();
    await insertPlanned(userId, '2026-10-08', leverDoc);
    const r = await validatePlanForUser(env.DB, userId, { date: '2026-10-05', doc: leverDoc, profile: null }, NOW);
    expect(r.warnings.map((w) => w.code)).not.toContain('straight_arm_spacing');
  });
});
