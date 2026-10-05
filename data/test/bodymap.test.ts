import { describe, expect, it } from 'vitest';
import muscles from '../curated/muscles.json';
import { BODY_MAP_REGIONS, CANONICAL_BODY_MAP_IDS, bodyMapIdErrors, isValidBodyMapId } from '../src/bodymap';
import { CANONICAL_MUSCLES } from '../src/vocab';

describe('body map region ids', () => {
  it('accepts view-prefixed regions drawn on that view only', () => {
    expect(isValidBodyMapId('front:front_delts')).toBe(true);
    expect(isValidBodyMapId('back:rear_delts')).toBe(true);
    expect(isValidBodyMapId('back:lats')).toBe(true);
    expect(isValidBodyMapId('front:abductors')).toBe(true);
    expect(isValidBodyMapId('back:chest')).toBe(false);      // chest is not drawn on the back
    expect(isValidBodyMapId('front:rear_delts')).toBe(false); // rear delts are only drawn on the back
    expect(isValidBodyMapId('back:upper-back')).toBe(false);  // old MuscleMap region
    expect(isValidBodyMapId('chest')).toBe(false);
    expect(isValidBodyMapId('side:chest')).toBe(false);
    expect(isValidBodyMapId('front:chest:x')).toBe(false);
  });

  it('reports muscles with missing or invalid ids', () => {
    expect(bodyMapIdErrors([{ id: 'a', musclemap_ids: [] }, { id: 'b', musclemap_ids: ['front:wings'] }]))
      .toEqual(['a: no body map region ids', 'b: invalid body map region id "front:wings"']);
  });

  it('gives every canonical muscle its own region (no shared regions)', () => {
    expect(Object.keys(CANONICAL_BODY_MAP_IDS)).toEqual([...CANONICAL_MUSCLES]);
    const rows = Object.entries(CANONICAL_BODY_MAP_IDS).map(([id, ids]) => ({ id, musclemap_ids: ids }));
    expect(bodyMapIdErrors(rows)).toEqual([]);
    const owners = new Map<string, string[]>();
    for (const [id, ids] of Object.entries(CANONICAL_BODY_MAP_IDS)) {
      for (const r of ids) owners.set(r, [...(owners.get(r) ?? []), id]);
    }
    expect([...owners.values()].filter((o) => o.length > 1)).toEqual([]);
  });

  it('draws every region for some muscle', () => {
    const used = new Set(Object.values(CANONICAL_BODY_MAP_IDS).flat());
    const drawn = (['front', 'back'] as const).flatMap((v) => BODY_MAP_REGIONS[v].map((r) => `${v}:${r}`));
    expect(drawn.filter((r) => !used.has(r))).toEqual([]);
  });

  it('curated/muscles.json uses exactly the canonical table', () => {
    const actual = Object.fromEntries(
      (muscles as { id: string; musclemap_ids: string[] }[]).map((m) => [m.id, m.musclemap_ids]));
    expect(actual).toEqual(CANONICAL_BODY_MAP_IDS);
  });
});
