import { describe, expect, it } from 'vitest';
import { gtgEvents, gtgRemainingPromptTimes, gtgSessionWarnings, gtgState } from '../src/engine/gtg';
import { computeTrainingState } from '../src/engine/state';
import { GtgStateEntry, TrainingState } from '../src/shared/training-state';
import type { EngineGtgProgram, EngineGtgSet, EnginePlannedSession, FatigueEvent } from '../src/engine/types';
import { HOUR, T0, makeInput } from './engine-gtg-fixtures';

const program = (o: Partial<EngineGtgProgram> = {}): EngineGtgProgram => ({
  id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00',
  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true, ...o,
});
let n = 0;
const done = (at: number, o: Partial<EngineGtgSet> = {}): EngineGtgSet =>
  ({ id: `g${n++}`, at, programId: 'p1', exerciseId: 'pullups', reps: 5, status: 'done', ...o });
// Saturday 07:00 local (AEST) = 2026-10-02T21:00Z, 22h after T0.
const pullSession: EnginePlannedSession = { id: 'plan-1', at: Date.parse('2026-10-02T21:00:00.000Z'), mainExerciseIds: ['pullups'] };
const heavyLats: FatigueEvent = { at: T0, muscleId: 'lats', poolA: 2.5, poolB: 0, hardSets: 0 };

describe('gtgSessionWarnings', () => {
  it('warns when GTG work leaves a main-session muscle under 85%', () => {
    const input = makeInput({ gtgPrograms: [program()] });
    const warnings = gtgSessionWarnings(input, [heavyLats], pullSession);
    expect(warnings).toHaveLength(1);
    expect(warnings[0]).toMatchObject({ programId: 'p1', exerciseId: 'pullups', muscleId: 'lats', projectedSets: 9, recentSets: 0 });
    expect(warnings[0]!.recoveryPct).toBeLessThan(85);
    expect(warnings[0]!.message).toContain('lats');
  });

  it('does not warn when GTG alone keeps the muscle above 85%', () => {
    expect(gtgSessionWarnings(makeInput({ gtgPrograms: [program()] }), [], pullSession)).toEqual([]);
  });

  it('does not warn when the session does not train the GTG muscle', () => {
    const legs = { ...pullSession, mainExerciseIds: ['barbell-squat'] };
    expect(gtgSessionWarnings(makeInput({ gtgPrograms: [program()] }), [heavyLats], legs)).toEqual([]);
  });

  it('does not warn for inactive programs or programs with no recent or upcoming sets', () => {
    expect(gtgSessionWarnings(makeInput({ gtgPrograms: [program({ active: false })] }), [heavyLats], pullSession)).toEqual([]);
    expect(gtgSessionWarnings(makeInput({ gtgPrograms: [program({ weekdays: [] })] }), [heavyLats], pullSession)).toEqual([]);
  });
});

describe('gtgRemainingPromptTimes', () => {
  const iso = (ms: number) => new Date(ms).toISOString();

  it('counts a due prompt as answerable now and re-anchors the rest (rest)', () => {
    // Fri 09:00, nothing logged: the 09:00 prompt is due at now, then 10:00 … 17:00.
    expect(gtgRemainingPromptTimes(program(), T0, pullSession.at, 'Australia/Sydney', []).map(iso)).toEqual([
      '2026-10-01T23:00:00.000Z', '2026-10-02T00:00:00.000Z', '2026-10-02T01:00:00.000Z', '2026-10-02T02:00:00.000Z',
      '2026-10-02T03:00:00.000Z', '2026-10-02T04:00:00.000Z', '2026-10-02T05:00:00.000Z', '2026-10-02T06:00:00.000Z',
      '2026-10-02T07:00:00.000Z',
    ]);
  });

  it('re-spreads what still fits from now (fit_window)', () => {
    // A set at 08:00; at 14:10 the 10:00 prompt is still due: now, then 30 min apart to 17:00.
    const now = T0 + 310 * 60_000;
    expect(gtgRemainingPromptTimes(program({ scheduleMode: 'fit_window' }), now, pullSession.at, 'Australia/Sydney',
      [done(T0 - HOUR)]).map(iso)).toEqual([
      '2026-10-02T04:10:00.000Z', '2026-10-02T04:40:00.000Z', '2026-10-02T05:10:00.000Z', '2026-10-02T05:40:00.000Z',
      '2026-10-02T06:10:00.000Z', '2026-10-02T06:40:00.000Z',
    ]);
  });
});

describe('gtgState', () => {
  it('counts only done sets on the local day, per active program (23:59 counts toward that day)', () => {
    const input = makeInput({
      gtgPrograms: [program(), program({ id: 'p2', exerciseId: 'pushups' }), program({ id: 'p3', active: false })],
      gtgSets: [
        done(Date.parse('2026-10-01T13:59:00.000Z')),           // 23:59 Thu local → yesterday
        done(Date.parse('2026-10-01T14:00:00.000Z')),           // 00:00 Fri local → today
        done(T0 - HOUR, { reps: 6 }),
        done(T0 - HOUR, { status: 'skipped', reps: 0 }),
        done(T0 - HOUR, { programId: 'p2', exerciseId: 'pushups', reps: 8 }),
      ],
    });
    const state = gtgState(input, gtgEvents(input));
    expect(state).toEqual([
      // 09:00's prompt is due at T0 and counts as answerable now; p1 is capped at 9 − 2.
      { program_id: 'p1', exercise_id: 'pullups', sets_today: 2, reps_today: 11, sets_planned: 9, sets_still_fit: 7, warning: null },
      { program_id: 'p2', exercise_id: 'pushups', sets_today: 1, reps_today: 8, sets_planned: 9, sets_still_fit: 8, warning: null },
    ]);
    for (const entry of state) expect(GtgStateEntry.parse(entry)).toEqual(entry);
  });

  it('attaches the warning for a planned session within 48h', () => {
    const input = makeInput({ gtgPrograms: [program()], plannedSessions: [pullSession] });
    const [entry] = gtgState(input, [heavyLats]);
    expect(entry!.warning).toMatch(/lats projected \d+% recovered/);
  });

  it('is what computeTrainingState returns, and the state still parses', () => {
    const input = makeInput({ gtgPrograms: [program()], gtgSets: [done(T0 - HOUR)] });
    const state = computeTrainingState(input);
    expect(state.gtg).toEqual([
      { program_id: 'p1', exercise_id: 'pullups', sets_today: 1, reps_today: 5, sets_planned: 9, sets_still_fit: 8, warning: null },
    ]);
    expect(TrainingState.parse(state).gtg).toEqual(state.gtg);
  });

  it('plans nothing on a day the program does not run', () => {
    const [entry] = gtgState(makeInput({ gtgPrograms: [program({ weekdays: [1] })] }), []);   // T0 is a Friday
    expect(entry).toMatchObject({ sets_planned: 0, sets_still_fit: 0 });
  });
});
