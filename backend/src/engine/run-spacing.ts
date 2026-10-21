// Rest days and planned runs §3.4: `run_leg_spacing`, a hard planned run (tempo, intervals, long or race) within 24 h of
// a planned or completed heavy leg session. Planned sessions are placed at their planned start (`planStartEpoch`, else
// preferred_training_time). It turns the instructions' rule ("keep hard or long runs at least 6 h, ideally 24 h, away
// from heavy leg sessions") into a warning on whichever of the two is written later.
import { formatLocal, localHhMm } from '../lib/zoned';
import { HARD_RUN_TYPES, type RunType } from '../shared/plan-docs';
import type { TimeSource, Warning } from '../shared/plans';
import { MS_PER_HOUR } from './cardio';
import { gapMs, HEAVY_LEG_SETS } from './interference';
import { timeFields, timeNote } from './time-source';

export const RUN_LEG_SPACING_MS = 24 * MS_PER_HOUR;

/** A heavy leg session: a planned one has start = end = its planned start; a logged one spans its first to last set. */
export interface LegSessionRef { start: number; end: number; sets: number; describe: string }
/** A planned run near a strength candidate. */
export interface PlannedRunRef { id: string; at: number; type: RunType }

export const isHardRun = (type: RunType): boolean => HARD_RUN_TYPES.has(type);

const hours = (ms: number): string => `${(ms / MS_PER_HOUR).toFixed(1)} h`;
const fmtSets = (n: number): string => (Number.isInteger(n) ? String(n) : n.toFixed(1));
/** ", planned at 18:00 (weekly schedule)": the strength session's own time and where it came from. */
const sessionAt = (s: { at: number; timeSource?: TimeSource }, timezone: string): string =>
  s.timeSource === undefined ? '' : `, planned at ${localHhMm(s.at, timezone)}${timeNote(s.timeSource)}`;
const ADVICE = 'Keep hard or long runs at least 6 h, ideally 24 h, away from heavy leg sessions.';

/**
 * The candidate is a run planned at `at`: warn about the closest heavy leg session less than 24 h away. `timeSource`
 * (#34 - Training time per weekday) is where `at` came from; with it the warning names the source and carries
 * projected_at and time_source.
 */
export function runLegSpacingForRun(
  run: { at: number; type: RunType; timeSource?: TimeSource }, legSessions: readonly LegSessionRef[], timezone: string,
): Warning[] {
  if (!isHardRun(run.type)) return [];
  let best: { gap: number; s: LegSessionRef } | null = null;
  for (const s of legSessions) {
    if (s.sets < HEAVY_LEG_SETS) continue;
    const gap = gapMs(s, run.at);
    if (!best || gap < best.gap) best = { gap, s };
  }
  if (!best || best.gap >= RUN_LEG_SPACING_MS) return [];
  return [{
    code: 'run_leg_spacing',
    message: `This ${run.type} run at ${formatLocal(run.at, timezone)}${timeNote(run.timeSource)} is ${hours(best.gap)} from ${best.s.describe} (${fmtSets(best.s.sets)} hard leg sets). ${ADVICE}`,
    ...timeFields(run.at, timezone, run.timeSource),
  }];
}

/**
 * The candidate is a strength session at `at` with `legSets` hard leg sets: warn about the closest hard planned run.
 * `timeSource` is where `at` came from, as for runLegSpacingForRun.
 */
export function runLegSpacingForLegs(
  session: { at: number; legSets: number; timeSource?: TimeSource }, runs: readonly PlannedRunRef[], timezone: string,
): Warning[] {
  if (session.legSets < HEAVY_LEG_SETS) return [];
  let best: { gap: number; r: PlannedRunRef } | null = null;
  for (const r of runs) {
    if (!isHardRun(r.type)) continue;
    const gap = Math.abs(r.at - session.at);
    if (!best || gap < best.gap) best = { gap, r };
  }
  if (!best || best.gap >= RUN_LEG_SPACING_MS) return [];
  return [{
    code: 'run_leg_spacing',
    message: `The planned ${best.r.type} run (plan ${best.r.id}) at ${formatLocal(best.r.at, timezone)} is ${hours(best.gap)} from this heavy leg session (${fmtSets(session.legSets)} hard leg sets)${sessionAt(session, timezone)}. ${ADVICE}`,
    ...timeFields(session.at, timezone, session.timeSource),
  }];
}
