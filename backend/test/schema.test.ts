import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

const SC = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'];
const SYNCED = ['user_settings', 'equipment_profiles', 'routine_folders', 'routines', 'workouts', 'workout_exercises', 'sets', 'exercises', 'body_measurements', 'progress_photos', 'user_muscle_overrides', 'planned_workouts', 'user_skill_goals', 'skill_measurements', 'activities', 'gtg_programs', 'gtg_sets', 'foods', 'food_logs', 'saved_meals', 'user_exercise_settings'];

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
        // Per-exercise settings (0024_exercise_settings)
        'user_exercise_settings',
        // Weekly schedule, limitations and coach tasks (0029_coach_structures)
        'weekly_schedule_slots', 'limitations', 'coach_tasks',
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

  it('adds the batch columns with defaults that leave existing rows valid', async () => {
    expect(await columns('exercises')).toContain('equipment_alternatives');
    expect(await columns('workout_exercises')).toEqual(expect.arrayContaining(['exclude_from_trends', 'plan_notes']));
    expect(await columns('planned_workouts')).toContain('doc_rev');
    expect(await columns('user_settings')).toEqual(expect.arrayContaining(['cable_increment_kg', 'machine_increment_kg']));
    const u = await env.DB.prepare(
      `INSERT INTO exercises (id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases, user_id, created_at, updated_at) VALUES ('ex-x', 'X', 'custom', 'strength', '[]', '[]', 'weight_reps', '[]', '[]', '[]', 'u1', 'x', 'x') RETURNING equipment_alternatives`,
    ).first<{ equipment_alternatives: string }>();
    expect(u!.equipment_alternatives).toBe('[]');
  });

  it('keeps one live user_exercise_settings row per user and exercise, and lets a deleted one make way', async () => {
    const ins = (id: string, exercise: string, deleted: string | null = null) =>
      env.DB.prepare(
        `INSERT INTO user_exercise_settings (id, user_id, exercise_id, created_at, updated_at, deleted_at) VALUES (?, 'u1', ?, 'x', 'x', ?)`,
      ).bind(id, exercise, deleted);
    await ins('s1', 'pullups').run();
    await expect(ins('s2', 'pullups').run()).rejects.toThrow(/UNIQUE/);
    await ins('s3', 'dips', '2026-10-21T00:00:00.000Z').run();
    await ins('s4', 'dips').run();
    await expect(
      env.DB.prepare(`UPDATE user_exercise_settings SET preference = 'hate' WHERE id = 's1'`).run(),
    ).rejects.toThrow(/CHECK/);
    const row = await env.DB.prepare(`SELECT ignore_next_target, suppress_warnings FROM user_exercise_settings WHERE id = 's1'`).first();
    expect(row).toEqual({ ignore_next_target: 0, suppress_warnings: '[]' });
  });

  it('constrains the coach tables', async () => {
    await expect(env.DB.prepare(
      `INSERT INTO weekly_schedule_slots (id, user_id, weekday, kind, created_at, updated_at) VALUES ('w1', 'u1', 8, 'strength', 'x', 'x')`,
    ).run()).rejects.toThrow(/CHECK/);
    await expect(env.DB.prepare(
      `INSERT INTO weekly_schedule_slots (id, user_id, weekday, kind, created_at, updated_at) VALUES ('w2', 'u1', 1, 'swim', 'x', 'x')`,
    ).run()).rejects.toThrow(/CHECK/);
    await expect(env.DB.prepare(
      `INSERT INTO limitations (id, user_id, area, status, rule, started_on, created_at, updated_at) VALUES ('l1', 'u1', 'back', 'gone', 'r', '2026-10-01', 'x', 'x')`,
    ).run()).rejects.toThrow(/CHECK/);
    const task = await env.DB.prepare(
      `INSERT INTO coach_tasks (id, user_id, title, due_on, created_at, updated_at) VALUES ('t1', 'u1', 'Retest', '2026-11-01', 'x', 'x') RETURNING status`,
    ).first();
    expect(task).toEqual({ status: 'open' });
    const lim = await env.DB.prepare(
      `INSERT INTO limitations (id, user_id, area, status, rule, started_on, created_at, updated_at) VALUES ('l2', 'u1', 'back', 'active', 'r', '2026-10-01', 'x', 'x') RETURNING muscle_ids, exercise_ids`,
    ).first();
    expect(lim).toEqual({ muscle_ids: '[]', exercise_ids: '[]' });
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
