import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import fixture from '../../data/test-fixtures/exercise-search.json';
import { loadCatalog } from '../src/exercises/catalog';
import { normalizeSearchText, rankExercises, searchTokens } from '../src/exercises/ranking';
import { searchCatalog, searchExercises } from '../src/exercises/search';
import { insertWorkout } from './m4-fixtures';
import { createTestUser } from './helpers';

interface Case { query: string; top: string[]; history?: Record<string, number> }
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
});
