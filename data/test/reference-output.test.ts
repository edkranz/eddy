import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { MOBILITY_TRACKING } from '../src/mobility';

const root = (rel: string) => fileURLToPath(new URL(`../../${rel}`, import.meta.url));
const ref = JSON.parse(readFileSync(root('ios/Eddy/Resources/reference.json'), 'utf8')) as {
  exercises: { id: string; category: string; tracking_type: string }[];
  routine_templates: { id: string; focus_muscles: string[] }[];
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
});
