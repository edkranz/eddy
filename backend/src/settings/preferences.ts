import { z } from 'zod';
import { readSyncedRow, writeSyncedRow } from '../db/server-write';
import { ApiError } from '../lib/errors';
import { isHhMm } from '../lib/zoned';
import { COACH_NOTES_MAX, coachNotesTooLong, lintCoachNotes } from './coach-notes-lint';

export const SetPreferencesInput = z.object({
  goals: z.array(z.string().trim().min(1).max(200)).max(20).optional().describe('Replaces the goal list, e.g. ["front lever", "bench 100 kg"]'),
  days_per_week: z.number().int().min(1).max(7).optional(),
  session_minutes: z.number().int().min(10).max(240).optional(),
  notes: z.string().max(4000).optional().describe("The athlete's own words about how they want to train, as they said them. Never the coach's judgement (that is coach_notes), and anything with a structured home (schedule, limitations, exercise settings, equipment) goes there instead"),
  coach_notes: z.string().max(COACH_NOTES_MAX, { error: (issue) => coachNotesTooLong(String(issue.input).length) }).optional()
    .describe(`The coach's judgement that has no structured field and no deterministic check (markdown, at most ${COACH_NOTES_MAX} characters). Replaces the whole text: read it first, edit, write it back. Structured settings and Eddy's checks win over it; it adds judgement on top. Per-exercise rules, the weekly schedule, limitations, dated follow-ups and equipment have their own tools; the result lists lines that look like them in coach_notes_warnings.`),
  preferred_training_time: z.string().refine(isHhMm, { message: 'must be a 24-hour time in HH:MM form, e.g. 06:30' }).optional(),
});
export type SetPreferencesInput = z.infer<typeof SetPreferencesInput>;

export async function setTrainingPreferences(db: D1Database, userId: string, input: SetPreferencesInput) {
  const { preferred_training_time, ...prefs } = input;
  const changes = Object.fromEntries(Object.entries(prefs).filter(([, v]) => v !== undefined));
  if (Object.keys(changes).length === 0 && preferred_training_time === undefined) {
    throw new ApiError(400, 'bad_request', 'pass at least one of goals, days_per_week, session_minutes, notes, coach_notes, preferred_training_time');
  }
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', 'user settings not found; open the Eddy app once so it syncs your settings, then retry');
  }
  const current = row.preferences && typeof row.preferences === 'object' && !Array.isArray(row.preferences) ? (row.preferences as Record<string, unknown>) : {};
  const preferences = { ...current, ...changes };
  const saved = await writeSyncedRow(db, userId, 'user_settings', {
    ...row, preferences, preferred_training_time: preferred_training_time ?? row.preferred_training_time,
  });
  const out = { preferences: saved.preferences as Record<string, unknown>, preferred_training_time: saved.preferred_training_time as string };
  // A warning never blocks the write; it points at lines that belong in a structured field.
  return typeof prefs.coach_notes === 'string' ? { ...out, coach_notes_warnings: lintCoachNotes(prefs.coach_notes) } : out;
}

/** The user's saved training preferences (user_settings.preferences), or {} when none are stored. */
export async function loadPreferences(db: D1Database, userId: string): Promise<Record<string, unknown>> {
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  const prefs = row && !row.deleted_at ? row.preferences : null;
  return prefs && typeof prefs === 'object' && !Array.isArray(prefs) ? (prefs as Record<string, unknown>) : {};
}
