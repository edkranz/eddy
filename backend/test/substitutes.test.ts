import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { ExerciseRow } from '../src/exercises/repo';
import { loadExercises } from '../src/exercises/repo';
import { isDoable } from '../src/exercises/doable';
import { setExerciseSettings } from '../src/exercises/settings';
import { findSubstitutes } from '../src/exercises/substitutes';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges } from '../src/sync/service';
import { api, authed, createTestUser } from './helpers';

function ex(id: string, over: Partial<ExerciseRow>): ExerciseRow {
  return {
    id, user_id: null, name: id, source: 'curated', category: 'strength', equipment: [], equipment_alternatives: [], mechanic: 'compound',
    force: 'push', level: 'beginner', tracking_type: 'weight_reps', bw_factor: null, eccentric_heavy: false,
    straight_arm: false, muscles: [], aliases: [], ...over,
  };
}
const P = (m: string) => ({ muscle_id: m, role: 'primary' as const });
const S = (m: string) => ({ muscle_id: m, role: 'secondary' as const });

describe('findSubstitutes', () => {
  const bench = ex('bench', { equipment: ['barbell', 'bench'], muscles: [P('chest'), S('triceps'), S('front_delts')] });
  const db = ex('db-bench', { equipment: ['dumbbell', 'bench'], muscles: [P('chest'), S('triceps'), S('front_delts')] });
  const pushup = ex('pushup', { category: 'calisthenics', tracking_type: 'bodyweight_reps', muscles: [P('chest'), S('triceps')] });
  const fly = ex('fly', { mechanic: 'isolation', equipment: ['dumbbell'], muscles: [P('chest')] });
  const dips = ex('dips', { equipment: ['dip_bars'], muscles: [P('chest'), P('triceps')] });
  const curl = ex('curl', { equipment: ['dumbbell'], muscles: [P('biceps')] });
  const stretch = ex('chest-stretch', { category: 'stretch', muscles: [P('chest')] });
  const all = [bench, db, pushup, fly, dips, curl, stretch];

  it('keeps same-primary, same-family exercises and scores closer matches higher', () => {
    const r = findSubstitutes(bench, all, null);
    expect(r.map((s) => s.exercise_id)).toEqual(['db-bench', 'pushup', 'fly', 'dips']);
    expect(r[0]!.score).toBe(1);
    expect(r.every((s, i) => i === 0 || r[i - 1]!.score >= s.score)).toBe(true);
  });

  it('filters by available equipment (bodyweight always passes)', () => {
    expect(findSubstitutes(bench, all, ['dumbbell']).map((s) => s.exercise_id)).toEqual(['pushup', 'fly']);
    expect(findSubstitutes(bench, all, []).map((s) => s.exercise_id)).toEqual(['pushup']);
  });

  it('returns nothing for an exercise without primary muscles and caps at the limit', () => {
    expect(findSubstitutes(ex('x', {}), all, null)).toEqual([]);
    expect(findSubstitutes(bench, all, null, 2)).toHaveLength(2);
  });
});

describe('substitutes skip avoided', () => {
  const bench = ex('bench', { equipment: ['barbell'], muscles: [P('chest'), S('triceps')] });
  const db = ex('db-bench', { equipment: ['dumbbell'], muscles: [P('chest'), S('triceps')] });
  const fly = ex('fly', { mechanic: 'isolation', equipment: ['dumbbell'], muscles: [P('chest')] });
  const all = [bench, db, fly];

  it('never offers an avoided exercise', () => {
    expect(findSubstitutes(bench, all, null).map((s) => s.exercise_id)).toEqual(['db-bench', 'fly']);
    expect(findSubstitutes(bench, all, null, 10, new Set(['db-bench'])).map((s) => s.exercise_id)).toEqual(['fly']);
  });

  it('the route leaves out exercises marked avoid', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const ids = async () => (await (await call('/v1/exercises/barbell-bench-press-medium-grip/substitutes')).json<{ substitutes: { exercise_id: string }[] }>())
      .substitutes.map((s) => s.exercise_id);
    expect(await ids()).toContain('dumbbell-bench-press');
    await setExerciseSettings(env.DB, u.userId, { exercise_id: 'dumbbell-bench-press', preference: 'avoid' }, Date.now());
    expect(await ids()).not.toContain('dumbbell-bench-press');
    await setExerciseSettings(env.DB, u.userId, { exercise_id: 'dumbbell-bench-press', preference: 'prefer' }, Date.now());
    expect(await ids()).toContain('dumbbell-bench-press');
  });
});

describe('substitutes agree with the validator on alternatives', () => {
  const target = ex('target-calf', { equipment: ['machine'], muscles: [P('calves')] });
  const withAlt = ex('calf-box', { equipment: ['machine'], equipment_alternatives: [['dumbbell', 'box'], ['box']], muscles: [P('calves')] });
  const noAlt = ex('calf-sled', { equipment: ['sled'], muscles: [P('calves')] });
  const all = [target, withAlt, noAlt];

  it('offers a candidate whose alternative set is available, and agrees with isDoable', () => {
    for (const have of [['box'], ['dumbbell', 'box'], ['dumbbell'], ['machine'], ['sled'], []]) {
      const ids = findSubstitutes(target, all, have).map((s) => s.exercise_id);
      for (const c of [withAlt, noAlt]) expect(ids.includes(c.id)).toBe(isDoable({ equipment: c.equipment, equipmentAlternatives: c.equipment_alternatives }, new Set(have)));
    }
    expect(findSubstitutes(target, all, ['box']).map((s) => s.exercise_id)).toEqual(['calf-box']);
  });
});

describe('GET /v1/exercises/:id/substitutes', () => {
  it('uses the seeded library and the profile equipment', async () => {
    const u = await createTestUser();
    const profile = uuidv7();
    await applyChanges(env.DB, u.userId, [
      { table: 'equipment_profiles', row: { id: profile, name: 'Home', equipment: ['dumbbell', 'bench'], default_weekdays: [], updated_at: new Date().toISOString() } },
    ]);
    const res = await authed(api, u.accessToken)(`/v1/exercises/barbell-bench-press-medium-grip/substitutes?profile=${profile}`);
    expect(res.status).toBe(200);
    const { substitutes } = await res.json<{ substitutes: { exercise_id: string; name: string; score: number }[] }>();
    expect(substitutes.length).toBeGreaterThan(0);
    expect(substitutes.length).toBeLessThanOrEqual(10);
    expect(substitutes.map((s) => s.exercise_id)).toContain('dumbbell-bench-press');
    const all = new Map((await loadExercises(env.DB, u.userId)).map((e) => [e.id, e]));
    for (const s of substitutes) {
      const e = all.get(s.exercise_id)!;
      expect(isDoable({ equipment: e.equipment, equipmentAlternatives: e.equipment_alternatives }, new Set(['dumbbell', 'bench']))).toBe(true);
      expect(e.muscles.some((m) => m.muscle_id === 'chest' && m.role === 'primary')).toBe(true);
    }
  });

  it('includes custom exercises of the caller only', async () => {
    const a = await createTestUser();
    const b = await createTestUser();
    const mk = (name: string) => ({
      table: 'exercises',
      row: {
        id: uuidv7(), name, source: 'custom', category: 'calisthenics', equipment: [], instructions: [], mechanic: 'compound',
        tracking_type: 'bodyweight_reps', media: [], aliases: [],
        // Same muscles as the seeded push-up, so it scores 1.0 and sorts first by name.
        muscles: [
          { muscle_id: 'chest', role: 'primary' },
          { muscle_id: 'front_delts', role: 'secondary' },
          { muscle_id: 'triceps', role: 'secondary' },
          { muscle_id: 'serratus', role: 'secondary' },
          { muscle_id: 'abs', role: 'secondary' },
        ],
        updated_at: new Date().toISOString(),
      },
    });
    const mine = mk('AAA My Push-Up');
    const theirs = mk('AAA Their Push-Up');
    await applyChanges(env.DB, a.userId, [mine]);
    await applyChanges(env.DB, b.userId, [theirs]);
    const res = await authed(api, a.accessToken)('/v1/exercises/pushups/substitutes');
    const ids = (await res.json<{ substitutes: { exercise_id: string }[] }>()).substitutes.map((s) => s.exercise_id);
    expect(ids).toContain(mine.row.id);
    expect(ids).not.toContain(theirs.row.id);
  });

  it('404s with suggestions for an unknown exercise and for an unknown profile', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const res = await call('/v1/exercises/barbell-bench-pres/substitutes');
    expect(res.status).toBe(404);
    const body = await res.json<{ error: { code: string; details: { suggestions: { exercise_id: string }[] } } }>();
    expect(body.error.code).toBe('not_found');
    expect(body.error.details.suggestions).toHaveLength(3);
    expect(body.error.details.suggestions.map((s) => s.exercise_id)).toContain('barbell-bench-press-medium-grip');
    expect((await call(`/v1/exercises/pullups/substitutes?profile=${uuidv7()}`)).status).toBe(404);
  });
});
