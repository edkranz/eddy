import { describe, expect, it } from 'vitest';
import { templateTargets } from '../../src/engine/template-targets';
import type { TemplateDoc } from '../../src/shared/template-doc';

const doc = (items: TemplateDoc['blocks'][number]['items']): TemplateDoc => ({ v: 1, blocks: [{ kind: 'main', items }] });

describe('templateTargets', () => {
  it('takes the newest template containing the exercise, first normal set', () => {
    const older = doc([{ exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 5, reps_max: 5 }] }]);
    const newer = doc([{ exercise_id: 'bench', sets: [
      { type: 'warmup', reps_min: 10, reps_max: 10 },
      { type: 'normal', reps_min: 8, reps_max: 12, rir_target: 1 },
    ] }]);
    const out = templateTargets([
      { startedAt: 1000, exerciseIds: ['bench'], doc: older },
      { startedAt: 2000, exerciseIds: ['bench'], doc: newer },
    ]);
    expect(out.get('bench')).toEqual({ repsMin: 8, repsMax: 12, holdS: null, rirTarget: 1 });
  });

  it('falls through to an older template when the newest does not contain the exercise', () => {
    const older = doc([{ exercise_id: 'squat', sets: [{ type: 'normal', reps_min: 3, reps_max: 5 }] }]);
    const newer = doc([{ exercise_id: 'bench', sets: [{ type: 'normal', reps_min: 8, reps_max: 12 }] }]);
    const out = templateTargets([
      { startedAt: 2000, exerciseIds: ['bench', 'squat'], doc: newer },
      { startedAt: 1000, exerciseIds: ['squat'], doc: older },
    ]);
    expect(out.get('squat')).toEqual({ repsMin: 3, repsMax: 5, holdS: null, rirTarget: null });
  });

  it('copies a lone reps_min or reps_max into the other bound, and reads hold_s', () => {
    const out = templateTargets([
      { startedAt: 1, exerciseIds: ['a', 'b', 'plank'], doc: doc([
        { exercise_id: 'a', sets: [{ type: 'normal', reps_min: 6 }] },
        { exercise_id: 'b', sets: [{ type: 'failure', reps_max: 12 }] },
        { exercise_id: 'plank', sets: [{ type: 'normal', hold_s: 45 }] },
      ]) },
    ]);
    expect(out.get('a')).toMatchObject({ repsMin: 6, repsMax: 6 });
    expect(out.get('b')).toMatchObject({ repsMin: 12, repsMax: 12 });
    expect(out.get('plank')).toEqual({ repsMin: null, repsMax: null, holdS: 45, rirTarget: null });
  });

  it('reads hold_s_max as the loaded-hold cap, and leaves it off when the set has none', () => {
    const out = templateTargets([
      { startedAt: 1, exerciseIds: ['carry', 'plank'], doc: doc([
        { exercise_id: 'carry', sets: [{ type: 'normal', hold_s: 30, hold_s_max: 45 }] },
        { exercise_id: 'plank', sets: [{ type: 'normal', hold_s: 30 }] },
      ]) },
    ]);
    expect(out.get('carry')).toEqual({ repsMin: null, repsMax: null, holdS: 30, holdSMax: 45, rirTarget: null });
    expect(out.get('plank')).not.toHaveProperty('holdSMax');
  });

  it('ignores sources without a doc and items with only warm-up sets', () => {
    const out = templateTargets([
      { startedAt: 2, exerciseIds: ['bench'], doc: null },
      { startedAt: 1, exerciseIds: ['bench'], doc: doc([{ exercise_id: 'bench', sets: [{ type: 'warmup', reps_min: 10 }] }]) },
    ]);
    expect(out.size).toBe(0);
  });
});
