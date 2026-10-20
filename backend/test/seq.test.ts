import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { allocateSeq } from '../src/db/seq';
import { decodeRow, SERVER_ONLY_COLUMNS, SYNC_TABLES } from '../src/db/sync-tables';

describe('allocateSeq', () => {
  it('hands out consecutive ranges per user', async () => {
    expect(await allocateSeq(env.DB, 'u1', 1)).toBe(1);
    expect(await allocateSeq(env.DB, 'u1', 3)).toBe(2);
    expect(await allocateSeq(env.DB, 'u1', 1)).toBe(5);
  });
  it('keeps users independent', async () => {
    expect(await allocateSeq(env.DB, 'a', 2)).toBe(1);
    expect(await allocateSeq(env.DB, 'b', 1)).toBe(1);
    expect(await allocateSeq(env.DB, 'a', 1)).toBe(3);
  });
  it('rejects n < 1', async () => {
    await expect(allocateSeq(env.DB, 'a', 0)).rejects.toThrow(/positive integer/);
  });
});

describe('SYNC_TABLES', () => {
  it('registers the M1–M9 tables', () => {
    expect(Object.keys(SYNC_TABLES).sort()).toEqual(
      [
        'activities', 'body_measurements', 'equipment_profiles', 'exercises', 'food_logs', 'foods', 'gtg_programs', 'gtg_sets', 'planned_workouts', 'progress_photos', 'routine_folders', 'routines', 'saved_meals', 'sets',
        'skill_measurements', 'user_exercise_settings', 'user_muscle_overrides', 'user_settings', 'user_skill_goals', 'workout_exercises', 'workouts',
      ],
    );
  });
  it('matches the D1 columns exactly (registry columns + SC)', async () => {
    for (const [table, def] of Object.entries(SYNC_TABLES)) {
      const { results } = await env.DB.prepare(`SELECT name FROM pragma_table_info(?)`).bind(table).all<{ name: string }>();
      const expected = [...def.columns, ...(SERVER_ONLY_COLUMNS[table] ?? []), 'user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'].sort();
      expect(results.map((r) => r.name).sort(), table).toEqual(expected);
      for (const c of [...def.json, ...def.bool]) expect(def.columns, `${table}.${c}`).toContain(c);
    }
  });
  it('decodes json and bool columns', () => {
    const out = decodeRow(SYNC_TABLES.sets!, { id: 'x', rir_estimated: 1, is_max_test: 0, rir: null });
    expect(out).toEqual({ id: 'x', rir_estimated: true, is_max_test: false, rir: null });
    expect(decodeRow(SYNC_TABLES.routines!, { doc: '{"v":1}' }).doc).toEqual({ v: 1 });
  });
});
