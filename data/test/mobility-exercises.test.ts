import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { CANONICAL_MUSCLES, validateMobilityExercise, type CuratedExercise } from '../src/mobility';

const extras = JSON.parse(
  readFileSync(fileURLToPath(new URL('../curated/exercises-extra.json', import.meta.url)), 'utf8'),
) as CuratedExercise[];

/** Stretch and mobility exercises M7 adds. */
const M7_NEW_IDS = [
  'pigeon-stretch', 'couch-stretch', 'frog-stretch', 'butterfly-stretch', 'ninety-ninety-hip-stretch',
  'ninety-ninety-hip-switch', 'supine-figure-four-stretch', 'cossack-squat-mobility', 'hip-cars',
  'leg-swings-front-to-back', 'leg-swings-side-to-side', 'half-split-stretch', 'seated-pike-stretch',
  'lizard-stretch', 'kneeling-adductor-stretch', 'downward-dog-calf-pedal', 'step-calf-drop-stretch',
  'cat-cow', 'thread-the-needle', 'open-book-rotation', 'puppy-pose', 'wide-knee-childs-pose', 'supine-spinal-twist',
  'cobra-stretch', 'doorway-pec-stretch', 'sleeper-stretch', 'wall-slides',
  'shoulder-cars', 'wall-biceps-stretch', 'bench-lat-triceps-stretch', 'passive-dead-hang', 'wrist-flexor-stretch',
  'wrist-extensor-stretch', 'quadruped-wrist-rocks', 'upper-trap-stretch',
];

/** M5's flexibility-step exercises that M7's routines reuse (reconciliation R9) instead of adding duplicates. */
const M7_REUSED_IDS = [
  'standing-pike-fold', 'pancake-stretch', 'deep-squat-hold', 'front-split-stretch', 'middle-split-stretch',
  'bridge-hold', 'knee-to-wall-ankle-mobilization', 'band-shoulder-dislocate', 'supine-hamstring-stretch',
];

const M7_IDS = [...M7_NEW_IDS, ...M7_REUSED_IDS];
const m7 = extras.filter((e) => M7_IDS.includes(e.id));

describe('M7 curated stretch and mobility exercises', () => {
  it('contains every M7 exercise exactly once and no duplicate ids overall', () => {
    expect(m7.map((e) => e.id).sort()).toEqual([...M7_IDS].sort());
    expect(new Set(extras.map((e) => e.id)).size).toBe(extras.length);
  });

  it('does not duplicate M5 flexibility-step exercises under another id', () => {
    const ids = new Set(extras.map((e) => e.id));
    for (const dup of [
      'front-split-hold', 'middle-split-hold', 'full-bridge-hold', 'knee-to-wall-ankle-mobilisation',
      'band-shoulder-dislocates', 'banded-supine-hamstring-stretch',
    ]) expect(ids.has(dup), dup).toBe(false);
  });

  it.each(M7_IDS)('%s passes validation', (id) => {
    const ex = extras.find((e) => e.id === id)!;
    expect(validateMobilityExercise(ex)).toEqual([]);
  });

  it('names every canonical muscle as a primary target at least once', () => {
    const primaries = new Set(m7.flatMap((e) => e.muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id)));
    const missing = CANONICAL_MUSCLES.filter((m) => !primaries.has(m));
    expect(missing).toEqual([]);
  });

  it('uses the same keys as the entries that were already in the file', () => {
    const older = extras.find((e) => !M7_IDS.includes(e.id));
    if (!older) return;
    const keys = Object.keys(older).sort();
    for (const e of m7) expect(Object.keys(e).sort(), e.id).toEqual(keys);
  });

  it('rejects an invalid exercise with readable reasons', () => {
    const bad = { ...m7[0], id: 'Bad Id', category: 'strength', tracking_type: 'weight_reps', muscles: [{ muscle_id: 'chest', role: 'secondary' }], equipment: ['pull-up bar'], instructions: ['short'] } as CuratedExercise;
    expect(validateMobilityExercise(bad)).toEqual([
      'id is not a lowercase slug',
      'category strength is not stretch|mobility',
      'tracking_type weight_reps is not a stretch/mobility tracking type',
      'equipment "pull-up bar" is not in the equipment vocabulary',
      'needs at least 2 instruction lines',
      'no primary muscle',
    ]);
  });
});
