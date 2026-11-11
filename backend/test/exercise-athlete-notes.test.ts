import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { athleteNoteIsNew } from '../src/shared/exercise-settings';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';
import { callJson, connectDirect } from './mcp-harness';
import { insertWorkout, seedTestExercises, setUserSettings } from './m4-fixtures';

const T0 = '2026-10-21T09:00:00.000Z';
const T1 = '2026-10-21T10:00:00.000Z';
const NOTE = 'Slight knee bend, controlled swing on the way down; will tighten form once this gets easier.';

function row(id: string, exerciseId: string, extra: Record<string, unknown> = {}) {
  return { table: 'user_exercise_settings', row: { id, exercise_id: exerciseId, created_at: T0, updated_at: T1, ...extra } };
}

type Settings = { athlete_note: string | null; athlete_note_at: string | null; athlete_note_new: boolean };

describe('athlete form notes (#43)', () => {
  it('syncs the standing note both ways and rejects an over-long one', async () => {
    const { userId } = await createTestUser();
    const id = uuidv7();
    const res = await applyChanges(env.DB, userId, [row(id, 'pullups', { athlete_note: NOTE, athlete_note_at: T1 })]);
    expect(res).toEqual({ applied: 1, rejected: [] });
    const pulled = (await pullChanges(env.DB, userId, 0)).changes.find((c) => c.table === 'user_exercise_settings');
    expect(pulled!.row).toMatchObject({ athlete_note: NOTE, athlete_note_at: T1, athlete_note_ack_at: null });

    const long = await applyChanges(env.DB, userId, [row(uuidv7(), 'dips', { athlete_note: 'x'.repeat(1001) })]);
    expect(long.applied).toBe(0);
    expect(long.rejected[0]!.reason).toBe('invalid_exercise_settings');
  });

  it('knows when a note is new', () => {
    expect(athleteNoteIsNew({ athleteNote: null })).toBe(false);
    expect(athleteNoteIsNew({ athleteNote: 'a', athleteNoteAt: T0, athleteNoteAckAt: null })).toBe(true);
    expect(athleteNoteIsNew({ athleteNote: 'a', athleteNoteAt: T0, athleteNoteAckAt: T1 })).toBe(false);
    expect(athleteNoteIsNew({ athleteNote: 'a', athleteNoteAt: T1, athleteNoteAckAt: T0 })).toBe(true);
  });

  it('shows the note to the coach, who can acknowledge then clear it', async () => {
    const { userId } = await createTestUser();
    const ex = await seedTestExercises(userId);
    await applyChanges(env.DB, userId, [row(uuidv7(), ex.bench, { athlete_note: NOTE, athlete_note_at: T1 })]);
    const client = await connectDirect(userId);

    const before = await callJson<{ exercise_settings: Settings[] }>(client, 'get_exercise_settings', { exercise_id: ex.bench });
    expect(before.exercise_settings[0]).toMatchObject({ athlete_note: NOTE, athlete_note_new: true });

    const acked = await callJson<{ settings: Settings }>(client, 'set_exercise_settings', { exercise_id: ex.bench, acknowledge_athlete_note: true });
    expect(acked.settings).toMatchObject({ athlete_note: NOTE, athlete_note_new: false });
    const state = await callJson<{ exercise_settings: Settings[] }>(client, 'get_training_state');
    expect(state.exercise_settings[0]).toMatchObject({ athlete_note: NOTE, athlete_note_new: false });

    const cleared = await callJson<{ settings: unknown; deleted?: boolean }>(client, 'set_exercise_settings', { exercise_id: ex.bench, clear_athlete_note: true });
    expect(cleared).toEqual({ settings: null, deleted: true });
  });

  it('lists the note on the exercise in get_training_state', async () => {
    const { userId } = await createTestUser();
    const ex = await seedTestExercises(userId);
    const client = await connectDirect(userId);
    await setUserSettings(userId, { timezone: 'UTC' });
    await insertWorkout(userId, {
      startedAt: new Date(Date.now() - 2 * 3_600_000).toISOString(), exerciseId: ex.bench, sets: [{ reps: 8, rir: 2 }, { reps: 8, rir: 2 }],
    });
    await applyChanges(env.DB, userId, [row(uuidv7(), ex.bench, { athlete_note: NOTE, athlete_note_at: T1 })]);
    const state = await callJson<{ exercises_next: { exercise_id: string; athlete_note?: { text: string; new: boolean } }[] }>(client, 'get_training_state');
    expect(state.exercises_next.find((e) => e.exercise_id === ex.bench)?.athlete_note).toMatchObject({ text: NOTE, new: true });
  });
});
