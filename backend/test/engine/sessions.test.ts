import { describe, expect, it } from 'vitest';
import { exerciseSessions } from '../../src/engine/sessions';
import { buildInput } from './fixture-input';

describe('exerciseSessions', () => {
  const input = buildInput({
    now: '2026-09-30T08:00:00.000Z',
    exercises: [{ id: 'bench', muscles: [{ muscleId: 'chest', role: 'primary' }] }],
    sets: [
      { id: 'b2', workoutId: 'w2', workoutStartedAt: '2026-09-29T07:00:00.000Z', at: '2026-09-29T07:20:00.000Z', exerciseId: 'bench', sort: 2, reps: 8 },
      { id: 'b1', workoutId: 'w2', workoutStartedAt: '2026-09-29T07:00:00.000Z', at: '2026-09-29T07:10:00.000Z', exerciseId: 'bench', sort: 1, reps: 9 },
      { id: 'b0', workoutId: 'w2', workoutStartedAt: '2026-09-29T07:00:00.000Z', exerciseId: 'bench', sort: 0, type: 'warmup' },
      { id: 'a1', workoutId: 'w1', workoutStartedAt: '2026-09-25T07:00:00.000Z', exerciseId: 'bench', sort: 0, reps: 10 },
      { id: 'wu', workoutId: 'w0', workoutStartedAt: '2026-09-20T07:00:00.000Z', exerciseId: 'bench', sort: 0, type: 'warmup' },
      { id: 'fx', workoutId: 'w3', workoutStartedAt: '2026-09-30T09:00:00.000Z', exerciseId: 'bench', sort: 0, reps: 5 },
      { id: 'sq', workoutId: 'w2', workoutStartedAt: '2026-09-29T07:00:00.000Z', exerciseId: 'squat', sort: 0, reps: 5 },
    ],
  });

  it('groups non-warm-up sets by workout, oldest session first, sets in time order', () => {
    const sessions = exerciseSessions(input.sets, 'bench', input.now);
    expect(sessions.map((s) => s.workoutId)).toEqual(['w1', 'w2']); // w0 only warm-ups, w3 in the future
    expect(sessions[1]!.sets.map((s) => s.id)).toEqual(['b1', 'b2']);
    expect(sessions[1]!.lastAt).toBe(Date.parse('2026-09-29T07:20:00.000Z'));
  });
});
