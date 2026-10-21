import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

// scripts/deploy.sh runs seed/reference.sql on every deploy, and D1 bills rows written (index entries included).
describe('reference seed', () => {
  it('writes no rows when re-run over unchanged data', async () => {
    const results = await env.DB.batch(env.TEST_SEED.map((sql) => env.DB.prepare(sql)));
    expect(results.length).toBeGreaterThan(2500);
    expect(results.reduce((n, r) => n + (r.meta.rows_written ?? 0), 0)).toBe(0);
  });

  it('no seeded exercise uses other', async () => {
    const { results } = await env.DB.prepare(
      `SELECT id, equipment, equipment_alternatives FROM exercises WHERE user_id IS NULL`,
    ).all<{ id: string; equipment: string; equipment_alternatives: string }>();
    expect(results.length).toBeGreaterThan(800);
    const bad = results.filter((r) => r.equipment.includes('"other"') || r.equipment_alternatives.includes('"other"'));
    expect(bad.map((r) => r.id)).toEqual([]);
  });

  it('curated alternatives', async () => {
    const row = async (id: string) => {
      const r = await env.DB.prepare(`SELECT equipment, equipment_alternatives FROM exercises WHERE id = ?`)
        .bind(id).first<{ equipment: string; equipment_alternatives: string }>();
      return { equipment: JSON.parse(r!.equipment) as string[], alternatives: JSON.parse(r!.equipment_alternatives) as string[][] };
    };
    const calf = await row('standing-calf-raises');
    expect(calf.equipment).toEqual(['machine']);
    expect(calf.alternatives).toEqual(expect.arrayContaining([['dumbbell', 'box'], ['box']]));
    expect(await row('hyperextensions-back-extensions')).toEqual({ equipment: ['back_extension_bench'], alternatives: [['ghd']] });
    expect((await row('inverted-row')).alternatives).toEqual(expect.arrayContaining([['rings'], ['suspension_trainer']]));
    expect(await row('trap-bar-deadlift')).toMatchObject({ equipment: ['trap_bar'] });
    expect(await row('weighted-pull-ups')).toEqual({ equipment: ['pull_up_bar'], alternatives: [['pull_up_bar', 'dumbbell']] });
    // Barbell squats and bench never require a squat rack.
    for (const id of ['barbell-full-squat', 'barbell-bench-press-medium-grip']) {
      expect((await row(id)).equipment).not.toContain('squat_rack');
    }
  });
});
