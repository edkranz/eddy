import { z } from 'zod';
import { getWeeklySchedule } from '../coach/schedule';
import { readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { parseTodayProfile } from '../engine/load';
import { equipmentProfileToday } from '../engine/state';
import { ApiError } from '../lib/errors';
import { isHhMm, isLocalDate, localDateOf } from '../lib/zoned';
import { DEFAULT_TIMEZONE, isTimeZone } from '../plans/settings';
import { listEquipmentProfiles, resolveEquipmentProfile } from '../profiles/service';
import { COACH_NOTES_MAX, coachNotesTooLong, lintCoachNotes } from './coach-notes-lint';
import { applyNotificationPatch, NotificationPrefsPatch, resolveNotificationPrefs, type NotificationPrefs } from './notifications';

/** Same range as the app's Settings → Protein stepper (contracts §16). */
export const PROTEIN_G_PER_KG = { min: 1.2, max: 2.2 } as const;

const Plate = z.object({ kg: z.number().positive().max(100), count: z.number().int().min(0).max(50) }).strict();
const Band = z.object({ color: z.string().trim().min(1).max(40), kg: z.number().positive().max(200) }).strict();

export const UpdateSettingsInput = z.object({
  units: z.enum(['metric', 'imperial']).optional().describe('Display units in the app; storage is always kg'),
  timezone: z.string().min(1).max(64).optional().describe('IANA time zone, e.g. "Australia/Sydney"'),
  sex: z.enum(['male', 'female']).nullable().optional().describe('Used for heart-rate load constants; null clears'),
  birth_year: z.number().int().min(1900).max(new Date().getUTCFullYear() - 5).nullable().optional(),
  training_status: z.enum(['trained', 'untrained']).optional().describe('Scales recovery speed: trained ×0.85 tau, untrained ×1.3'),
  preferred_training_time: z.string().refine(isHhMm, { message: 'must be a 24-hour time in HH:MM form, e.g. 06:30' }).optional(),
  hr_rest: z.number().min(30).max(120).nullable().optional().describe('Resting heart rate (bpm, 30-120)'),
  hr_max: z.number().min(100).max(230).nullable().optional().describe('Max heart rate (bpm, 100-230); null uses 208 - 0.7 x age'),
  protein_g_per_kg: z.number().min(PROTEIN_G_PER_KG.min).max(PROTEIN_G_PER_KG.max).optional()
    .describe(`Daily protein target per kg of body weight (${PROTEIN_G_PER_KG.min}-${PROTEIN_G_PER_KG.max})`),
  bar_kg: z.number().min(0).max(50).optional().describe('Barbell weight used for plate maths'),
  dumbbell_increment_kg: z.number().positive().max(10).optional()
    .describe('Step between the user\'s dumbbells, per dumbbell (default 2). Dumbbell weights are logged as the total of both, so load targets step by twice this'),
  cable_increment_kg: z.number().positive().max(20).nullable().optional()
    .describe('Step between the weights on the cable stack (null = the default 2.5). Cable load targets round to this'),
  machine_increment_kg: z.number().positive().max(20).nullable().optional()
    .describe('Step between the weights on the selectorised machines (null = the default 2.5). Machine load targets round to this'),
  plates: z.array(Plate).max(30).optional().describe('Plates per side of the bar, replaces the list: [{"kg":25,"count":2}, ...]'),
  bands: z.array(Band).max(20).optional().describe('Resistance bands, replaces the list: [{"color":"red","kg":8}, ...]'),
  default_rest_s: z.number().int().min(0).max(900).optional().describe('Default rest timer in seconds (0-900)'),
  preferences: z.record(z.string(), z.unknown()).optional()
    .describe('Merged into the saved preferences (goals, days_per_week, session_minutes, notes, ...); a null value removes that key'),
  notifications: NotificationPrefsPatch.optional()
    .describe('Notification settings patch, deep-merged into get_settings.notifications; a null leaf resets that key to its default. Confirm with the user first'),
});
export type UpdateSettingsInput = z.infer<typeof UpdateSettingsInput>;

const SETTINGS_FIELDS = [
  'units', 'timezone', 'sex', 'birth_year', 'training_status', 'preferred_training_time', 'hr_rest', 'hr_max', 'protein_g_per_kg',
  'bar_kg', 'dumbbell_increment_kg', 'cable_increment_kg', 'machine_increment_kg', 'plates', 'bands', 'default_rest_s', 'preferences', 'today_profile',
] as const;

/** Shown next to the prefs: the server stores them, but whether a notification arrives is up to the phone. */
export const NOTIFICATIONS_NOTE =
  "Delivery also depends on iOS permission and Focus on the user's iPhone, which Eddy's server cannot see.";

export async function requireSettingsRow(db: D1Database, userId: string): Promise<WireRow> {
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', 'user settings not found; open the Eddy app once so it syncs your settings, then retry');
  }
  return row;
}

function objectOr(v: unknown): Record<string, unknown> {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : {};
}

/** Every settings field (wire form) plus today's equipment profile as the engine resolves it. */
export async function settingsView(db: D1Database, userId: string, row: WireRow, now: number) {
  const [profiles, weeklySchedule] = await Promise.all([listEquipmentProfiles(db, userId), getWeeklySchedule(db, userId)]);
  const timezone = typeof row.timezone === 'string' && isTimeZone(row.timezone) ? row.timezone : DEFAULT_TIMEZONE;
  const today = equipmentProfileToday({
    now, timezone,
    equipmentProfiles: profiles.map((p) => ({ id: p.id, defaultWeekdays: p.default_weekdays })),
    todayProfile: parseTodayProfile(row.today_profile == null ? null : JSON.stringify(row.today_profile)),
  });
  const profile = today ? profiles.find((p) => p.id === today.id) : undefined;
  const out: Record<string, unknown> = {};
  for (const f of SETTINGS_FIELDS) out[f] = row[f] ?? null;
  out.preferences = objectOr(row.preferences);
  out.notifications = resolveNotificationPrefs(row.notifications);
  out.notifications_note = NOTIFICATIONS_NOTE;
  return {
    ...out,
    weekly_schedule: weeklySchedule,
    equipment_profile_today: today && profile ? { id: profile.id, name: profile.name, source: today.source } : null,
    updated_at: row.updated_at,
  };
}

export async function getSettings(db: D1Database, userId: string, now: number) {
  return settingsView(db, userId, await requireSettingsRow(db, userId), now);
}

export async function updateSettings(db: D1Database, userId: string, input: UpdateSettingsInput, now: number) {
  const changes = Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined)) as Partial<UpdateSettingsInput>;
  if (Object.keys(changes).length === 0) {
    throw new ApiError(400, 'bad_request', `pass at least one of ${UpdateSettingsInput.keyof().options.join(', ')}`);
  }
  if (changes.timezone !== undefined && !isTimeZone(changes.timezone)) {
    throw new ApiError(400, 'bad_request', `timezone '${changes.timezone}' is not an IANA time zone; use a name like "Australia/Sydney" or "Europe/London"`);
  }
  const row = await requireSettingsRow(db, userId);
  const next: WireRow = { ...row };
  for (const [k, v] of Object.entries(changes)) if (k !== 'preferences' && k !== 'notifications') next[k] = v;
  if (changes.notifications) next.notifications = applyNotificationPatch(row.notifications, changes.notifications);
  if (changes.preferences) {
    // Only a write is capped; stored notes over the cap still read and sync.
    const notes = changes.preferences.coach_notes;
    if (notes !== undefined && notes !== null && typeof notes !== 'string') {
      throw new ApiError(400, 'bad_request', 'preferences.coach_notes must be a string (null removes it)');
    }
    if (typeof notes === 'string' && notes.length > COACH_NOTES_MAX) throw new ApiError(400, 'bad_request', coachNotesTooLong(notes.length));
    const prefs = { ...objectOr(row.preferences) };
    for (const [k, v] of Object.entries(changes.preferences)) {
      if (v === null) delete prefs[k];
      else prefs[k] = v;
    }
    next.preferences = prefs;
  }
  const hrRest = next.hr_rest as number | null;
  const hrMax = next.hr_max as number | null;
  if (hrRest != null && hrMax != null && hrRest >= hrMax) {
    throw new ApiError(400, 'bad_request', `hr_rest (${hrRest}) must be below hr_max (${hrMax})`);
  }
  const saved = await writeSyncedRow(db, userId, 'user_settings', next);
  const view = await settingsView(db, userId, saved, now);
  // A warning never blocks the write; it points at lines that belong in a structured field.
  const written = changes.preferences?.coach_notes;
  return typeof written === 'string' ? { ...view, coach_notes_warnings: lintCoachNotes(written) } : view;
}

/** The user's notification prefs with defaults applied; all defaults when the settings row has not synced yet. */
export async function loadNotificationPrefs(db: D1Database, userId: string): Promise<NotificationPrefs> {
  const row = await readSyncedRow(db, userId, 'user_settings', userId);
  return resolveNotificationPrefs(row && !row.deleted_at ? row.notifications : null);
}

export const SetTodayProfileInput = z.object({
  profile: z.string().min(1).nullable().describe('Equipment profile id or name from list_equipment_profiles; null clears the pick'),
  date: z.string().refine(isLocalDate, { message: 'must be a real local date in YYYY-MM-DD form' }).optional()
    .describe("Local date the pick is for; defaults to today in the user's timezone. There is one pick at a time"),
});
export type SetTodayProfileInput = z.infer<typeof SetTodayProfileInput>;

/** Writes user_settings.today_profile ({ date, profile_id } or null), the synced pick the app shows on Today. */
export async function setTodayEquipmentProfile(db: D1Database, userId: string, input: SetTodayProfileInput, now: number) {
  const row = await requireSettingsRow(db, userId);
  let todayProfile: { date: string; profile_id: string } | null = null;
  if (input.profile !== null) {
    const profile = await resolveEquipmentProfile(db, userId, input.profile);
    const timezone = typeof row.timezone === 'string' && isTimeZone(row.timezone) ? row.timezone : DEFAULT_TIMEZONE;
    todayProfile = { date: input.date ?? localDateOf(now, timezone), profile_id: profile.id };
  }
  const saved = await writeSyncedRow(db, userId, 'user_settings', { ...row, today_profile: todayProfile });
  const view = await settingsView(db, userId, saved, now);
  return { today_profile: todayProfile, equipment_profile_today: view.equipment_profile_today };
}
