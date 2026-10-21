import { describe, expect, it } from 'vitest';
import { type SetRow, parseEquipment, parseEquipmentAlternatives, toEngineExercise, toEngineSet } from '../../src/engine/load';

describe('D1 row mapping', () => {
  it('parses equipment as a JSON array, a bare string, or garbage', () => {
    expect(parseEquipment('["barbell","bench"]')).toEqual(['barbell', 'bench']);
    expect(parseEquipment('dumbbell')).toEqual(['dumbbell']);
    expect(parseEquipment('')).toEqual([]);
    expect(parseEquipment('[1, "cable"]')).toEqual(['cable']);
  });

  it('parses equipment alternatives defensively: anything but an array of string arrays is []', () => {
    expect(parseEquipmentAlternatives('[["ghd"],[],["rings","box"]]')).toEqual([['ghd'], [], ['rings', 'box']]);
    expect(parseEquipmentAlternatives('[["ghd",1]]')).toEqual([]);
    expect(parseEquipmentAlternatives('["ghd"]')).toEqual([]);
    expect(parseEquipmentAlternatives('{"a":1}')).toEqual([]);
    expect(parseEquipmentAlternatives('not json')).toEqual([]);
    expect(parseEquipmentAlternatives('')).toEqual([]);
    expect(parseEquipmentAlternatives(null)).toEqual([]);
    expect(parseEquipmentAlternatives(undefined)).toEqual([]);
  });

  it('maps an exercise row, dropping malformed muscle entries', () => {
    const ex = toEngineExercise({
      id: 'x', name: 'X', category: 'calisthenics', mechanic: 'weird', equipment: '["body only"]',
      tracking_type: 'bodyweight_reps', bw_factor: 0.64, eccentric_heavy: 1, straight_arm: 0,
      muscles: '[{"muscle_id":"chest","role":"primary"},{"muscle_id":"triceps","role":"synergist"},{"role":"primary"}]',
    });
    expect(ex).toEqual({
      id: 'x', name: 'X', category: 'calisthenics', mechanic: null, equipment: ['body only'], equipmentAlternatives: [],
      trackingType: 'bodyweight_reps', bwFactor: 0.64, eccentricHeavy: true, straightArm: false,
      muscles: [{ muscleId: 'chest', role: 'primary' }],
    });
    expect(toEngineExercise({ ...baseExercise, muscles: 'not json' }).muscles).toEqual([]);
    expect(toEngineExercise({ ...baseExercise, equipment_alternatives: '[["ghd"]]' }).equipmentAlternatives).toEqual([['ghd']]);
    expect(toEngineExercise({ ...baseExercise, equipment_alternatives: 'oops' }).equipmentAlternatives).toEqual([]);
  });

  it('maps a set row; completed_at falls back to the workout start', () => {
    const row: SetRow = {
      id: 's', sort: 2, type: 'normal', side: 'left', weight_kg: 20, added_kg: null, assist_kg: null, reps: 10,
      hold_s: null, duration_s: null, distance_m: null, rir: null, rir_estimated: 1, completed_at: null,
      is_max_test: 0, exercise_id: 'e', wex_sort: 3, workout_id: 'w', started_at: '2026-09-29T07:00:00.000Z',
      routine_id: null, planned_workout_id: null,
    };
    const s = toEngineSet(row)!;
    expect(s.at).toBe(Date.parse('2026-09-29T07:00:00.000Z'));
    expect(s.sort).toBe(3002);
    expect(s.side).toBe('left');
    expect(s.rir).toBeNull();
    expect(s.rirEstimated).toBe(true);
    expect(toEngineSet({ ...row, completed_at: '2026-09-29T07:30:00.000Z', side: 'both' }))
      .toMatchObject({ at: Date.parse('2026-09-29T07:30:00.000Z'), side: null });
  });

  it('drops a set whose workout start is malformed and falls back to the start for a malformed completed_at', () => {
    const row: SetRow = {
      id: 's', sort: 0, type: 'normal', side: null, weight_kg: 20, added_kg: null, assist_kg: null, reps: 10,
      hold_s: null, duration_s: null, distance_m: null, rir: 2, rir_estimated: 0, completed_at: 'yesterday',
      is_max_test: 0, exercise_id: 'e', wex_sort: 0, workout_id: 'w', started_at: '2026-09-29T07:00:00.000Z',
      routine_id: null, planned_workout_id: null,
    };
    expect(toEngineSet(row)?.at).toBe(Date.parse('2026-09-29T07:00:00.000Z'));
    expect(toEngineSet({ ...row, started_at: 'not a date' })).toBeNull();
  });
});

const baseExercise = {
  id: 'y', name: 'Y', category: 'strength', mechanic: 'compound', equipment: '[]', tracking_type: 'weight_reps',
  bw_factor: null, eccentric_heavy: 0, straight_arm: 0, muscles: '[]',
};
