import { describe, expect, it } from 'vitest';
import { buildGtgSummary } from '../src/gtg/summary';
import type { GtgProgramRow, GtgSetRow } from '../src/gtg/repo';

const NOW = Date.parse('2026-10-01T23:00:00.000Z'); // Fri 2 Oct 09:00 Sydney
const program: GtgProgramRow = {
  id: 'p1', exercise_id: 'pullups', reps_per_set: 5, window_start: '09:00', window_end: '17:00',
  interval_min: 60, weekdays: [1, 2, 3, 4, 5], active: true, current_max: 10,
  max_tested_at: '2026-09-20T00:00:00.000Z', paused_until: null, schedule_mode: 'rest', min_spacing_min: 30, created_at: '2026-09-01T00:00:00.000Z',
  updated_at: '2026-09-20T00:00:00.000Z', deleted_at: null,
};
const set = (id: string, at: string, o: Partial<GtgSetRow> = {}): GtgSetRow =>
  ({ id, program_id: 'p1', exercise_id: 'pullups', reps: 5, status: 'done', at, ...o });

describe('buildGtgSummary', () => {
  it('buckets sets by local day and reports today', () => {
    const summary = buildGtgSummary({
      now: NOW, timezone: 'Australia/Sydney', days: 3, programs: [program], maxTests: [],
      exerciseNames: new Map([['pullups', 'Pullups']]),
      sets: [
        set('a', '2026-09-30T23:30:00.000Z'),                              // Thu local
        set('b', '2026-10-01T13:59:00.000Z', { reps: 4 }),                 // Thu 23:59 local
        set('c', '2026-10-01T14:00:00.000Z', { reps: 6 }),                 // Fri 00:00 local
        set('d', '2026-10-01T22:00:00.000Z', { status: 'skipped', reps: 0 }),
      ],
    });
    const p = summary.programs[0]!;
    expect(summary.timezone).toBe('Australia/Sydney');
    expect(p.exercise_name).toBe('Pullups');
    expect(p.days).toEqual([
      { date: '2026-09-30', sets: 0, reps: 0, skipped: 0 },
      { date: '2026-10-01', sets: 2, reps: 9, skipped: 0 },
      { date: '2026-10-02', sets: 1, reps: 6, skipped: 1 },
    ]);
    expect(p.today).toEqual({ date: '2026-10-02', sets: 1, reps: 6, skipped: 1 });
  });

  it('uses the most recent max test (program or workout) for the suggestion', () => {
    const base = { now: NOW, timezone: 'Australia/Sydney', days: 1, programs: [program], sets: [], exerciseNames: new Map<string, string>() };
    const fromProgram = buildGtgSummary({ ...base, maxTests: [{ exercise_id: 'pullups', reps: 14, at: '2026-09-10T00:00:00.000Z' }] });
    expect(fromProgram.programs[0]!.latest_max_test).toEqual({ reps: 10, at: '2026-09-20T00:00:00.000Z', source: 'program' });
    expect(fromProgram.programs[0]!.suggested_reps_per_set).toBe(5);

    const fromWorkout = buildGtgSummary({ ...base, maxTests: [{ exercise_id: 'pullups', reps: 13, at: '2026-09-28T00:00:00.000Z' }] });
    expect(fromWorkout.programs[0]!.latest_max_test).toEqual({ reps: 13, at: '2026-09-28T00:00:00.000Z', source: 'workout' });
    expect(fromWorkout.programs[0]!.suggested_reps_per_set).toBe(7);
    expect(fromWorkout.programs[0]!.exercise_name).toBe('pullups');
  });

  it('returns null suggestion without any max test', () => {
    const noMax = { ...program, current_max: null, max_tested_at: null };
    const s = buildGtgSummary({ now: NOW, timezone: 'Australia/Sydney', days: 1, programs: [noMax], sets: [], maxTests: [], exerciseNames: new Map() });
    expect(s.programs[0]!.latest_max_test).toBeNull();
    expect(s.programs[0]!.suggested_reps_per_set).toBeNull();
  });

  it('reports the schedule mode and the next prompt of the adaptive schedule', () => {
    const base = { now: NOW, timezone: 'Australia/Sydney', days: 1, maxTests: [], exerciseNames: new Map<string, string>() };
    // Nothing logged today: the grid's next prompt after 09:00 is 10:00.
    const grid = buildGtgSummary({ ...base, programs: [program], sets: [] }).programs[0]!;
    expect(grid.schedule_mode).toBe('rest');
    expect(grid.min_spacing_min).toBe(30);
    expect(grid.next_prompt_at).toBe('2026-10-02T00:00:00.000Z');
    // A set at 09:30 (rest-based): the next prompt is 10:30, not 10:00.
    const late = buildGtgSummary({ ...base, now: NOW + 40 * 60_000, programs: [program], sets: [set('a', '2026-10-01T23:30:00.000Z')] });
    expect(late.programs[0]!.next_prompt_at).toBe('2026-10-02T00:30:00.000Z');
    // Fit the window: 9 sets 09:00–17:00, one done at 09:30 → 8 more spread to 17:00 (56 min 15 s apart, floored).
    const fit = buildGtgSummary({
      ...base, now: NOW + 40 * 60_000, programs: [{ ...program, schedule_mode: 'fit_window' }], sets: [set('a', '2026-10-01T23:30:00.000Z')],
    });
    expect(fit.programs[0]!.schedule_mode).toBe('fit_window');
    expect(fit.programs[0]!.next_prompt_at).toBe('2026-10-02T00:26:00.000Z');
    expect(buildGtgSummary({ ...base, programs: [{ ...program, active: false }], sets: [] }).programs[0]!.next_prompt_at).toBeNull();
  });
});
