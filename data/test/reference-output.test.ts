import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { MOBILITY_TRACKING } from '../src/mobility';

const root = (rel: string) => fileURLToPath(new URL(`../../${rel}`, import.meta.url));
const ref = JSON.parse(readFileSync(root('ios/Eddy/Resources/reference.json'), 'utf8')) as {
  exercises: { id: string; source: string; category: string; tracking_type: string; media: unknown[] }[];
  routine_templates: { id: string; focus_muscles: string[]; doc: { blocks: { items: { exercise_id: string }[] }[] } }[];
  skills: { id: string; kind: string }[];
  skill_steps: { skill_id: string; exercise_id: string }[];
};

describe('generated reference outputs (run after scripts/build.ts)', () => {
  it('bundles the five routine templates', () => {
    expect(ref.routine_templates.map((t) => t.id)).toEqual([
      'morning-10-min-mobility', 'hip-opener-10-min', 'post-leg-day-cooldown', 'hips-hamstrings-splits-prep', 'shoulders-t-spine',
    ]);
  });

  it('gives every stretch/mobility exercise a timed or rep-based tracking type', () => {
    const bad = ref.exercises
      .filter((e) => e.category === 'stretch' || e.category === 'mobility')
      .filter((e) => !(MOBILITY_TRACKING as readonly string[]).includes(e.tracking_type))
      .map((e) => `${e.id}:${e.tracking_type}`);
    expect(bad).toEqual([]);
  });

  it('ships the curated stretches in both the bundle and the D1 seed', () => {
    expect(ref.exercises.some((e) => e.id === 'half-split-stretch')).toBe(true);
    expect(readFileSync(root('backend/seed/reference.sql'), 'utf8')).toContain("'half-split-stretch'");
  });

  it('gives demo media to every guided-template, flexibility-ladder and curated stretch/mobility exercise (v1.1 §5)', () => {
    const flexibility = new Set(ref.skills.filter((s) => s.kind === 'flexibility').map((s) => s.id));
    const needed = new Set([
      ...ref.routine_templates.flatMap((t) => t.doc.blocks.flatMap((b) => b.items.map((i) => i.exercise_id))),
      ...ref.skill_steps.filter((s) => flexibility.has(s.skill_id)).map((s) => s.exercise_id),
      ...ref.exercises.filter((e) => e.source === 'curated' && (e.category === 'stretch' || e.category === 'mobility')).map((e) => e.id),
    ]);
    const byId = new Map(ref.exercises.map((e) => [e.id, e]));
    expect([...needed].filter((id) => (byId.get(id)?.media.length ?? 0) === 0)).toEqual([]);
  });
});
