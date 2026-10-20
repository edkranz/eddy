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
  it('knows the new equipment and its synonyms', () => {
    expect(normaliseEquipment(['power rack', 'Step', 'TRX'])).toEqual(['squat_rack', 'box', 'suspension_trainer']);
    expect(normaliseEquipment(['Power-Rack', 'plyo box', 'Hyperextension', '45 degree bench', 'Glute-Ham', 'Landmine', 'Sled', 'Trap bar', 'suspension'])).toEqual([
      'squat_rack', 'box', 'back_extension_bench', 'ghd', 'landmine', 'sled', 'trap_bar', 'suspension_trainer',
    ]);
    expect(normaliseEquipment(['racks', 'steps'])).toEqual(['squat_rack', 'box']);
  });
  it('suggests close names for unknown equipment', () => {
    expect(() => normaliseEquipment(['kettlebel'])).toThrow(/unknown equipment 'kettlebel'; did you mean 'kettlebell'/);
  });
});
