import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

const SC = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'];
const SYNCED = ['user_settings', 'equipment_profiles', 'routine_folders', 'routines', 'workouts', 'workout_exercises', 'sets', 'exercises', 'body_measurements', 'progress_photos', 'user_muscle_overrides', 'planned_workouts', 'user_skill_goals', 'skill_measurements', 'activities', 'gtg_programs', 'gtg_sets', 'foods', 'food_logs', 'saved_meals'];

async function columns(table: string): Promise<string[]> {
  const { results } = await env.DB.prepare(`SELECT name FROM pragma_table_info(?)`).bind(table).all<{ name: string }>();
  return results.map((r) => r.name);
}

describe('0001_core migration', () => {
  it('creates every M1–M9 table', async () => {
    const { results } = await env.DB.prepare(
      `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%' AND name <> 'd1_migrations'`,
    ).all<{ name: string }>();
    expect(results.map((r) => r.name).sort()).toEqual(
      [
        'equipment_profiles', 'exercises', 'hevy_exercise_map', 'import_jobs', 'muscles', 'reference_meta',
        'routine_folders', 'routines', 'sessions', 'sets', 'sync_counters', 'user_settings', 'users',
        'workout_exercises', 'workouts',
        // M2 (0002_history)
        'body_measurements', 'progress_photos',
        // M3 (0003_recovery)
        'recovery_snapshots', 'user_muscle_overrides',
        // M4 (0004_claude)
        'api_keys', 'planned_workouts',
        // M5 (0005_skills)
        'skills', 'skill_steps', 'skill_step_prereqs', 'user_skill_goals', 'skill_measurements',
        // M6 (0006_health)
        'activities',
        // M8 (0008_gtg)
        'gtg_programs', 'gtg_sets',
        // M9 (0009_protein)
        'foods', 'food_logs', 'saved_meals',
        // Strava (0017_strava)
        'strava_connections', 'strava_uploads',
        // GTG days on Strava (0023_strava_gtg_uploads)
        'strava_gtg_uploads',
        // Account deletion and import upkeep (0018_account_jobs)
        'account_purges', 'import_followups',
        // Bug reports (0020_bug_reports)
        'bug_reports',
      ].sort(),
    );
  });

  it.each(SYNCED)('%s has the standard sync columns and a _sync index', async (table) => {
    expect(await columns(table)).toEqual(expect.arrayContaining(SC));
    const idx = await env.DB.prepare(`SELECT name FROM sqlite_master WHERE type = 'index' AND name = ?`)
      .bind(`idx_${table}_sync`)
      .first();
    expect(idx).not.toBeNull();
  });

  it('strava_gtg_uploads keeps one row per user and local day', async () => {
    const ins = (id: string, day: string) =>
      env.DB.prepare(
        `INSERT INTO strava_gtg_uploads (id, user_id, gtg_day, status, created_at, updated_at) VALUES (?, 'u1', ?, 'pending', 'x', 'x')`,
      ).bind(id, day);
    await ins('g1', '2026-10-19').run();
    await expect(ins('g2', '2026-10-19').run()).rejects.toThrow(/UNIQUE/);
    await ins('g3', '2026-10-20').run();
  });

  it('enforces one external_ref per user on workouts', async () => {
    const ins = (id: string, user: string) =>
      env.DB.prepare(
        `INSERT INTO workouts (id, name, started_at, external_ref, user_id, created_at, updated_at) VALUES (?, 'W', 'x', 'hevy:1', ?, 'x', 'x')`,
      ).bind(id, user);
    await ins('w1', 'u1').run();
    await ins('w2', 'u2').run();
    await expect(ins('w3', 'u1').run()).rejects.toThrow(/UNIQUE/);
  });
});
