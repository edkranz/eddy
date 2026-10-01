import { addDays, localDateOf } from '../lib/zoned';
import type { ProteinState } from '../shared/training-state';
import type { EngineInput } from './types';

const r1 = (n: number): number => Math.round(n * 10) / 10;

/** Calendar arithmetic on a local `YYYY-MM-DD` date (M4's `addDays`). */
export const shiftLocalDate = addDays;

/** The n local dates immediately before `today`, most recent first. */
export function previousLocalDates(today: string, n: number): string[] {
  return Array.from({ length: n }, (_, i) => shiftLocalDate(today, -(i + 1)));
}

/**
 * TrainingState.protein (spec §7.5). Days are local days in the user's time zone, so a 23:30 log counts toward
 * that evening. `avg_7d_g` averages the 7 complete days before today that have at least one log (an unlogged day
 * is "not tracked", not 0 g). `target_g` is null without a positive body weight.
 */
export function proteinSummary(
  input: Pick<EngineInput, 'now' | 'timezone' | 'bodyweightKg' | 'proteinGPerKg' | 'foodLogs'>,
): ProteinState {
  const dayOf = (ms: number) => localDateOf(ms, input.timezone);
  const today = dayOf(input.now);
  const totals = new Map<string, number>();
  for (const log of input.foodLogs) {
    if (!Number.isFinite(log.at) || !Number.isFinite(log.proteinG)) continue;
    const d = dayOf(log.at);
    totals.set(d, (totals.get(d) ?? 0) + log.proteinG);
  }
  const logged = previousLocalDates(today, 7).filter((d) => totals.has(d));
  const avg = logged.length === 0 ? 0 : logged.reduce((sum, d) => sum + (totals.get(d) ?? 0), 0) / logged.length;
  const target = input.bodyweightKg !== null && input.bodyweightKg > 0 ? r1(input.proteinGPerKg * input.bodyweightKg) : null;
  return { today_g: r1(totals.get(today) ?? 0), target_g: target, avg_7d_g: r1(avg) };
}
