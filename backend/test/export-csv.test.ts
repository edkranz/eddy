import { describe, expect, it } from 'vitest';
import { buildWorkoutsCsv, csvText, formatHevyTime, type ExportRow } from '../src/export/csv';
import { parseHevyCsv } from '../src/import/hevy/parse';

const HEADER =
  '"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe","rir","added_kg","assist_kg","side"';

function row(overrides: Partial<ExportRow>): ExportRow {
  return {
    workout_id: 'w1', title: 'Push', started_at: '2026-09-01T22:00:00.000Z', ended_at: '2026-09-01T23:05:00.000Z',
    notes: null, workout_exercise_id: 'we1', exercise_title: 'Bench Press', superset: null, exercise_notes: null,
    set_type: 'normal', side: null, weight_kg: 100, added_kg: null, assist_kg: null, reps: 5, hold_s: null,
    duration_s: null, distance_m: null, rir: 2, rir_estimated: 0, ...overrides,
  };
}

describe('formatHevyTime', () => {
  it('formats in the user timezone with Hevy month names', () => {
    expect(formatHevyTime('2026-09-01T22:00:00.000Z', 'Australia/Sydney')).toBe('2 Sep 2026, 08:00');
    expect(formatHevyTime('2026-09-01T14:05:00.000Z', 'Australia/Sydney')).toBe('2 Sep 2026, 00:05');
    expect(formatHevyTime('2026-12-31T23:59:00.000Z', 'UTC')).toBe('31 Dec 2026, 23:59');
  });
});

describe('buildWorkoutsCsv', () => {
  it('writes the header and one line per set with 0-based set_index per exercise', () => {
    const csv = buildWorkoutsCsv([
      row({ weight_kg: 100, reps: 5, rir: 2 }),
      row({ weight_kg: 100, reps: 5, rir: null }),
      row({ workout_exercise_id: 'we2', exercise_title: 'Dips', weight_kg: null, added_kg: 10, reps: 8, rir: 1, set_type: 'drop' }),
    ], 'Australia/Sydney');
    const lines = csv.trimEnd().split('\n');
    expect(lines[0]).toBe(HEADER);
    expect(lines[1]).toBe('"Push","2 Sep 2026, 08:00","2 Sep 2026, 09:05","","Bench Press","","",0,"normal",100,5,,,8,2,,,""');
    expect(lines[2]).toBe('"Push","2 Sep 2026, 08:00","2 Sep 2026, 09:05","","Bench Press","","",1,"normal",100,5,,,,,,,""');
    expect(lines[3]).toBe('"Push","2 Sep 2026, 08:00","2 Sep 2026, 09:05","","Dips","","",0,"dropset",10,8,,,9,1,10,,""');
  });

  it('leaves rpe blank for estimated RIR and maps holds, distance and side', () => {
    const csv = buildWorkoutsCsv([
      row({ rir: 2, rir_estimated: 1 }),
      row({ workout_exercise_id: 'we2', exercise_title: 'Plank', weight_kg: null, reps: null, hold_s: 45, rir: null }),
      row({ workout_exercise_id: 'we3', exercise_title: 'Run', weight_kg: null, reps: null, distance_m: 1234, duration_s: 360, rir: null }),
      row({ workout_exercise_id: 'we4', exercise_title: 'Split Squat', side: 'left', set_type: 'negative' }),
    ], 'UTC');
    const lines = csv.trimEnd().split('\n');
    expect(lines[1]).toContain(',0,"normal",100,5,,,,2,,,""');
    expect(lines[2]).toContain(',0,"normal",,,,45,,,,,""');
    expect(lines[3]).toContain(',0,"normal",,,1.234,360,,,,,""');
    expect(lines[4]).toContain(',0,"normal",100,5,,,8,2,,,"left"');
  });

  it('escapes commas, quotes, newlines and formula prefixes', () => {
    expect(csvText('Push, "heavy"\nday')).toBe('"Push, ""heavy""\nday"');
    expect(csvText('=HYPERLINK("x")')).toBe('"\'=HYPERLINK(""x"")"');
    expect(csvText('+1')).toBe('"\'+1"');
    expect(csvText('-cmd')).toBe('"\'-cmd"');
    expect(csvText('@SUM(A1)')).toBe('"\'@SUM(A1)"');
    expect(csvText(null)).toBe('""');
    const csv = buildWorkoutsCsv([row({ title: 'A, "B"', exercise_title: '=cmd' })], 'UTC');
    expect(csv.split('\n')[1]).toMatch(/^"A, ""B""",.*"'=cmd"/);
  });

  it('returns only the header for no rows', () => {
    expect(buildWorkoutsCsv([], 'UTC')).toBe(`${HEADER}\n`);
  });
});

describe('export to M1 Hevy importer round trip', () => {
  it('re-imports with the same times, exercises, set types, loads and RPE', () => {
    const csv = buildWorkoutsCsv([
      row({ weight_kg: 100, reps: 5, rir: 2 }),
      row({ set_type: 'warmup', weight_kg: 60, reps: 10, rir: null }),
      row({ workout_exercise_id: 'we2', exercise_title: 'Dips', weight_kg: null, added_kg: 10, reps: 8, rir: 1, set_type: 'drop' }),
      row({ workout_exercise_id: 'we3', exercise_title: 'Run', weight_kg: null, reps: null, distance_m: 1234, duration_s: 360, rir: null }),
    ], 'Australia/Sydney');
    const [w, ...rest] = parseHevyCsv(csv, 'Australia/Sydney');
    expect(rest).toEqual([]);
    expect(w).toMatchObject({ title: 'Push', start_time: '2026-09-01T22:00:00.000Z', end_time: '2026-09-01T23:05:00.000Z' });
    expect(w!.exercises.map((e) => e.hevy_name)).toEqual(['Bench Press', 'Dips', 'Run']);
    expect(w!.exercises[0]!.sets.map((s) => [s.type, s.weight_kg, s.reps, s.rpe])).toEqual([
      ['normal', 100, 5, 8],
      ['warmup', 60, 10, null],
    ]);
    expect(w!.exercises[1]!.sets[0]).toMatchObject({ type: 'drop', weight_kg: 10, reps: 8, rpe: 9 });
    expect(w!.exercises[2]!.sets[0]).toMatchObject({ distance_m: 1234, duration_s: 360 });
  });
});
