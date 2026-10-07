import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import migration from '../migrations/0016_plan_kinds.sql?raw';
import { createTestUser } from './helpers';

/** The migration's statements, one per entry (comments dropped). */
function statements(sql: string): string[] {
  return sql
    .split('\n')
    .map((l) => l.replace(/--.*$/, '').trim())
    .join('\n')
    .split(';')
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

describe('0016_plan_kinds migration', () => {
  it('turns every existing plan into an unmatched, unlocked strength plan', async () => {
    // A copy of planned_workouts as it was before 0016, holding rows, then 0016 applied to it.
    const table = `pw_pre16_${crypto.randomUUID().replace(/-/g, '')}`;
    await env.DB.prepare(
      `CREATE TABLE ${table} (id TEXT PRIMARY KEY, date TEXT NOT NULL, name TEXT NOT NULL, status TEXT NOT NULL, created_by TEXT NOT NULL,
         rationale TEXT, equipment_profile_id TEXT, variant_group TEXT, doc TEXT NOT NULL, engine_warnings TEXT, user_id TEXT NOT NULL,
         created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT, server_seq INTEGER NOT NULL DEFAULT 0,
         start_time TEXT, remind_before_min INTEGER)`,
    ).run();
    const insert = env.DB.prepare(
      `INSERT INTO ${table} (id, date, name, status, created_by, doc, user_id, created_at, updated_at, deleted_at)
       VALUES (?, '2026-10-01', 'Push', ?, 'claude', '{"v":1,"blocks":[]}', 'u1', '2026-09-30T00:00:00Z', '2026-09-30T00:00:00Z', ?)`,
    );
    await env.DB.batch([insert.bind('a', 'planned', null), insert.bind('b', 'done', null), insert.bind('c', 'skipped', '2026-09-30T01:00:00Z')]);

    for (const s of statements(migration)) {
      await env.DB.prepare(s.replaceAll('planned_workouts', table).replace('idx_planned_workouts_activity', `idx_${table}_activity`)).run();
    }

    const { results } = await env.DB.prepare(`SELECT id, kind, activity_id, match_locked FROM ${table} ORDER BY id`)
      .all<{ id: string; kind: string; activity_id: string | null; match_locked: number }>();
    expect(results).toEqual([
      { id: 'a', kind: 'strength', activity_id: null, match_locked: 0 },
      { id: 'b', kind: 'strength', activity_id: null, match_locked: 0 },
      { id: 'c', kind: 'strength', activity_id: null, match_locked: 0 },
    ]);
    await env.DB.prepare(`DROP TABLE ${table}`).run();
  });

  it('gives a plan inserted without the new columns the defaults', async () => {
    const { userId } = await createTestUser(env);
    const id = crypto.randomUUID();
    await env.DB.prepare(
      `INSERT INTO planned_workouts (id, date, name, status, created_by, doc, user_id, created_at, updated_at)
       VALUES (?, '2026-10-01', 'Push', 'planned', 'user', '{}', ?, '2026-09-30T00:00:00Z', '2026-09-30T00:00:00Z')`,
    ).bind(id, userId).run();
    const row = await env.DB.prepare('SELECT kind, activity_id, match_locked FROM planned_workouts WHERE id = ?').bind(id).first();
    expect(row).toEqual({ kind: 'strength', activity_id: null, match_locked: 0 });
  });
});
