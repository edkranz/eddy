import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

const root = (rel: string) => fileURLToPath(new URL(`../../${rel}`, import.meta.url));
const ref = JSON.parse(readFileSync(root('ios/Eddy/Resources/reference.json'), 'utf8')) as {
  exercises: { id: string; name: string; equipment: string[]; aliases: string[]; tracking_type: string }[];
};
const hevy = JSON.parse(readFileSync(root('data/curated/hevy-aliases.json'), 'utf8')) as Record<string, string>;
const byId = new Map(ref.exercises.map((e) => [e.id, e]));

describe('curated/hevy-aliases.json (Hevy exercise title → exercise id)', () => {
  it('points every title at an exercise in the generated reference', () => {
    const missing = Object.entries(hevy).filter(([, id]) => !byId.has(id)).map(([t, id]) => `${t} → ${id}`);
    expect(missing).toEqual([]);
  });

  it('has no titles that differ only in case or spacing', () => {
    const keys = Object.keys(hevy).map((t) => t.toLowerCase().replace(/\s+/g, ' ').trim());
    expect(new Set(keys).size).toBe(keys.length);
  });

  it('respects the equipment in the Hevy qualifier', () => {
    // An EZ bar counts as a barbell ("Skullcrusher (Barbell)" is usually done with one).
    const vocab: Record<string, string[]> = { barbell: ['barbell', 'ez_bar'], dumbbell: ['dumbbell'], cable: ['cable'], kettlebell: ['kettlebell'] };
    const wrong = Object.entries(hevy).filter(([title, id]) => {
      const q = /\(([^)]+)\)\s*$/.exec(title)?.[1]?.toLowerCase();
      const want = q ? vocab[q] : undefined;
      return want !== undefined && !want.some((w) => byId.get(id)!.equipment.includes(w));
    });
    expect(wrong).toEqual([]);
  });

  it('maps the reported titles to faithful exercises', () => {
    expect(hevy['Romanian Deadlift (Dumbbell)']).toBe('dumbbell-romanian-deadlift');
    expect(hevy['Bulgarian Split Squat']).toBe('dumbbell-bulgarian-split-squat');
    expect(byId.get('dumbbell-romanian-deadlift')).toMatchObject({ name: 'Dumbbell Romanian Deadlift', equipment: ['dumbbell'] });
    expect(byId.get('dumbbell-bulgarian-split-squat')).toMatchObject({ name: 'Dumbbell Bulgarian Split Squat', tracking_type: 'reps_per_side' });
  });

  it('no longer aliases loose movements to the reported Hevy titles', () => {
    expect(byId.get('stiff-legged-dumbbell-deadlift')!.aliases).not.toContain('Romanian Deadlift (Dumbbell)');
    expect(byId.get('split-squat-with-dumbbells')!.aliases).not.toContain('Bulgarian Split Squat');
  });
});
