import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import fixture from '../../data/test-fixtures/exercise-search.json';
import { loadCatalog } from '../src/exercises/catalog';
import { normalizeSearchText, rankExercises, searchTokens } from '../src/exercises/ranking';
import { searchCatalog, searchExercises } from '../src/exercises/search';
import { isDoable } from '../src/exercises/doable';
import { setExerciseSettings } from '../src/exercises/settings';
import { insertEquipmentProfile, insertWorkout } from './m4-fixtures';
import { callJson, connectDirect } from './mcp-harness';
import { createTestUser } from './helpers';

interface Case { query: string; top: string[]; history?: Record<string, number> }
interface PreferenceCase {
  query: string; preferences: Record<string, 'avoid' | 'prefer'>; top: string[]; absent?: string[]; history?: Record<string, number>;
}
/** Test names travel in an HTTP header in the workers pool, so keep them ASCII. */
const ascii = (s: string) => JSON.stringify(s).replace(/[^\x20-\x7e]/g, '?');

describe('exercise search normalisation (shared fixture)', () => {
  for (const { input, expected } of fixture.normalize) {
    it(`${ascii(input)} -> ${JSON.stringify(expected)}`, () => {
      expect(normalizeSearchText(input)).toBe(expected);
      expect(searchTokens(input).join(' ')).toBe(expected);
    });
  }
});

describe('exercise search ranking (shared fixture, real reference catalog)', async () => {
  const { userId } = await createTestUser(env);
  const catalog = [...(await loadCatalog(env.DB, userId)).values()];
  const muscles = new Set((await env.DB.prepare('SELECT id FROM muscles').all<{ id: string }>()).results.map((r) => r.id));

  for (const c of fixture.cases as Case[]) {
    it(`${ascii(c.query)}${c.history ? ' with history' : ''} -> ${c.top.join(', ')}`, () => {
      const history = new Map(Object.entries(c.history ?? {}));
      const ranked = rankExercises(c.query, catalog, { history }).map((r) => r.item.id);
      expect(ranked.slice(0, c.top.length)).toEqual(c.top);
      const viaSearch = searchCatalog(catalog, muscles, { q: c.query, limit: 50 }, history).results.map((r) => r.exercise_id);
      expect(viaSearch.slice(0, c.top.length)).toEqual(c.top);
    });
  }
});

describe('exercise search preferences (shared fixture, real reference catalog)', async () => {
  const { userId } = await createTestUser(env);
  const catalog = [...(await loadCatalog(env.DB, userId)).values()];
  const muscles = new Set((await env.DB.prepare('SELECT id FROM muscles').all<{ id: string }>()).results.map((r) => r.id));

  for (const c of fixture.preferenceCases as unknown as PreferenceCase[]) {
    it(`search leaves avoided out unless include_avoided, ranks preferred first in its tier: ${ascii(c.query)} ${JSON.stringify(c.preferences)}`, () => {
      const preferences = new Map(Object.entries(c.preferences));
      const history = new Map(Object.entries(c.history ?? {}));
      const found = searchCatalog(catalog, muscles, { q: c.query, limit: 50 }, history, null, preferences);
      expect(found.results.map((r) => r.exercise_id).slice(0, c.top.length)).toEqual(c.top);
      for (const id of c.absent ?? []) expect(found.results.map((r) => r.exercise_id)).not.toContain(id);
      if (c.absent) expect(found.note).toMatch(/avoided exercise.*include_avoided/);
      const all = searchCatalog(catalog, muscles, { q: c.query, limit: 50, includeAvoided: true }, history, null, preferences);
      for (const id of c.absent ?? []) {
        expect(all.results.find((r) => r.exercise_id === id)).toMatchObject({ preference: 'avoid' });
      }
    });
  }

  it('a preferred exercise never jumps a tier, and preferred leads the alphabetical list without q', () => {
    const preferences = new Map<string, 'avoid' | 'prefer'>([['zottman-curl', 'prefer']]);
    const r = searchCatalog(catalog, muscles, { muscle: 'biceps', limit: 50 }, new Map(), null, preferences);
    expect(r.results[0]).toMatchObject({ exercise_id: 'zottman-curl', preference: 'prefer' });
  });

  it('preferred beats history within a tier: a preferred curl with one log leads a non-preferred curl with five', () => {
    const history = new Map([['hammer-curls', 5], ['zottman-curl', 1]]);
    const ranked = rankExercises('curl', catalog, { history, preferred: new Set(['zottman-curl']) });
    const byId = new Map(ranked.map((r) => [r.item.id, r.tier]));
    expect(byId.get('zottman-curl')).toBe(byId.get('hammer-curls')); // both bumped to the same tier
    expect(ranked.slice(0, 2).map((r) => r.item.id)).toEqual(['zottman-curl', 'hammer-curls']);
    const without = rankExercises('curl', catalog, { history }).map((r) => r.item.id);
    expect(without.slice(0, 2)).toEqual(['hammer-curls', 'zottman-curl']);
  });

  it('closest-name suggestions never offer an avoided exercise unless include_avoided', () => {
    const only = catalog.filter((e) => e.id === 'hammer-curls');
    const preferences = new Map<string, 'avoid' | 'prefer'>([['hammer-curls', 'avoid']]);
    const hidden = searchCatalog(only, muscles, { q: 'hammer curls' }, new Map(), null, preferences);
    expect(hidden.results).toEqual([]);
    expect(hidden.note).not.toContain('hammer-curls');
    expect(hidden.note).toMatch(/include_avoided/);
    const shown = searchCatalog(only, muscles, { q: 'hammer curls', includeAvoided: true }, new Map(), null, preferences);
    expect(shown.results.map((r) => r.exercise_id)).toEqual(['hammer-curls']);
  });

  it('history still orders within preferred and within the rest of a tier', () => {
    const ranked = rankExercises('curl', catalog, {
      history: new Map([['hammer-curls', 3], ['zottman-curl', 5]]), preferred: new Set(['hammer-curls', 'zottman-curl']),
    }).map((r) => r.item.id);
    expect(ranked.slice(0, 2)).toEqual(['zottman-curl', 'hammer-curls']);
  });
});

describe('rankExercises', () => {
  const ex = (id: string, name: string, aliases: string[] = [], level: string | null = 'beginner') => ({ id, name, aliases, level });
  const lib = [
    ex('push-up-wide', 'Push-Up Wide'),
    ex('pushups', 'Pushups', ['Push Up']),
    ex('clock-push-up', 'Clock Push-Up', [], 'intermediate'),
    ex('decline-push-up', 'Decline Push-Up'),
    ex('ring-row', 'Ring Row', ['Australian Pull Up']),
    ex('pullups', 'Pullups'),
  ];

  it('ranks exact > prefix > whole words > token prefix > fuzzy > alias', () => {
    expect(rankExercises('push up', lib).map((r) => [r.item.id, r.tier])).toEqual([
      ['pushups', 0], ['push-up-wide', 1], ['decline-push-up', 2], ['clock-push-up', 2],
    ]);
    expect(rankExercises('pus', lib).map((r) => r.tier)).toEqual([1, 1, 3, 3]);
    expect(rankExercises('pushpu', lib)[0]).toMatchObject({ tier: 4 });
    expect(rankExercises('australian', lib).map((r) => [r.item.id, r.tier])).toEqual([['ring-row', 5]]);
  });

  it('promotes logged exercises one tier and puts them first within it', () => {
    expect(rankExercises('push up', lib, { history: new Map([['decline-push-up', 1]]) }).map((r) => r.item.id)).toEqual([
      'pushups', 'decline-push-up', 'push-up-wide', 'clock-push-up',
    ]);
  });

  it('returns nothing for a blank query', () => {
    expect(rankExercises('  -- ', lib)).toEqual([]);
  });
});

describe('searchExercises', () => {
  it("boosts exercises from the user's history", async () => {
    const { userId } = await createTestUser(env);
    const before = await searchExercises(env.DB, userId, { q: 'curl' });
    expect(before.results[0]!.exercise_id).not.toBe('zottman-curl');
    await insertWorkout(userId, { startedAt: '2026-09-28T06:00:00.000Z', exerciseId: 'zottman-curl', sets: [{ reps: 8, rir: 2, weightKg: 10 }] });
    const after = await searchExercises(env.DB, userId, { q: 'curl' });
    expect(after.results[0]!.exercise_id).toBe('zottman-curl');
  });

  it('filters by equipment_profile (id or name), honouring alternatives', async () => {
    const { userId } = await createTestUser(env);
    const profileId = await insertEquipmentProfile(userId, { name: 'Bare Home', equipment: ['dumbbell', 'box'] });
    const byName = await searchExercises(env.DB, userId, { q: 'calf raise', equipmentProfile: 'bare home', limit: 50 });
    const byId = await searchExercises(env.DB, userId, { q: 'calf raise', equipmentProfile: profileId, limit: 50 });
    expect(byId.results.map((r) => r.exercise_id)).toEqual(byName.results.map((r) => r.exercise_id));
    expect(byName.results.map((r) => r.exercise_id)).toContain('standing-calf-raises'); // dumbbell + box alternative
    const all = await searchExercises(env.DB, userId, { q: 'calf raise', limit: 50 });
    expect(all.total).toBeGreaterThan(byName.total);
    const catalog = await loadCatalog(env.DB, userId);
    for (const r of byName.results) {
      const c = catalog.get(r.exercise_id)!;
      expect(isDoable(c, new Set(['dumbbell', 'box']))).toBe(true);
    }
    await expect(searchExercises(env.DB, userId, { equipmentProfile: 'nope' })).rejects.toMatchObject({ status: 404 });
  });

  it('search_exercises accepts equipment_profile over MCP', async () => {
    const { userId } = await createTestUser(env);
    await insertEquipmentProfile(userId, { name: 'Strap Home', equipment: ['suspension_trainer'] });
    const client = await connectDirect(userId);
    const r = await callJson<{ results: { exercise_id: string }[] }>(client, 'search_exercises', { q: 'inverted row', equipment_profile: 'Strap Home', limit: 50 });
    expect(r.results.map((x) => x.exercise_id)).toContain('inverted-row');
  });

  it('returns equipment_alternatives and the preference on each hit, and include_avoided over MCP', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const before = await callJson<{ results: { exercise_id: string; equipment_alternatives: string[][]; preference: string | null }[] }>(
      client, 'search_exercises', { q: 'standing calf raise', limit: 50 });
    const calf = before.results.find((r) => r.exercise_id === 'standing-calf-raises')!;
    expect(calf.equipment_alternatives.length).toBeGreaterThan(0);
    expect(calf.preference).toBeNull();

    await setExerciseSettings(env.DB, userId, { exercise_id: 'standing-calf-raises', preference: 'avoid' }, Date.now());
    const hidden = await callJson<{ results: { exercise_id: string }[]; note?: string }>(client, 'search_exercises', { q: 'standing calf raise', limit: 50 });
    expect(hidden.results.map((r) => r.exercise_id)).not.toContain('standing-calf-raises');
    expect(hidden.note).toMatch(/include_avoided/);
    const shown = await callJson<{ results: { exercise_id: string; preference: string | null }[] }>(
      client, 'search_exercises', { q: 'standing calf raise', limit: 50, include_avoided: true });
    expect(shown.results.find((r) => r.exercise_id === 'standing-calf-raises')).toMatchObject({ preference: 'avoid' });
  });

  it('puts a preferred exercise first in its tier from the database', async () => {
    const { userId } = await createTestUser(env);
    const plain = await searchExercises(env.DB, userId, { q: 'curl' });
    expect(plain.results[0]!.exercise_id).not.toBe('zottman-curl');
    await setExerciseSettings(env.DB, userId, { exercise_id: 'zottman-curl', preference: 'prefer' }, Date.now());
    const after = await searchExercises(env.DB, userId, { q: 'curl' });
    expect(after.results[0]).toMatchObject({ exercise_id: 'zottman-curl', preference: 'prefer' });
  });
});
