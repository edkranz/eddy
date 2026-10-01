import { describe, expect, it } from 'vitest';
import muscles from '../curated/muscles.json';
import { CANONICAL_MUSCLEMAP_IDS, isValidMusclemapId, musclemapIdErrors } from '../src/musclemap';

describe('musclemap ids', () => {
  it('accepts view-prefixed MuscleMap regions only', () => {
    expect(isValidMusclemapId('front:front-deltoid')).toBe(true);
    expect(isValidMusclemapId('back:upper-back')).toBe(true);
    expect(isValidMusclemapId('back:chest')).toBe(false);      // chest is not drawn on the back
    expect(isValidMusclemapId('front:rear-deltoid')).toBe(false); // exists in the enum, not drawn
    expect(isValidMusclemapId('chest')).toBe(false);
    expect(isValidMusclemapId('side:chest')).toBe(false);
    expect(isValidMusclemapId('front:chest:x')).toBe(false);
  });

  it('reports muscles with missing or invalid ids', () => {
    expect(musclemapIdErrors([{ id: 'a', musclemap_ids: [] }, { id: 'b', musclemap_ids: ['front:wings'] }]))
      .toEqual(['a: no musclemap_ids', 'b: invalid musclemap id "front:wings"']);
  });

  it('the canonical table covers all 22 muscles with valid ids', () => {
    expect(Object.keys(CANONICAL_MUSCLEMAP_IDS)).toHaveLength(22);
    const rows = Object.entries(CANONICAL_MUSCLEMAP_IDS).map(([id, ids]) => ({ id, musclemap_ids: ids }));
    expect(musclemapIdErrors(rows)).toEqual([]);
  });

  it('curated/muscles.json uses exactly the canonical table', () => {
    const actual = Object.fromEntries(
      (muscles as { id: string; musclemap_ids: string[] }[]).map((m) => [m.id, m.musclemap_ids]));
    expect(actual).toEqual(CANONICAL_MUSCLEMAP_IDS);
  });
});
