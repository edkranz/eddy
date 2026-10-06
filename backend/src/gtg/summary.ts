// M8: pure GTG summary for the get_gtg_summary MCP tool.
import { suggestRepsPerSet } from '../engine/gtg';
import { addDays, localDateOf } from '../lib/zoned';
import type { GtgProgramRow, GtgSetRow, MaxTestRow } from './repo';

export interface GtgDay { date: string; sets: number; reps: number; skipped: number }
export interface GtgMaxTest { reps: number; at: string; source: 'program' | 'workout' }
export interface GtgProgramSummary {
  program_id: string; exercise_id: string; exercise_name: string; reps_per_set: number;
  window_start: string; window_end: string; interval_min: number; weekdays: number[]; active: boolean;
  current_max: number | null; max_tested_at: string | null;
  /** Notifications §9.4: when a manual pause ends (ISO), or null. A past instant reads as null. */
  paused_until: string | null;
  latest_max_test: GtgMaxTest | null; suggested_reps_per_set: number | null;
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

    return {
      program_id: p.id, exercise_id: p.exercise_id,
      exercise_name: input.exerciseNames.get(p.exercise_id) ?? p.exercise_id,
      reps_per_set: p.reps_per_set, window_start: p.window_start, window_end: p.window_end,
      interval_min: p.interval_min, weekdays: p.weekdays, active: p.active,
      current_max: p.current_max, max_tested_at: p.max_tested_at,
      paused_until: p.paused_until !== null && Date.parse(p.paused_until) > input.now ? p.paused_until : null,
      latest_max_test: latest,
      suggested_reps_per_set: latest ? suggestRepsPerSet(latest.reps) : null,
      today: days.at(-1) ?? dayTotals(today, own),
      days,
    };
  });
  return { timezone: tz, programs };
}
