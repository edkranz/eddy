import { daysBetween, localDateOf } from '../lib/zoned';
import type { ExerciseSettings } from '../shared/exercise-settings';
import type { MaxTestEntry } from '../shared/training-state';
import { e1rm, effectiveLoad, type LoadContext } from './e1rm';
import type { EngineExercise, EngineSet } from './types';

export interface MaxTestsOptions {
  /** The user's IANA zone: "N days since" counts local calendar days. */
  timezone: string;
  exercises?: ReadonlyMap<string, EngineExercise>;
  bodyweightKg?: number | null;
}

const round1 = (v: number) => Math.round(v * 10) / 10;

/**
 * Spec §6: lifts the athlete opted into (exercise setting `max_test_interval_days`), the newest max-test set of each and
 * whether the next one is due. A test is due once `interval_days` local calendar days have passed since the last one
 * (or there is none). Sets whose entry is excluded from trends (#41 - Exclude from trends) are not a test. Warm-ups
 * and sets after `now` are ignored. The engine loads 8 weeks of sets, the longest interval, so an older test reads as
 * "never tested", which is also due.
 */
export function maxTestsState(
  settings: ReadonlyMap<string, ExerciseSettings>, sets: readonly EngineSet[], now: number, opts: MaxTestsOptions,
): MaxTestEntry[] {
  const { timezone } = opts;
  const newest = new Map<string, EngineSet>();
  for (const s of sets) {
    if (!s.isMaxTest || s.excludeFromTrends || s.type === 'warmup' || s.at > now) continue;
    const cur = newest.get(s.exerciseId);
    if (!cur || s.at > cur.at || (s.at === cur.at && s.sort > cur.sort)) newest.set(s.exerciseId, s);
  }
  const today = localDateOf(now, timezone);
  const out: MaxTestEntry[] = [];
  for (const row of [...settings.values()].sort((a, b) => a.exerciseId.localeCompare(b.exerciseId))) {
    const interval = row.maxTestIntervalDays;
    if (interval === null) continue;
    const set = newest.get(row.exerciseId);
    if (!set) {
      out.push({ exercise_id: row.exerciseId, interval_days: interval, last_tested_at: null, last: null, due: true });
      continue;
    }
    const ex = opts.exercises?.get(row.exerciseId);
    const ctx: LoadContext = { trackingType: ex?.trackingType ?? 'weight_reps', bwFactor: ex?.bwFactor ?? null, bodyweightKg: opts.bodyweightKg ?? null };
    const est = e1rm(set, ctx);
    // The load that was moved: the logged weight, else the effective load (body weight plus added, minus assist).
    const loadKg = set.weightKg ?? effectiveLoad(set, ctx)?.kg ?? null;
    out.push({
      exercise_id: row.exerciseId,
      interval_days: interval,
      last_tested_at: new Date(set.at).toISOString(),
      // A max hold has no reps (reps is 0) and carries hold_s instead.
      last: {
        weight_kg: loadKg === null ? null : round1(loadKg), reps: set.reps ?? 0, e1rm: est === null ? null : round1(est.value),
        ...(set.holdS != null ? { hold_s: set.holdS } : {}),
      },
      due: daysBetween(localDateOf(set.at, timezone), today) >= interval,
    });
  }
  return out;
}
