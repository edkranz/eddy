import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

describe('skills seed', () => {
  it('seeds 25 skills and 166 steps', async () => {
    const skills = await env.DB.prepare('SELECT COUNT(*) AS n FROM skills').first<{ n: number }>();
    const steps = await env.DB.prepare('SELECT COUNT(*) AS n FROM skill_steps').first<{ n: number }>();
    expect(skills?.n).toBe(25);
    expect(steps?.n).toBe(166);
  });

  it('orders the planche ladder and stores its prerequisites', async () => {
    const ladder = await env.DB.prepare("SELECT id FROM skill_steps WHERE skill_id = 'planche' ORDER BY sort").all<{ id: string }>();
    expect(ladder.results.map((r) => r.id)).toEqual([
      'planche-lean', 'planche-frog-stand', 'planche-straight-arm-frog', 'planche-tuck', 'planche-advanced-tuck',
      'planche-straddle', 'planche-half-lay', 'planche-full',
    ]);
    const pre = await env.DB.prepare("SELECT requires_step_id FROM skill_step_prereqs WHERE step_id = 'planche-lean'").all<{ requires_step_id: string }>();
    expect(pre.results.map((r) => r.requires_step_id)).toEqual(['dips-bar-dip']);
    const skill = await env.DB.prepare("SELECT straight_arm, kind FROM skills WHERE id = 'planche'").first();
    expect(skill).toEqual({ straight_arm: 1, kind: 'strength' });
  });

  it('references only exercises that exist', async () => {
    const orphans = await env.DB.prepare(
      'SELECT s.id FROM skill_steps s LEFT JOIN exercises e ON e.id = s.exercise_id WHERE s.exercise_id IS NOT NULL AND e.id IS NULL',
    ).all<{ id: string }>();
    expect(orphans.results).toEqual([]);
  });

  it('stores criteria as JSON', async () => {
    const row = await env.DB.prepare("SELECT criterion FROM skill_steps WHERE id = 'planche-tuck'").first<{ criterion: string }>();
    expect(JSON.parse(row?.criterion ?? 'null')).toEqual({ type: 'hold', sets: 3, target: 15 });
  });
});
