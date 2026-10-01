import { fmtMeasure, fmtNum, type MeasurementCriterionT, type SetCriterion } from '../shared/skills';
import type { SkillSet } from './types';


export interface SessionScore {
  at: number;
  /** 0..1, capped per set at the target. */
  pct: number;
  met: boolean;
  summary: string;
  /** Uncapped score used for improvement and trend (sets: mean value/target; measurements: signed value). */
  raw: number;
}
export type SessionResult = Omit<SessionScore, 'at'>;

/** Integer 0..100 for display; 100 is reserved for a met criterion. */
export function pctOf(s: { pct: number; met: boolean }): number {
  return s.met ? 100 : Math.max(0, Math.min(99, Math.round(s.pct * 100)));
}

function setValue(c: SetCriterion, s: SkillSet): number | null {
  return c.type === 'hold' ? (s.holdS ?? s.durationS) : s.reps;
}

function qualifies(c: SetCriterion, s: SkillSet, bodyweightKg: number | null): boolean {
  if (s.type === 'warmup') return false;
  if (c.type !== 'negatives' && s.type === 'negative') return false;
  const v = setValue(c, s);
  if (v === null || v <= 0) return false;
  // Reconciliation R5: max_rir is coaching advice only, so RIR never disqualifies a set.
  if (c.type === 'reps') {
    if (c.added_load_bw_pct !== undefined) {
      if (bodyweightKg === null) return false;
      const added = s.addedKg ?? s.weightKg ?? 0;
      if (added < (c.added_load_bw_pct / 100) * bodyweightKg) return false;
    }
  }
  if (c.type === 'negatives' && s.durationS !== null && s.reps !== null && s.reps > 0) {
    if (s.durationS / s.reps < c.eccentric_s) return false;
  }
  return true;
}

interface SideScore {
  pct: number;
  raw: number;
  met: boolean;
  values: number[];
}

function scoreValues(values: number[], sets: number, target: number): SideScore {
  const top = [...values].sort((a, b) => b - a).slice(0, sets);
  let pct = 0;
  let raw = 0;
  for (const v of top) {
    pct += Math.min(1, v / target);
    raw += v / target;
  }
  return { pct: pct / sets, raw: raw / sets, met: top.length === sets && top.every((v) => v >= target), values: top };
}

function fmtValues(values: number[], unit: string): string {
  if (values.length === 0) return '0';
  const first = values[0]!;
  if (values.every((v) => v === first)) return `${values.length} × ${fmtNum(first)}${unit}`;
  return `${values.map(fmtNum).join(', ')}${unit}`;
}

/** Scores one session's sets of the step exercise against a set-based criterion. */
export function scoreSession(c: SetCriterion, sets: SkillSet[], bodyweightKg: number | null): SessionResult {
  const unit = c.type === 'hold' ? ' s' : '';
  const qualifying = sets.filter((s) => qualifies(c, s, bodyweightKg));
  const valueOf = (s: SkillSet) => setValue(c, s) as number;
  let targetLabel = `${c.sets} × ${fmtNum(c.target)}${unit}`;
  if (c.type === 'negatives') targetLabel += ' negatives';
  if (c.per_side) targetLabel += ' per side';
  if (c.type === 'reps' && c.added_load_bw_pct !== undefined) targetLabel += ` at +${fmtNum(c.added_load_bw_pct)}% BW`;

  if (c.per_side) {
    const left = scoreValues(qualifying.filter((s) => s.side !== 'right').map(valueOf), c.sets, c.target);
    const right = scoreValues(qualifying.filter((s) => s.side !== 'left').map(valueOf), c.sets, c.target);
    return {
      pct: Math.min(left.pct, right.pct),
      raw: Math.min(left.raw, right.raw),
      met: left.met && right.met,
      summary: `L ${fmtValues(left.values, unit)} · R ${fmtValues(right.values, unit)} of ${targetLabel}`,
    };
  }
  const all = scoreValues(qualifying.map(valueOf), c.sets, c.target);
  return { pct: all.pct, raw: all.raw, met: all.met, summary: `${fmtValues(all.values, unit)} of ${targetLabel}` };
}

export function meetsTarget(c: MeasurementCriterionT, value: number): boolean {
  return c.comparator === 'gte' ? value >= c.target : value <= c.target;
}

/** Share of the way from `baseline` (value when the step started) to the target, 0..1. */
export function measurementPct(c: MeasurementCriterionT, value: number, baseline: number): number {
  if (meetsTarget(c, value)) return 1;
  const span = c.comparator === 'gte' ? c.target - baseline : baseline - c.target;
  if (span <= 0) return 0;
  const gained = c.comparator === 'gte' ? value - baseline : baseline - value;
  return Math.max(0, Math.min(1, gained / span));
}

export function measurementSummary(c: MeasurementCriterionT, value: number): string {
  return `${fmtMeasure(value, c.unit)} (target ${c.comparator === 'lte' ? '≤' : '≥'} ${fmtMeasure(c.target, c.unit)})`;
}

/** Local calendar date (YYYY-MM-DD) of `at` in `timeZone`. */
export function dayKey(at: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(at));
}
