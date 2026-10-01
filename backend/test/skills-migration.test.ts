import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

async function columns(table: string): Promise<string[]> {
  const r = await env.DB.prepare(`PRAGMA table_info(${table})`).all<{ name: string }>();
  return r.results.map((c) => c.name);
}

const SC = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'];

describe('0005_skills migration', () => {
  it('creates the skill reference tables', async () => {
    expect(await columns('skills')).toEqual(['id', 'name', 'kind', 'straight_arm', 'description', 'ref_version']);
    expect(await columns('skill_steps')).toEqual(['id', 'skill_id', 'sort', 'exercise_id', 'name', 'criterion', 'ref_version']);
    expect(await columns('skill_step_prereqs')).toEqual(['step_id', 'requires_step_id']);
  });

  it('creates synced goal and measurement tables with the standard sync columns', async () => {
    expect(await columns('user_skill_goals')).toEqual([
      'id', 'skill_id', 'current_step_id', 'active', 'started_at', 'step_history', ...SC,
    ]);
    expect(await columns('skill_measurements')).toEqual([
      'id', 'skill_id', 'step_id', 'metric', 'value', 'unit', 'at', ...SC,
    ]);
  });

  it('creates the sync indexes', async () => {
    const r = await env.DB.prepare(
      "SELECT name FROM sqlite_master WHERE type = 'index' AND name IN ('idx_user_skill_goals_sync', 'idx_skill_measurements_sync') ORDER BY name",
    ).all<{ name: string }>();
    expect(r.results.map((x) => x.name)).toEqual(['idx_skill_measurements_sync', 'idx_user_skill_goals_sync']);
  });

  it('defaults step_history to an empty JSON array', async () => {
    await env.DB.prepare(
      "INSERT INTO user_skill_goals (id, skill_id, current_step_id, started_at, user_id, created_at, updated_at) VALUES ('g-default', 'planche', NULL, '2026-09-30T00:00:00.000Z', 'u-default', '2026-09-30T00:00:00.000Z', '2026-09-30T00:00:00.000Z')",
    ).run();
    const row = await env.DB.prepare("SELECT active, step_history FROM user_skill_goals WHERE id = 'g-default'").first();
    expect(row).toEqual({ active: 1, step_history: '[]' });
  });
});
