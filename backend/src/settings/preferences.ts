import { z } from 'zod';
import { readSyncedRow, writeSyncedRow } from '../db/server-write';
import { ApiError } from '../lib/errors';
import { isHhMm } from '../lib/zoned';

export const SetPreferencesInput = z.object({
  goals: z.array(z.string().trim().min(1).max(200)).max(20).optional().describe('Replaces the goal list, e.g. ["front lever", "bench 100 kg"]'),
  days_per_week: z.number().int().min(1).max(7).optional(),
  session_minutes: z.number().int().min(10).max(240).optional(),
  notes: z.string().max(4000).optional().describe('Free text for future planning (injuries, schedule, likes)'),
  coach_notes: z.string().max(20000).optional()
    .describe("The coach's standing decisions and athlete profile (markdown). Replaces the whole text: read it first, edit, write it back. Overrides generic planning rules."),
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
  return { preferences: saved.preferences as Record<string, unknown>, preferred_training_time: saved.preferred_training_time as string };
}

/** The user's saved training preferences (user_settings.preferences), or {} when none are stored. */
export async function loadPreferences(db: D1Database, userId: string): Promise<Record<string, unknown>> {
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  const prefs = row && !row.deleted_at ? row.preferences : null;
  return prefs && typeof prefs === 'object' && !Array.isArray(prefs) ? (prefs as Record<string, unknown>) : {};
}
