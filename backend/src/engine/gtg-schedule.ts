// Adaptive grease-the-groove schedule (notifications spec §9.8). Pure. The iOS app runs the same algorithm in
// `ios/Eddy/Core/GTG/GTGSchedule.swift`; both test suites run `ios/EddyTests/Fixtures/gtg-schedule-cases.json`, so the
// app's notifications and the engine's prompt projection (gtg_fatigue) agree. The day state (a due prompt, how many sets
// still fit) is shared the same way. Change both and the fixture together.
import { isoWeekday, parseHhmm, planStartEpoch, wallTimeToEpoch } from '../lib/zoned';

export const GTG_SCHEDULE_MODES = ['rest', 'fit_window'] as const;
export type GtgScheduleMode = (typeof GTG_SCHEDULE_MODES)[number];
export const DEFAULT_GTG_SCHEDULE_MODE: GtgScheduleMode = 'rest';

/** `gtg_programs.min_spacing_min`: fit_window never spaces prompts closer than this (or the interval, if shorter). */
export const GTG_MIN_SPACING = { min: 10, max: 240, default: 30 } as const;

const MINUTE = 60_000;

/** The schedule fields of a program (EngineGtgProgram has them all). */
export interface GtgScheduleProgram {
  windowStart: string;
  windowEnd: string;
  intervalMin: number;
  weekdays: number[];
  scheduleMode?: GtgScheduleMode | string | null;
  minSpacingMin?: number | null;
}

/** A logged answer to the program on the day: a done set or a skip, from any source. */
export interface GtgAnswer {
  at: number;
  status: 'done' | 'skipped';
}

export interface GtgDaySchedule {
  /** The day's prompt instants, ascending (past ones included; callers filter by time). */
  prompts: number[];
  /** Prompts the window's wall-clock grid gives that day (window_start + n × interval ≤ window_end). */
  target: number;
  /** Done sets that day. */
  done: number;
  /** fit_window only: sets of the target that no longer fit at the minimum spacing. */
  short: number;
}

const EMPTY: GtgDaySchedule = { prompts: [], target: 0, done: 0, short: 0 };

export function scheduleModeOf(program: GtgScheduleProgram): GtgScheduleMode {
  return program.scheduleMode === 'fit_window' ? 'fit_window' : 'rest';
}

/** The stored minimum spacing, clamped to the valid range (default when missing). */
export function minSpacingOf(program: GtgScheduleProgram): number {
  const m = program.minSpacingMin;
  if (typeof m !== 'number' || !Number.isFinite(m)) return GTG_MIN_SPACING.default;
  return Math.min(GTG_MIN_SPACING.max, Math.max(GTG_MIN_SPACING.min, Math.round(m)));
}

const floorMinute = (t: number) => Math.floor(t / MINUTE) * MINUTE;

/**
 * The wall-clock grid on local `date`: window_start, +interval … ≤ window_end. Nonexistent DST wall times are skipped;
 * repeated ones fire once (first occurrence). Empty on a day the program does not run or for an invalid window.
 */
export function gtgGrid(program: GtgScheduleProgram, date: string, tz: string): number[] {
  const start = parseHhmm(program.windowStart);
  const end = parseHhmm(program.windowEnd);
  if (start === null || end === null || end <= start || !(program.intervalMin > 0)) return [];
  if (!program.weekdays.includes(isoWeekday(date))) return [];
  const out: number[] = [];
  for (let minute = start; minute <= end; minute += program.intervalMin) {
    const t = wallTimeToEpoch(date, minute, tz);
    if (t !== null) out.push(t);
  }
  return out;
}

/**
 * One local day's prompts for a program, given that day's answers (done or skipped sets of the program, any source).
 *
 * - No answer yet that day: the wall-clock grid, in both modes.
 * - `rest`: one interval after the latest answer, then every interval, inside [window_start, window_end]. Nothing once
 *   the target is done.
 * - `fit_window`: the target is the grid's count. The sets still to do (target − done) are spread evenly from the
 *   latest answer (or window_start, if it came before the window) to window_end, the last one at window_end. When that
 *   would put them closer than min(min_spacing_min, interval_min), they come at that spacing instead and `short`
 *   counts the ones that no longer fit. Nothing once the target is done.
 *
 * Anchored prompts are floored to the whole minute. Window bounds of an anchored day follow `planStartEpoch` (a DST-gap
 * time moves forward); spacing is real elapsed time.
 */
export function gtgDaySchedule(program: GtgScheduleProgram, date: string, tz: string, answers: readonly GtgAnswer[]): GtgDaySchedule {
  const grid = gtgGrid(program, date, tz);
  if (grid.length === 0) return EMPTY;
  const target = grid.length;
  const done = answers.filter((a) => a.status === 'done').length;
  if (answers.length === 0) return { prompts: grid, target, done, short: 0 };

  const anchor = Math.max(...answers.map((a) => a.at));
  const open = planStartEpoch(date, program.windowStart, tz);
  const close = planStartEpoch(date, program.windowEnd, tz);

  if (scheduleModeOf(program) === 'rest') {
    // The day's GTG is done: no prompt for a set past the target.
    if (done >= target) return { prompts: [], target, done, short: 0 };
    const step = program.intervalMin * MINUTE;
    const prompts: number[] = [];
    for (let k = 1; ; k++) {
      const t = floorMinute(anchor + k * step);
      if (t > close) break;
      if (t >= open) prompts.push(t);
    }
    return { prompts, target, done, short: 0 };
  }

  const remaining = target - done;
  if (remaining <= 0) return { prompts: [], target, done, short: 0 };
  const from = Math.max(anchor, open);
  const span = close - from;
  if (span <= 0) return { prompts: [], target, done, short: remaining };
  const gap = Math.min(minSpacingOf(program), program.intervalMin) * MINUTE;
  const prompts: number[] = [];
  if (span >= remaining * gap) {
    for (let k = 1; k <= remaining; k++) prompts.push(floorMinute(from + Math.floor((k * span) / remaining)));
  } else {
    for (let k = 1; from + k * gap <= close; k++) prompts.push(floorMinute(from + k * gap));
  }
  return { prompts, target, done, short: remaining - prompts.length };
}

export interface GtgDayState {
  /** The on-time projection: `gtgDaySchedule`, unchanged. */
  schedule: GtgDaySchedule;
  /** The prompt waiting for an answer: the earliest delivered prompt after the latest answer, while the window is open. */
  due: number | null;
  /** Prompts after now; while one is due, re-anchored as if it were answered now. */
  upcoming: number[];
  /** The grid's count (the target). */
  planned: number;
  done: number;
  /** Sets that can still happen today at the current timing (a due prompt counts as answerable now), ≤ planned − done. */
  stillFit: number;
  /** fit_window: sets that no longer fit, re-anchored while a prompt is due. */
  short: number;
}

const EMPTY_STATE: GtgDayState = { schedule: EMPTY, due: null, upcoming: [], planned: 0, done: 0, stillFit: 0, short: 0 };

/** The server's delivery filter: a prompt inside a manual pause is never sent. It knows no session holds. */
export function gtgDeliveredOutsidePause(pausedUntil: number | null | undefined): (t: number) => boolean {
  return (t) => pausedUntil == null || t >= pausedUntil;
}

/**
 * One local day's state at `now` (spec §4 D: a due prompt holds until it is answered). `answers` are the day's answers up
 * to now. `isDelivered` says whether a projected prompt was actually sent (holds, pauses and workouts are the caller's).
 */
export function gtgDayState(
  program: GtgScheduleProgram, date: string, tz: string, answers: readonly GtgAnswer[], now: number,
  isDelivered: (t: number) => boolean = () => true,
): GtgDayState {
  const schedule = gtgDaySchedule(program, date, tz, answers);
  if (schedule.target === 0) return EMPTY_STATE;
  const close = planStartEpoch(date, program.windowEnd, tz);
  const latest = answers.length > 0 ? Math.max(...answers.map((a) => a.at)) : -Infinity;
  const due = now <= close ? schedule.prompts.find((p) => p <= now && p > latest && isDelivered(p)) ?? null : null;
  const re = due === null ? schedule : gtgDaySchedule(program, date, tz, [...answers, { at: now, status: 'done' }]);
  const upcoming = re.prompts.filter((p) => p > now);
  const stillFit = Math.min((due === null ? 0 : 1) + upcoming.length, Math.max(0, schedule.target - schedule.done));
  return { schedule, due, upcoming, planned: schedule.target, done: schedule.done, stillFit, short: re.short };
}

/**
 * Notifications §9.3: does answer `y` (to the prompt at `y.promptAt`, logged at `y.at`) answer a prompt that `x`, an
 * earlier-stored live set of the same program, already answered? Every logged set restarts the adaptive schedule, so a
 * prompt can only be answered until the next set is logged:
 * - `x` answered a prompt too: the two prompt-to-answer spans overlap (the same prompt, or two devices showing
 *   different prompts for one slot because one had not synced the other's set yet);
 * - `x` has no prompt (Today, the Live Activity, MCP): it was logged after y's prompt and before y's answer.
 */
export function gtgAnswersConflict(
  y: { promptAt: number; at: number },
  x: { promptAt: number | null; at: number },
): boolean {
  if (x.promptAt === null) return y.promptAt <= x.at && x.at <= y.at;
  return x.promptAt <= y.at && y.promptAt <= x.at;
}
