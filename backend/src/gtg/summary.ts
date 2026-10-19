// M8: pure GTG summary for the get_gtg_summary MCP tool.
import { gtgMaxTestDue, gtgPromptTimes, gtgTodayState, suggestRepsPerSet } from '../engine/gtg';
import type { GtgScheduleMode } from '../engine/gtg-schedule';
import type { EngineGtgSet } from '../engine/types';
import { addDays, localDateOf } from '../lib/zoned';
import { toEngineGtgSet, toEngineProgram, type GtgProgramRow, type GtgSetRow, type MaxTestRow } from './repo';

/** How far ahead next_prompt_at looks (the app's Today card uses the same week). */
const NEXT_PROMPT_LOOKAHEAD_MS = 8 * 86_400_000;

export interface GtgDay { date: string; sets: number; reps: number; skipped: number }
export interface GtgMaxTest { reps: number; at: string; source: 'program' | 'workout' }
export interface GtgProgramSummary {
  program_id: string; exercise_id: string; exercise_name: string; reps_per_set: number;
  window_start: string; window_end: string; interval_min: number; weekdays: number[]; active: boolean;
  current_max: number | null; max_tested_at: string | null;
  /** Notifications §9.4: when a manual pause ends (ISO), or null. A past instant reads as null. */
  paused_until: string | null;
  /** Notifications §9.8: how prompts follow the sets actually logged, and fit_window's minimum spacing. */
  schedule_mode: GtgScheduleMode; min_spacing_min: number;
  /** The next prompt of the program's own adaptive schedule (logged sets and the manual pause count; the app's holds
   *  before timed sessions and its workout suppression do not), or null. */
  next_prompt_at: string | null;
  /** Spec §4 C/D: today's planned prompts (the window's grid), how many more sets still fit at the current timing (a
   *  due prompt counts as answerable now), and the prompt still waiting for an answer (ISO), or null. The server has no
   *  session holds: every prompt outside a pause counts as delivered, so due_since is an approximation. */
  planned: number; still_fit: number; due_since: string | null;
  latest_max_test: GtgMaxTest | null; suggested_reps_per_set: number | null;
  /** Spec §6: days between max tests, and whether one is due (none in that time; active and not paused). */
  max_test_interval_days: number; max_test_due: boolean;
  today: GtgDay; days: GtgDay[];
}
export interface GtgSummaryInput {
  now: number; timezone: string; days: number;
  programs: GtgProgramRow[]; sets: GtgSetRow[]; maxTests: MaxTestRow[];
  exerciseNames: Map<string, string>;
}

function dayTotals(date: string, sets: (GtgSetRow & { date: string })[]): GtgDay {
  const onDay = sets.filter((s) => s.date === date);
  const done = onDay.filter((s) => s.status === 'done');
  return { date, sets: done.length, reps: done.reduce((sum, s) => sum + s.reps, 0), skipped: onDay.length - done.length };
}

function nextPromptAt(p: GtgProgramRow, sets: GtgSetRow[], now: number, tz: string): string | null {
  if (!p.active) return null;
  const engineSets = sets.map(toEngineGtgSet).filter((s): s is EngineGtgSet => s !== null);
  const [first] = gtgPromptTimes(toEngineProgram(p), now, now + NEXT_PROMPT_LOOKAHEAD_MS, tz, engineSets);
  return first === undefined ? null : new Date(first).toISOString();
}

/** The later of the program's own max test and the latest one found (program or workout), epoch ms, or null. */
function latestTestAt(p: GtgProgramRow, latest: GtgMaxTest | null): number | null {
  const times = [p.max_tested_at, latest?.at].map((t) => (t ? Date.parse(t) : NaN)).filter(Number.isFinite);
  return times.length > 0 ? Math.max(...times) : null;
}

/** Per program: `days` local-day buckets ending today (oldest first), today's totals and the latest max test. */
export function buildGtgSummary(input: GtgSummaryInput): { timezone: string; programs: GtgProgramSummary[] } {
  const tz = input.timezone;
  const today = localDateOf(input.now, tz);
  const count = Math.max(1, input.days);
  const dates = Array.from({ length: count }, (_, i) => addDays(today, i - count + 1));
  const setsWithDate = input.sets
    .filter((s) => Number.isFinite(Date.parse(s.at)))
    .map((s) => ({ ...s, date: localDateOf(Date.parse(s.at), tz) }));

  const programs = input.programs.filter((p) => p.deleted_at === null).map((p): GtgProgramSummary => {
    const own = setsWithDate.filter((s) => s.program_id === p.id);
    const days = dates.map((date) => dayTotals(date, own));

    const candidates: GtgMaxTest[] = [];
    if (p.current_max !== null && p.max_tested_at !== null) {
      candidates.push({ reps: p.current_max, at: p.max_tested_at, source: 'program' });
    }
    for (const t of input.maxTests) {
      if (t.exercise_id === p.exercise_id) candidates.push({ reps: t.reps, at: t.at, source: 'workout' });
    }
    candidates.sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
    const latest = candidates[0] ?? null;
    const day = gtgTodayState(toEngineProgram(p), input.now, tz,
      own.map(toEngineGtgSet).filter((s): s is EngineGtgSet => s !== null));

    return {
      program_id: p.id, exercise_id: p.exercise_id,
      exercise_name: input.exerciseNames.get(p.exercise_id) ?? p.exercise_id,
      reps_per_set: p.reps_per_set, window_start: p.window_start, window_end: p.window_end,
      interval_min: p.interval_min, weekdays: p.weekdays, active: p.active,
      current_max: p.current_max, max_tested_at: p.max_tested_at,
      paused_until: p.paused_until !== null && Date.parse(p.paused_until) > input.now ? p.paused_until : null,
      schedule_mode: p.schedule_mode, min_spacing_min: p.min_spacing_min,
      next_prompt_at: nextPromptAt(p, own, input.now, tz),
      planned: day.planned, still_fit: day.stillFit, due_since: day.due === null ? null : new Date(day.due).toISOString(),
      latest_max_test: latest,
      suggested_reps_per_set: latest ? suggestRepsPerSet(latest.reps) : null,
      max_test_interval_days: p.max_test_interval_days,
      max_test_due: gtgMaxTestDue(toEngineProgram(p), latestTestAt(p, latest), input.now),
      today: days.at(-1) ?? dayTotals(today, own),
      days,
    };
  });
  return { timezone: tz, programs };
}
