import { describe, expect, it } from 'vitest';
import { EQUIPMENT as DATA_EQUIPMENT } from '../../data/src/vocab';
import { EQUIPMENT, normaliseEquipment } from '../src/shared/vocab';

describe('equipment vocabulary', () => {
  it('matches data/src/vocab.ts', () => {
    expect([...EQUIPMENT]).toEqual([...DATA_EQUIPMENT]);
  });
  it('normalises names, drops bodyweight and dedupes in vocabulary order', () => {
    expect(normaliseEquipment(['Pull-up bar', 'dumbbells', 'bodyweight', 'barbell', 'Barbell', 'dip bars'])).toEqual(['barbell', 'dumbbell', 'pull_up_bar', 'dip_bars']);
  });
  it('suggests close names for unknown equipment', () => {
    expect(() => normaliseEquipment(['kettlebel'])).toThrow(/unknown equipment 'kettlebel'; did you mean 'kettlebell'/);
  });
});
