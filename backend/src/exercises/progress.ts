/**
 * Pure per-exercise progress: e1RM series, best set per workout, PRs, weekly volume.
 * The Swift mirror is ios/Eddy/Features/History/Logic/ProgressCalculator.swift; both are tested against
 * backend/src/engine/__fixtures__/progress.json. Change both together.
 */
import {
  bodyweightAt, e1rm, effectiveLoad, isE1rmEligible, round1,
  type BodyweightPoint, type E1rm, type EffectiveLoad, type SetType, type TrackingType,
} from '../engine/e1rm';
import { localWeekStart } from '../engine/week';

export interface ProgressSet {
  setId: string;
  workoutId: string;
  startedAt: string;
  type: SetType;
  weightKg: number | null;
  addedKg: number | null;
  assistKg: number | null;
  reps: number | null;
  holdS: number | null;
  rir: number | null;
}

export interface ProgressInput {
  trackingType: TrackingType;
  bwFactor: number | null;
  timezone: string;
  bodyweights: BodyweightPoint[];
  sets: ProgressSet[];
}

export type PrKind = 'heaviest_weight' | 'best_e1rm' | 'best_volume_set' | 'longest_hold' | 'most_reps_at_weight';

export interface PrRecord {
  kind: PrKind;
  value: number;
  at: string;
  workout_id: string;
  set_id: string;
  weight_kg: number | null;
  reps: number | null;
  hold_s: number | null;
}

export interface BestSet {
  at: string;
  workout_id: string;
  set_id: string;
  weight_kg: number | null;
  reps: number | null;
  hold_s: number | null;
  e1rm: number | null;
}

export interface E1rmPoint { at: string; value: number; approximate: boolean }
export interface VolumePoint { week: string; kg: number }

export interface ProgressResult {
  e1rm: E1rmPoint[];
  best_sets: BestSet[];
  prs: PrRecord[];
  volume: VolumePoint[];
}

interface Enriched {
  set: ProgressSet;
  estimate: E1rm | null;
  load: EffectiveLoad | null;
  key: number | null;
  index: number;
}

export function weightKey(set: ProgressSet, trackingType: TrackingType): number | null {
  switch (trackingType) {
    case 'weight_reps':
    case 'reps_per_side':
      return set.weightKg;
    case 'bodyweight_reps':
      return (set.addedKg ?? 0) - (set.assistKg ?? 0);
    default:
      return null;
  }
}

function isHoldTracking(t: TrackingType): boolean {
  return t === 'hold' || t === 'hold_per_side';
}

/** First item with the strictly highest score wins ties. */
function argmax<T>(items: readonly T[], score: (item: T) => number): T | null {
  let best: T | null = null;
  let bestScore = -Infinity;
  for (const item of items) {
    const s = score(item);
    if (s > bestScore) {
      best = item;
      bestScore = s;
    }
  }
  return best;
}

const roundKey = (k: number): number => Math.round(k * 100) / 100;
const volumeOf = (e: Enriched): number => (e.load?.kg ?? 0) * (e.set.reps ?? 0);

function fallbackScore(e: Enriched, hold: boolean): number {
  if (hold) return e.set.holdS ?? 0;
  if (e.load && e.set.reps) return e.load.kg * e.set.reps;
  return e.set.reps ?? 0;
}

function record(kind: PrKind, value: number, e: Enriched): PrRecord {
  return {
    kind, value, at: e.set.startedAt, workout_id: e.set.workoutId, set_id: e.set.setId,
    weight_kg: e.key, reps: e.set.reps, hold_s: e.set.holdS,
  };
}

function personalRecords(enriched: readonly Enriched[]): PrRecord[] {
  const eligible = enriched.filter((e) => isE1rmEligible(e.set.type));
  const prs: PrRecord[] = [];

  const heaviest = argmax(eligible.filter((e) => (e.key ?? 0) > 0), (e) => e.key ?? 0);
  if (heaviest && heaviest.key != null) prs.push(record('heaviest_weight', heaviest.key, heaviest));

  const bestE1rm = argmax(eligible.filter((e) => e.estimate !== null), (e) => e.estimate?.value ?? 0);
  if (bestE1rm?.estimate) prs.push(record('best_e1rm', round1(bestE1rm.estimate.value), bestE1rm));

  const bestVolume = argmax(eligible.filter((e) => e.load !== null && (e.set.reps ?? 0) > 0), volumeOf);
  if (bestVolume) prs.push(record('best_volume_set', round1(volumeOf(bestVolume)), bestVolume));

  const longest = argmax(eligible.filter((e) => (e.set.holdS ?? 0) > 0), (e) => e.set.holdS ?? 0);
  if (longest && longest.set.holdS != null) prs.push(record('longest_hold', longest.set.holdS, longest));

  const candidates = eligible
    .filter((e) => e.key !== null && (e.set.reps ?? 0) > 0)
    .sort((a, b) => {
      const ka = roundKey(a.key ?? 0);
      const kb = roundKey(b.key ?? 0);
      if (ka !== kb) return kb - ka;
      const ra = a.set.reps ?? 0;
      const rb = b.set.reps ?? 0;
      if (ra !== rb) return rb - ra;
      return a.index - b.index;
    });
  let bestReps = 0;
  for (const e of candidates) {
    const reps = e.set.reps ?? 0;
    if (reps > bestReps) {
      bestReps = reps;
      prs.push(record('most_reps_at_weight', reps, e));
    }
  }
  return prs;
}

export function computeProgress(input: ProgressInput): ProgressResult {
  const weights = [...input.bodyweights].sort((a, b) => a.at - b.at);
  const hold = isHoldTracking(input.trackingType);

  const ordered = input.sets
    .map((set, i) => ({ set, i, t: Date.parse(set.startedAt) }))
    .sort((a, b) => a.t - b.t || a.i - b.i);

  const enriched: Enriched[] = ordered.map(({ set, t }, index) => {
    const ctx = { trackingType: input.trackingType, bwFactor: input.bwFactor, bodyweightKg: bodyweightAt(weights, t) };
    return {
      set,
      estimate: e1rm(set, ctx),
      load: set.type === 'warmup' ? null : effectiveLoad(set, ctx),
      key: weightKey(set, input.trackingType),
      index,
    };
  });

  const groups = new Map<string, Enriched[]>();
  for (const e of enriched) {
    const g = groups.get(e.set.workoutId);
    if (g) g.push(e);
    else groups.set(e.set.workoutId, [e]);
  }

  const e1rmPoints: E1rmPoint[] = [];
  const bestSets: BestSet[] = [];
  for (const [workoutId, group] of groups) {
    const eligible = group.filter((e) => isE1rmEligible(e.set.type));
    const first = eligible[0];
    if (!first) continue;
    const byE1rm = argmax(eligible.filter((e) => e.estimate !== null), (e) => e.estimate?.value ?? 0);
    if (byE1rm?.estimate) {
      e1rmPoints.push({ at: first.set.startedAt, value: round1(byE1rm.estimate.value), approximate: byE1rm.estimate.approximate });
    }
    const best = byE1rm ?? argmax(eligible, (e) => fallbackScore(e, hold)) ?? first;
    bestSets.push({
      at: first.set.startedAt, workout_id: workoutId, set_id: best.set.setId,
      weight_kg: best.key, reps: best.set.reps, hold_s: best.set.holdS,
      e1rm: best.estimate ? round1(best.estimate.value) : null,
    });
  }

  const weekly = new Map<string, number>();
  for (const e of enriched) {
    if (e.set.type === 'warmup' || !e.load || !e.set.reps || e.set.reps <= 0) continue;
    const week = localWeekStart(e.set.startedAt, input.timezone);
    weekly.set(week, (weekly.get(week) ?? 0) + e.load.kg * e.set.reps);
  }
  const volume = [...weekly.entries()]
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([week, kg]) => ({ week, kg: round1(kg) }));

  return { e1rm: e1rmPoints, best_sets: bestSets, prs: personalRecords(enriched), volume };
}
