// Notification settings (docs/superpowers/specs/2026-10-06-notifications-design.md §5.1). The server only validates,
// stores and returns these prefs; the iOS app computes and schedules every notification from them.
import { z } from 'zod';
import { ApiError } from '../lib/errors';
import { isHhMm, parseHhmm } from '../lib/zoned';

/**
 * Ranges of the numeric prefs. The app's Notifications screen uses the same bounds for its steppers (the iOS
 * `NotificationPrefs.Range` mirror), so a value Claude sets is always one the screen can show.
 */
export const NOTIFICATION_RANGES = {
  'workout_reminders.default_remind_before_min': [0, 1440],
  'workout_reminders.snooze_min': [5, 120],
  'live_workout.rest_alert_lead_s': [0, 30],
  'live_workout.rest_adjust_s': [5, 60],
  'live_workout.finished_dismiss_min': [0, 240],
  'gtg.pause_lead_h': [1, 12],
  'gtg.resume_after_h': [0, 12],
  'gtg.snooze_min': [5, 60],
  'gtg.horizon_h': [12, 72],
  'gtg.default_window.interval_min': [15, 480],
} as const satisfies Record<string, readonly [number, number]>;
type RangeKey = keyof typeof NOTIFICATION_RANGES;

const int = (key: RangeKey) => {
  const [min, max] = NOTIFICATION_RANGES[key];
  return z.number().int(`must be a whole number ${min}-${max}`).min(min, `must be ${min}-${max}`).max(max, `must be ${min}-${max}`);
};
const HhMm = z.string().refine(isHhMm, { message: 'must be a 24-hour time HH:MM, e.g. 09:00' });
export const REST_ALERTS = ['sound', 'silent', 'off'] as const;

const DefaultWindow = z.object({
  start: HhMm.default('09:00'),
  end: HhMm.default('17:00'),
  interval_min: int('gtg.default_window.interval_min').default(60),
}).loose().superRefine((w, ctx) => {
  const s = parseHhmm(w.start);
  const e = parseHhmm(w.end);
  if (s !== null && e !== null && e <= s) {
    ctx.addIssue({ code: 'custom', path: ['end'], message: 'must be after start on the same day; GTG windows cannot cross midnight' });
  }
});

/**
 * The stored shape with defaults. Every field has a default, unknown keys are kept (a newer app may add fields
 * without an older one dropping them), and `null` for the whole column means "all defaults".
 */
export const NotificationPrefs = z.object({
  v: z.literal(1).default(1),
  /** Master switch (account level). */
  enabled: z.boolean().default(true),
  workout_reminders: z.object({
    enabled: z.boolean().default(true),
    /** Pre-fills the app's "Time and reminder…" editor for a plan with no reminder; a plan's remind_before_min wins. */
    default_remind_before_min: int('workout_reminders.default_remind_before_min').default(30),
    /** The reminder's "In N min" action. */
    snooze_min: int('workout_reminders.snooze_min').default(15),
  }).loose().prefault({}),
  plan_ready: z.object({ enabled: z.boolean().default(true) }).loose().prefault({}),
  live_workout: z.object({
    live_activity: z.boolean().default(true),
    rest_alert: z.enum(REST_ALERTS).default('sound'),
    /** Rest-over breaks through Focus (Time Sensitive) when the build has the entitlement. */
    time_sensitive: z.boolean().default(true),
    /** Seconds before the rest ends that the rest-over alert fires (0 = when it ends). */
    rest_alert_lead_s: int('live_workout.rest_alert_lead_s').default(0),
    /** Seconds the Live Activity's +/- rest buttons add or remove. */
    rest_adjust_s: int('live_workout.rest_adjust_s').default(15),
    /** Minutes the finished-workout Live Activity stays on the lock screen (0 = it ends with the workout). */
    finished_dismiss_min: int('live_workout.finished_dismiss_min').default(0),
    /** A ticked set that beats the exercise's best: a toast in the app, a notification when ticked from the lock screen. */
    personal_records: z.boolean().default(true),
  }).loose().prefault({}),
  gtg: z.object({
    enabled: z.boolean().default(true),
    live_activity: z.boolean().default(true),
    /** "4 sets (20 reps) today" in the prompt body. */
    show_progress: z.boolean().default(true),
    /** Device-computed holds before timed planned sessions on the same muscles (§9.5). */
    pause_before_sessions: z.boolean().default(true),
    /** Hold prompts this many hours before a timed session. */
    pause_lead_h: int('gtg.pause_lead_h').default(4),
    /** Prompts resume this many hours after the session's start time. */
    resume_after_h: int('gtg.resume_after_h').default(2),
    /** A plan carrying a gtg_fatigue warning for the program holds its prompts from the start of that day. */
    fatigue_hold_all_day: z.boolean().default(true),
    /** One passive "GTG held …" note when a hold starts. */
    notify_pauses: z.boolean().default(false),
    snooze_min: int('gtg.snooze_min').default(15),
    /** How far ahead the app schedules prompts (iOS caps pending notifications at 64). */
    horizon_h: int('gtg.horizon_h').default(72),
    /** Prefills new programs in the app and create_gtg_program's omitted window. */
    default_window: DefaultWindow.prefault({}),
    /** Rest days and planned runs §5: no GTG prompts, snoozes or GTG day Live Activity on dates with a rest plan. */
    pause_on_rest_days: z.boolean().default(false),
  }).loose().prefault({}),
  max_tests: z.object({
    /** Saturday 09:00 local: "Max tests due" when get_training_state.max_tests has a due lift. */
    weekend_reminder: z.boolean().default(true),
  }).loose().prefault({}),
}).loose();
export type NotificationPrefs = z.infer<typeof NotificationPrefs>;

/** The prefs with defaults applied. Invalid stored leaves (from an older or broken writer) fall back to their default. */
export function resolveNotificationPrefs(raw: unknown): NotificationPrefs {
  let candidate: unknown = isObject(raw) ? structuredClone(raw) : {};
  for (let attempt = 0; attempt < 32; attempt++) {
    const parsed = NotificationPrefs.safeParse(candidate);
    if (parsed.success) return parsed.data;
    for (const issue of parsed.error.issues) {
      // Drop the failing leaf; when it is already gone (a cross-field refinement), drop its parent instead.
      for (let n = issue.path.length; n >= 0; n--) if (removePath(candidate, issue.path.slice(0, n))) break;
      if (issue.path.length === 0) candidate = {};
    }
  }
  return NotificationPrefs.parse({});
}

/** Sync validator: null, or an object whose known fields are valid (unknown keys are allowed). */
export function validNotificationsColumn(v: unknown): boolean {
  return v === null || (isObject(v) && NotificationPrefs.safeParse(v).success);
}

const nullable = <T extends z.ZodType>(s: T) => s.nullable().optional();
const rangeDescription = (key: RangeKey) => `${NOTIFICATION_RANGES[key][0]}-${NOTIFICATION_RANGES[key][1]}`;

/**
 * update_settings `notifications` input: a deep-partial, strict patch. It is deep-merged into the stored prefs, and a
 * null leaf resets that key to its default.
 */
export const NotificationPrefsPatch = z.object({
  /** Accepted so get_settings.notifications can be sent back whole with one change; it never changes the version. */
  v: z.literal(1).optional().describe('Prefs version from get_settings; optional'),
  enabled: nullable(z.boolean()).describe('Master switch for every Eddy notification on every device'),
  workout_reminders: z.object({
    enabled: nullable(z.boolean()).describe('Reminders for planned workouts that carry start_time and remind_before_min'),
    default_remind_before_min: nullable(int('workout_reminders.default_remind_before_min'))
      .describe(`Minutes before start the app's plan editor suggests for a new reminder (${rangeDescription('workout_reminders.default_remind_before_min')}); never overrides a plan's remind_before_min`),
    snooze_min: nullable(int('workout_reminders.snooze_min')).describe(`The reminder's "In N min" action (${rangeDescription('workout_reminders.snooze_min')})`),
  }).strict().optional(),
  plan_ready: z.object({
    enabled: nullable(z.boolean()).describe("Notify when Claude writes today's or tomorrow's plan"),
  }).strict().optional(),
  live_workout: z.object({
    live_activity: nullable(z.boolean()).describe('Lock-screen Live Activity during workouts'),
    rest_alert: nullable(z.enum(REST_ALERTS)).describe('Rest-over alert: sound, silent (banner only) or off'),
    time_sensitive: nullable(z.boolean()).describe('Rest-over breaks through Focus when iOS allows it'),
    rest_alert_lead_s: nullable(int('live_workout.rest_alert_lead_s')).describe(`Seconds before the rest ends to alert (${rangeDescription('live_workout.rest_alert_lead_s')})`),
    rest_adjust_s: nullable(int('live_workout.rest_adjust_s')).describe(`Seconds the Live Activity rest buttons add or remove (${rangeDescription('live_workout.rest_adjust_s')})`),
    finished_dismiss_min: nullable(int('live_workout.finished_dismiss_min')).describe(`Minutes the finished-workout Live Activity stays (${rangeDescription('live_workout.finished_dismiss_min')}; 0 = it ends with the workout)`),
    personal_records: nullable(z.boolean()).describe('Celebrate personal records during workouts: an in-app toast, or a notification when the set is ticked from the lock screen'),
  }).strict().optional(),
  gtg: z.object({
    enabled: nullable(z.boolean()).describe('GTG prompts on every device'),
    live_activity: nullable(z.boolean()).describe("Lock-screen GTG summary for the day"),
    show_progress: nullable(z.boolean()).describe("Today's sets and reps in each prompt"),
    pause_before_sessions: nullable(z.boolean()).describe('Hold prompts on the same muscles before planned workouts that have a start_time'),
    pause_lead_h: nullable(int('gtg.pause_lead_h')).describe(`Hours before a timed session that prompts stop (${rangeDescription('gtg.pause_lead_h')})`),
    resume_after_h: nullable(int('gtg.resume_after_h')).describe(`Hours after the session's start that prompts resume (${rangeDescription('gtg.resume_after_h')})`),
    fatigue_hold_all_day: nullable(z.boolean()).describe('A plan flagged gtg_fatigue holds that program from the start of its day'),
    notify_pauses: nullable(z.boolean()).describe('Send one quiet note when prompts are held'),
    snooze_min: nullable(int('gtg.snooze_min')).describe(`Snooze length (${rangeDescription('gtg.snooze_min')})`),
    horizon_h: nullable(int('gtg.horizon_h')).describe(`Hours of prompts the app schedules ahead (${rangeDescription('gtg.horizon_h')})`),
    pause_on_rest_days: nullable(z.boolean()).describe('No GTG prompts on dates that have a rest plan (programs and logging stay available)'),
    default_window: z.object({
      start: nullable(HhMm),
      end: nullable(HhMm),
      interval_min: nullable(int('gtg.default_window.interval_min')),
    }).strict().optional().describe('Window that new GTG programs start with'),
  }).strict().optional(),
  max_tests: z.object({
    weekend_reminder: nullable(z.boolean()).describe('Saturday 09:00 local reminder when a lift the athlete opted into max-testing is due (default on)'),
  }).strict().optional(),
}).strict();
export type NotificationPrefsPatch = z.infer<typeof NotificationPrefsPatch>;

/**
 * Deep-merges `patch` into the stored prefs (null leaf → default), validates and returns the full prefs to store. The
 * base is the resolved prefs, so an invalid stored leaf (from an older writer or a narrowed range) falls back to its
 * default instead of failing a patch that never touched it.
 */
export function applyNotificationPatch(stored: unknown, patch: NotificationPrefsPatch): NotificationPrefs {
  const merged = mergePatch(resolveNotificationPrefs(stored), patch as Record<string, unknown>);
  const parsed = NotificationPrefs.safeParse(merged);
  if (!parsed.success) {
    const issue = parsed.error.issues[0]!;
    throw new ApiError(400, 'bad_request', `notifications.${issue.path.join('.')} ${issue.message}`);
  }
  return parsed.data;
}

function mergePatch(target: Record<string, unknown>, patch: Record<string, unknown>): Record<string, unknown> {
  for (const [k, v] of Object.entries(patch)) {
    if (v === undefined) continue;
    if (v === null) delete target[k];
    else if (isObject(v)) target[k] = mergePatch(isObject(target[k]) ? target[k] : {}, v);
    else target[k] = v;
  }
  return target;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

/** Deletes the value at `path` inside `root`; false when there was nothing to delete. */
function removePath(root: unknown, path: readonly PropertyKey[]): boolean {
  if (path.length === 0) return false;
  let node: unknown = root;
  for (const key of path.slice(0, -1)) {
    if (!isObject(node)) return false;
    node = node[key as string];
  }
  const last = path.at(-1) as string;
  if (!isObject(node) || !Object.hasOwn(node, last)) return false;
  delete node[last];
  return true;
}
