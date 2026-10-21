import { describe, expect, it } from 'vitest';
import { runLegSpacingForLegs, runLegSpacingForRun, type LegSessionRef } from '../src/engine/run-spacing';

const H = 3_600_000;
const T = Date.parse('2026-10-05T07:00:00.000Z');
const legs = (at: number, sets = 8): LegSessionRef => ({ start: at, end: at, sets, describe: 'the heavy leg session in plan p1' });

describe('run_leg_spacing (spec 3.4)', () => {
  it('warns about a hard run 23 h from heavy legs, not 25 h', () => {
    const w = runLegSpacingForRun({ at: T + 23 * H, type: 'intervals' }, [legs(T)], 'UTC');
    expect(w).toEqual([{ code: 'run_leg_spacing', message: expect.stringContaining('23.0 h from the heavy leg session in plan p1 (8 hard leg sets)') }]);
    expect(runLegSpacingForRun({ at: T + 25 * H, type: 'intervals' }, [legs(T)], 'UTC')).toEqual([]);
    // Before the leg session counts too.
    expect(runLegSpacingForRun({ at: T - 23 * H, type: 'long' }, [legs(T)], 'UTC')).toHaveLength(1);
    expect(runLegSpacingForRun({ at: T - 25 * H, type: 'long' }, [legs(T)], 'UTC')).toEqual([]);
  });

  it('only counts hard run types and heavy leg sessions', () => {
    for (const type of ['tempo', 'intervals', 'long', 'race'] as const) {
      expect(runLegSpacingForRun({ at: T + H, type }, [legs(T)], 'UTC'), type).toHaveLength(1);
    }
    for (const type of ['easy', 'recovery'] as const) {
      expect(runLegSpacingForRun({ at: T + H, type }, [legs(T)], 'UTC'), type).toEqual([]);
    }
    expect(runLegSpacingForRun({ at: T + H, type: 'tempo' }, [legs(T, 5.5)], 'UTC')).toEqual([]);
  });

  it('measures a logged session from its last set and names the closest one', () => {
    const logged: LegSessionRef = { start: T - 2 * H, end: T - H, sets: 6, describe: 'the heavy leg session logged at Mon' };
    const w = runLegSpacingForRun({ at: T + 22 * H, type: 'tempo' }, [legs(T - 20 * H), logged], 'UTC');
    expect(w[0]!.message).toContain('23.0 h from the heavy leg session logged at Mon');
  });

  it('warns a heavy leg session about the closest hard planned run', () => {
    const runs = [{ id: 'r-easy', at: T + H, type: 'easy' as const }, { id: 'r-tempo', at: T + 23 * H, type: 'tempo' as const }];
    const w = runLegSpacingForLegs({ at: T, legSets: 8 }, runs, 'UTC');
    expect(w).toEqual([{ code: 'run_leg_spacing', message: expect.stringContaining('tempo run (plan r-tempo)') }]);
    expect(w[0]!.message).toContain('23.0 h from this heavy leg session (8 hard leg sets)');
    expect(runLegSpacingForLegs({ at: T, legSets: 8 }, [{ id: 'r', at: T + 25 * H, type: 'race' }], 'UTC')).toEqual([]);
    expect(runLegSpacingForLegs({ at: T, legSets: 3 }, runs, 'UTC')).toEqual([]);
  });
});

describe('run_leg_spacing time source (#34 - Training time per weekday)', () => {
  it('carries projected_at and time_source and names the source, for a run and for the legs', () => {
    const run = runLegSpacingForRun({ at: T + 23 * H, type: 'intervals', timeSource: 'weekly_schedule' }, [legs(T)], 'UTC');
    expect(run).toEqual([{ code: 'run_leg_spacing', message: expect.stringContaining('06:00 (weekly schedule) is 23.0 h'), projected_at: '06:00', time_source: 'weekly_schedule' }]);
    const sessions = runLegSpacingForLegs({ at: T, legSets: 8, timeSource: 'start_time' }, [{ id: 'r', at: T + 23 * H, type: 'tempo' }], 'UTC');
    expect(sessions).toEqual([{
      code: 'run_leg_spacing', projected_at: '07:00', time_source: 'start_time',
      message: expect.stringContaining('(8 hard leg sets), planned at 07:00 (plan start_time).'),
    }]);
  });
});
