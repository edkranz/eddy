import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { writeSyncedRow } from '../../db/server-write';
import { GTG_MAX_TEST_INTERVAL, suggestRepsPerSet } from '../../engine/gtg';
import { DEFAULT_GTG_SCHEDULE_MODE, GTG_MIN_SPACING, GTG_SCHEDULE_MODES } from '../../engine/gtg-schedule';
import { loadCatalog } from '../../exercises/catalog';
import { requireExercise } from '../../exercises/resolve';
import { getGtgProgram, listGtgPrograms, listGtgSets, listMaxTests, type GtgProgramRow } from '../../gtg/repo';
import { buildGtgSummary } from '../../gtg/summary';
import { ApiError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { addDays, localDateOf, parseHhmm, planStartEpoch } from '../../lib/zoned';
import { loadPlanSettings } from '../../plans/settings';
import { loadNotificationPrefs } from '../../settings/service';
import type { ToolContext } from '../context';
import { run } from '../result';

const HHMM = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'use 24h HH:MM, e.g. 09:00');
const WEEKDAYS = z.array(z.number().int().min(1).max(7)).min(1).max(7)
  .describe('ISO weekdays: 1 = Monday … 7 = Sunday');
const INTERVAL = z.number().int().min(15).max(480);
const REPS = z.number().int().min(1).max(100);
const MAX = z.number().int().min(1).max(500);
const SCHEDULE_MODE = z.enum(GTG_SCHEDULE_MODES);
const SCHEDULE_MODE_HELP =
  'How prompts follow the sets the user logs. "rest" (default): the next prompt comes interval_min after the last logged ' +
  'set (or skip), so a late or early set shifts the rest of the day; the first prompt of the day is window_start; none ' +
  'once the day\'s target (the prompts window/interval give) is done. ' +
  '"fit_window": keeps the day\'s target (the prompts window/interval give) and, after each logged set, spreads the sets ' +
  'still to do evenly to window_end, never closer than min_spacing_min; if they no longer fit, fewer are sent';
const MIN_SPACING = z.number().int().min(GTG_MIN_SPACING.min).max(GTG_MIN_SPACING.max);
const MIN_SPACING_HELP =
  `fit_window only: never prompt closer than this many minutes (the interval, if shorter). Default ${GTG_MIN_SPACING.default}`;
const MAX_TEST_INTERVAL = z.number().int().min(GTG_MAX_TEST_INTERVAL.min).max(GTG_MAX_TEST_INTERVAL.max);
const MAX_TEST_INTERVAL_HELP =
  `Days between max tests (${GTG_MAX_TEST_INTERVAL.min}-${GTG_MAX_TEST_INTERVAL.max}, default ${GTG_MAX_TEST_INTERVAL.default}); ` +
  'get_gtg_summary.max_test_due is true when none was logged in that time and the program is active and not paused';

/** null when valid; otherwise an actionable message. GTG windows never cross midnight (end must be after start). */
export function validateWindow(start: string, end: string): string | null {
  const s = parseHhmm(start);
  const e = parseHhmm(end);
  if (s === null || e === null) return 'window_start and window_end must be 24h HH:MM, e.g. 09:00';
  if (e <= s) return 'window_end must be after window_start on the same day; GTG windows cannot cross midnight';
  return null;
}

const normaliseWeekdays = (days: number[]) => [...new Set(days)].sort((a, b) => a - b);
const bad = (message: string) => new ApiError(400, 'bad_request', message);

const PAUSED_UNTIL = z.union([z.literal('tomorrow'), z.string().datetime({ offset: true })]).nullable().optional()
  .describe('Skip prompts until this ISO instant, or "tomorrow" (next local midnight); null resumes. Does not change active');

/** Notifications §9.4: "tomorrow" → the next local midnight in the user's timezone; an instant must be in the future. */
async function resolvePausedUntil(ctx: ToolContext, value: string | null): Promise<string | null> {
  if (value === null) return null;
  const now = ctx.now();
  if (value === 'tomorrow') {
    const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
    return new Date(planStartEpoch(addDays(localDateOf(now, timezone), 1), '00:00', timezone)).toISOString();
  }
  const at = Date.parse(value);
  if (at <= now) throw bad('paused_until is in the past; pass null to resume');
  return new Date(at).toISOString();
}

function wire(row: GtgProgramRow): Record<string, unknown> {
  return { ...row };
}

async function save(ctx: ToolContext, row: GtgProgramRow): Promise<GtgProgramRow> {
  const written = await writeSyncedRow(ctx.db, ctx.userId, 'gtg_programs', wire(row));
  return { ...row, created_at: written.created_at as string, updated_at: written.updated_at as string };
}

export function registerGtgTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'create_gtg_program',
    {
      title: 'Create a grease-the-groove program',
      description:
        'Create a GTG (grease the groove) program: the app sends prompts about every interval_min minutes inside a daily local window ' +
        '(window_start..window_end, same day) on the given ISO weekdays, and the user logs each set from the notification. ' +
        'schedule_mode decides how prompts follow the sets actually logged: "rest" (default) prompts interval_min after the last set; ' +
        '"fit_window" re-spaces the rest of the day so the day\'s target still fits (min_spacing_min apart at the closest). ' +
        'Keep reps at about 50% of max and never near failure. Estimated max = the higher of the latest max test and the best single ' +
        'set in the last 14 days. A GTG set at or below 60% of it adds light fatigue (role x 0.15) and no weekly volume; above 60% it ' +
        'adds role x E(RIR) with RIR = estimated max - reps, and counts as a hard set at RIR 4 or less. With no max known: role x 0.15, no volume. ' +
        'Provide reps_per_set, or current_max to use 50% of it. An omitted window uses the user\'s new-program defaults ' +
        '(get_settings.notifications.gtg.default_window, 09:00-17:00 every 60 min unless changed). The app schedules prompts on its next open or background refresh.',
      inputSchema: z.object({
        exercise_id: z.string().min(1).describe('Exercise id, e.g. "pullups" or "pushups". Use search_exercises to find ids.'),
        reps_per_set: REPS.optional(),
        current_max: MAX.optional().describe('Latest max reps; sets max_tested_at to now'),
        window_start: HHMM.optional(),
        window_end: HHMM.optional(),
        interval_min: INTERVAL.optional(),
        weekdays: WEEKDAYS.default([1, 2, 3, 4, 5]),
        active: z.boolean().default(true),
        schedule_mode: SCHEDULE_MODE.default(DEFAULT_GTG_SCHEDULE_MODE).describe(SCHEDULE_MODE_HELP),
        min_spacing_min: MIN_SPACING.default(GTG_MIN_SPACING.default).describe(MIN_SPACING_HELP),
        max_test_interval_days: MAX_TEST_INTERVAL.default(GTG_MAX_TEST_INTERVAL.default).describe(MAX_TEST_INTERVAL_HELP),
      }),
    },
    async (args) =>
      run(async () => {
        const exercise = requireExercise(args.exercise_id, await loadCatalog(ctx.db, ctx.userId));
        const defaults = (await loadNotificationPrefs(ctx.db, ctx.userId)).gtg.default_window;
        const window = {
          start: args.window_start ?? defaults.start,
          end: args.window_end ?? defaults.end,
          interval: args.interval_min ?? defaults.interval_min,
        };
        const windowError = validateWindow(window.start, window.end);
        if (windowError) throw bad(windowError);
        if (args.reps_per_set === undefined && args.current_max === undefined) {
          throw bad('provide reps_per_set, or current_max so Eddy can use 50% of the max');
        }
        const now = new Date(ctx.now()).toISOString();
        const program = await save(ctx, {
          id: uuidv7(), exercise_id: exercise.id,
          reps_per_set: args.reps_per_set ?? suggestRepsPerSet(args.current_max as number),
          window_start: window.start, window_end: window.end, interval_min: window.interval,
          weekdays: normaliseWeekdays(args.weekdays), active: args.active,
          current_max: args.current_max ?? null, max_tested_at: args.current_max !== undefined ? now : null, paused_until: null,
          schedule_mode: args.schedule_mode, min_spacing_min: args.min_spacing_min,
          max_test_interval_days: args.max_test_interval_days,
          created_at: now, updated_at: now, deleted_at: null,
        });
        return {
          program,
          note: `Created GTG for ${exercise.name}. The app schedules prompts on its next open or background refresh.`,
        };
      }),
  );

  server.registerTool(
    'update_gtg_program',
    {
      title: 'Update a grease-the-groove program',
      description:
        'Change a GTG program. Setting current_max records a max test (max_tested_at = now) and returns suggested_reps_per_set ' +
        '(50% of max) WITHOUT changing reps_per_set; confirm with the user, then call again with reps_per_set. ' +
        'current_max also feeds the engine\'s RIR estimate for GTG sets (a higher set logged in the last 14 days overrides it). ' +
        'Set paused_until to skip prompts for a while (an ISO instant, or "tomorrow" for the next local midnight; null resumes), ' +
        'schedule_mode ("rest" or "fit_window") and min_spacing_min to change how prompts follow logged sets, ' +
        'active=false to stop the program until it is turned back on, deleted=true to remove.',
      inputSchema: z.object({
        program_id: z.string().min(1),
        reps_per_set: REPS.optional(),
        current_max: MAX.optional(),
        window_start: HHMM.optional(),
        window_end: HHMM.optional(),
        interval_min: INTERVAL.optional(),
        weekdays: WEEKDAYS.optional(),
        active: z.boolean().optional(),
        paused_until: PAUSED_UNTIL,
        schedule_mode: SCHEDULE_MODE.optional().describe(SCHEDULE_MODE_HELP),
        min_spacing_min: MIN_SPACING.optional().describe(MIN_SPACING_HELP),
        max_test_interval_days: MAX_TEST_INTERVAL.optional().describe(MAX_TEST_INTERVAL_HELP),
        deleted: z.boolean().optional(),
      }),
    },
    async (args) =>
      run(async () => {
        const existing = await getGtgProgram(ctx.db, ctx.userId, args.program_id);
        if (!existing) {
          throw new ApiError(404, 'not_found', `program '${args.program_id}' not found; call get_gtg_summary to list program ids`);
        }
        const now = new Date(ctx.now()).toISOString();
        const next: GtgProgramRow = {
          ...existing,
          reps_per_set: args.reps_per_set ?? existing.reps_per_set,
          window_start: args.window_start ?? existing.window_start,
          window_end: args.window_end ?? existing.window_end,
          interval_min: args.interval_min ?? existing.interval_min,
          weekdays: args.weekdays ? normaliseWeekdays(args.weekdays) : existing.weekdays,
          active: args.active ?? existing.active,
          current_max: args.current_max ?? existing.current_max,
          max_tested_at: args.current_max !== undefined ? now : existing.max_tested_at,
          paused_until: args.paused_until === undefined ? existing.paused_until : await resolvePausedUntil(ctx, args.paused_until),
          schedule_mode: args.schedule_mode ?? existing.schedule_mode,
          min_spacing_min: args.min_spacing_min ?? existing.min_spacing_min,
          max_test_interval_days: args.max_test_interval_days ?? existing.max_test_interval_days,
          deleted_at: args.deleted ? now : existing.deleted_at,
        };
        const windowError = validateWindow(next.window_start, next.window_end);
        if (windowError) throw bad(windowError);
        const program = await save(ctx, next);
        const suggested = args.current_max !== undefined ? suggestRepsPerSet(args.current_max) : null;
        return {
          program,
          suggested_reps_per_set: suggested,
          note: suggested !== null && args.reps_per_set === undefined
            ? `Max recorded. Suggest ${suggested} reps per set (currently ${program.reps_per_set}); confirm with the user before changing it.`
            : args.deleted ? 'Deleted.'
              : program.paused_until && args.paused_until !== undefined ? `Paused until ${program.paused_until}; the app skips prompts before then.`
                : 'Updated.',
        };
      }),
  );

  server.registerTool(
    'get_gtg_summary',
    {
      title: 'Grease-the-groove summary',
      description:
        "GTG programs with done sets, reps and skips per local day (the user's timezone, oldest first, ending today), paused_until (a manual pause, or null), " +
        'schedule_mode and min_spacing_min, next_prompt_at (the program\'s own adaptive schedule from the sets logged so far and any pause; ' +
        'the app may also hold prompts before timed sessions or during a workout), ' +
        'planned (prompts today\'s window gives), still_fit (how many more sets fit today at the current timing, counting a due prompt as answerable now), ' +
        'due_since (the prompt still waiting for an answer, or null; the server has no session holds, so it treats every prompt outside a pause as delivered and due_since is an approximation), ' +
        'the latest max test (from the program or a workout set marked as a max test) and suggested_reps_per_set (50% of it), ' +
        'max_test_interval_days and max_test_due (no max test in that many days, active and not paused: plan a max test).',
      inputSchema: z.object({ days: z.number().int().min(1).max(60).default(7) }),
      annotations: { readOnlyHint: true },
    },
    async (args) =>
      run(async () => {
        const now = ctx.now();
        const [programs, sets, maxTests, settings, catalog] = await Promise.all([
          listGtgPrograms(ctx.db, ctx.userId),
          listGtgSets(ctx.db, ctx.userId, new Date(now - (args.days + 1) * 86_400_000).toISOString()),
          listMaxTests(ctx.db, ctx.userId),
          loadPlanSettings(ctx.db, ctx.userId),
          loadCatalog(ctx.db, ctx.userId),
        ]);
        const exerciseNames = new Map([...catalog.values()].map((e) => [e.id, e.name]));
        return buildGtgSummary({ now, timezone: settings.timezone, days: args.days, programs, sets, maxTests, exerciseNames });
      }),
  );
}
