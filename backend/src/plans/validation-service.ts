import { listLimitations } from '../coach/limitations';
import { decodeRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { HEAVY_LEG_SETS, legHardSets, loggedLegSessions } from '../engine/interference';
import { loadEngineExercises, loadEngineInput } from '../engine/load';
import { isHardRun, runLegSpacingForLegs, runLegSpacingForRun, type LegSessionRef, type PlannedRunRef } from '../engine/run-spacing';
import { validatePlan, type PlanExercise, type PlanProfile, type ProjectedPlan } from '../engine/validate-plan';
import { loadCatalog, type CatalogExercise } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { localDate } from '../lib/time';
import { addDays as addLocalDays, formatLocal, planStartEpoch } from '../lib/zoned';
import { RunDoc } from '../shared/plan-docs';
import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { loadOtherPlanned } from './other-planned';
import { loadPlanSettings, resolvePlanTime, type PlanSettings } from './settings';

export interface ValidateArgs {
  date: string; doc: TemplateDoc; profile: PlanProfile | null; excludePlanId?: string;
  /** Notifications §6.5: the plan's own local start time; null places it at preferred_training_time. */
  startTime?: string | null;
  /** M6: the candidate's variant_group, so the interference rule skips its alternatives. */
  variantGroup?: string | null;
}
export interface ValidationOutcome { warnings: Warning[]; at: number; timezone: string }

function toPlanExercises(catalog: Map<string, CatalogExercise>): Map<string, PlanExercise> {
  const out = new Map<string, PlanExercise>();
  for (const e of catalog.values()) {
    out.set(e.id, { id: e.id, name: e.name, category: e.category, equipment: e.equipment, equipmentAlternatives: e.equipmentAlternatives, muscles: e.muscles, straightArm: e.straight_arm });
  }
  return out;
}

/** `YYYY-MM-DD` plus `n` calendar days. */
function addDays(date: string, n: number): string {
  const d = new Date(`${date}T00:00:00.000Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/**
 * Planned sessions from `fromDate` to `toDate` (inclusive). Keeps one variant per variant_group per day, and leaves out
 * the candidate (`excludeId`) and its alternatives (its variant_group on its date). A started or done plan is left out:
 * its logged sets are already in the history. Each is placed at its own start_time, else at the weekly schedule's time
 * for its weekday, else at preferred_training_time (`settings.slotTime`); the caller keeps those before or after the
 * candidate, so same-day plans count too.
 */
async function plannedSessions(
  db: D1Database, userId: string, fromDate: string, toDate: string,
  candidate: { date: string; excludeId: string | undefined; variantGroup: string | null },
  settings: PlanSettings, now: number,
): Promise<ProjectedPlan[]> {
  if (toDate < fromDate) return [];
  const { results } = await db
    .prepare(`SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND status = 'planned' AND kind = 'strength'
              AND date >= ? AND date <= ? ORDER BY date, created_at`)
    .bind(userId, fromDate, toDate)
    .all<Record<string, unknown>>();
  const seen = new Set<string>();
  const out: ProjectedPlan[] = [];
  for (const raw of results) {
    const row = decodeRow(SYNC_TABLES.planned_workouts!, raw);
    const id = row.id as string;
    const group = (row.variant_group as string | null) ?? null;
    if (id === candidate.excludeId) continue;
    if (candidate.variantGroup !== null && group === candidate.variantGroup && row.date === candidate.date) continue;
    const key = `${row.date as string}|${group ?? id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const { time } = resolvePlanTime(settings, { date: row.date as string, kind: 'strength', startTime: row.start_time as string | null });
    out.push({ id, doc: row.doc as TemplateDoc, at: Math.max(planStartEpoch(row.date as string, time, settings.timezone), now) });
  }
  return out;
}

export async function validatePlanForUser(db: D1Database, userId: string, args: ValidateArgs, now: number): Promise<ValidationOutcome> {
  const catalog = await loadCatalog(db, userId);
  assertKnownExercises(docExerciseIds(args.doc), catalog);
  const settings = await loadPlanSettings(db, userId, { schedule: true });
  // #34 - Training time per weekday: the plan's start_time, else the weekly schedule's time for its weekday, else preferred_training_time.
  const placed = resolvePlanTime(settings, { date: args.date, kind: 'strength', startTime: args.startTime });
  const plannedAt = planStartEpoch(args.date, placed.time, settings.timezone);
  const at = Math.max(plannedAt, now);
  const today = localDate(new Date(now).toISOString(), settings.timezone);
  const candidate = { date: args.date, excludeId: args.excludePlanId, variantGroup: args.variantGroup ?? null };
  const sessions = (from: string, to: string) =>
    plannedSessions(db, userId, from, to, candidate, settings, now);
  // Notifications §6.5: plans on the candidate's own date count too, on whichever side of its start they fall.
  const earlierPlans = (await sessions(today, args.date)).filter((p) => p.at < at);
  // M5 straight_arm_spacing looks 48 h ahead too: later sessions that day and on the next two (never fatigue-projected).
  const laterPlans = (await sessions(args.date, addDays(args.date, 2))).filter((p) => p.at > at);
  // M6 interference compares the candidate with planned sessions from the day before to the day after.
  const otherPlanned = await loadOtherPlanned(db, userId, args.date, {
    excludeId: args.excludePlanId ?? null, variantGroup: args.variantGroup ?? null, now, settings,
  });
  const engine = await loadEngineInput(db, userId, now);
  // M3 loads only the exercises in the logged sets; the projected and neighbouring sessions need theirs too.
  const docs = [args.doc, ...earlierPlans.map((p) => p.doc), ...otherPlanned.map((p) => p.doc)];
  const missing = [...new Set(docs.flatMap(docExerciseIds))].filter((id) => !engine.exercises.has(id));
  if (missing.length > 0) {
    for (const [id, e] of await loadEngineExercises(db, userId, missing)) engine.exercises.set(id, e);
  }
  const warnings = validatePlan({
    engine,
    exercises: toPlanExercises(catalog),
    profile: args.profile,
    plan: { id: args.excludePlanId ?? 'candidate', doc: args.doc, at },
    earlierPlans,
    laterPlans,
    otherPlanned,
    exerciseSettings: engine.exerciseSettings,
    limitations: await listLimitations(db, userId, { includeResolved: false }),
    timezone: settings.timezone,
    // A plan in the past is projected at now, not at the source's time: it then names no source.
    timeSource: at === plannedAt ? placed.source : undefined,
  });
  // Rest days and planned runs §3.4: hard planned runs within 24 h of this session's planned start.
  const runs = await loadPlannedRuns(db, userId, args.date, args.excludePlanId ?? null, settings);
  warnings.push(...runLegSpacingForLegs({ at: plannedAt, legSets: legHardSets(args.doc, engine.exercises), timeSource: placed.source }, runs, settings.timezone));
  return { warnings, at, timezone: settings.timezone };
}

/** Run plans (planned or started) from the day before `date` to the day after, each at its start, else the schedule's run time, else preferred_training_time. */
async function loadPlannedRuns(
  db: D1Database, userId: string, date: string, excludeId: string | null, settings: PlanSettings,
): Promise<PlannedRunRef[]> {
  const { results } = await db
    .prepare(`SELECT id, date, start_time, doc FROM planned_workouts
               WHERE user_id = ? AND deleted_at IS NULL AND kind = 'run' AND status IN ('planned', 'started')
                 AND date >= ? AND date <= ? AND id <> ?`)
    .bind(userId, addLocalDays(date, -1), addLocalDays(date, 1), excludeId ?? '')
    .all<{ id: string; date: string; start_time: string | null; doc: string }>();
  const out: PlannedRunRef[] = [];
  for (const r of results) {
    let raw: unknown = null;
    try {
      raw = JSON.parse(r.doc);
    } catch {
      continue;
    }
    const doc = RunDoc.safeParse(raw);
    if (!doc.success) continue;
    const { time } = resolvePlanTime(settings, { date: r.date, kind: 'run', startTime: r.start_time });
    out.push({ id: r.id, at: planStartEpoch(r.date, time, settings.timezone), type: doc.data.type });
  }
  return out;
}

export interface ValidateRunArgs { date: string; doc: RunDoc; startTime?: string | null; excludePlanId?: string }

/**
 * Rest days and planned runs §3.4: a run plan gets one engine check, run_leg_spacing, against planned strength sessions
 * from the day before to the day after (at their planned starts) and the heavy leg sessions already logged.
 */
export async function validateRunPlanForUser(db: D1Database, userId: string, args: ValidateRunArgs, now: number): Promise<ValidationOutcome> {
  const settings = await loadPlanSettings(db, userId, { schedule: true });
  const placed = resolvePlanTime(settings, { date: args.date, kind: 'run', startTime: args.startTime });
  const at = planStartEpoch(args.date, placed.time, settings.timezone);
  if (!isHardRun(args.doc.type)) return { warnings: [], at, timezone: settings.timezone };
  const planned = await loadOtherPlanned(db, userId, args.date, { excludeId: args.excludePlanId ?? null, variantGroup: null, settings });
  const engine = await loadEngineInput(db, userId, now);
  const missing = [...new Set(planned.flatMap((p) => docExerciseIds(p.doc)))].filter((id) => !engine.exercises.has(id));
  if (missing.length > 0) {
    for (const [id, e] of await loadEngineExercises(db, userId, missing)) engine.exercises.set(id, e);
  }
  const sessions: LegSessionRef[] = [];
  for (const p of planned) {
    const sets = legHardSets(p.doc, engine.exercises);
    if (sets >= HEAVY_LEG_SETS) {
      sessions.push({ start: p.at, end: p.at, sets, describe: `the heavy leg session in plan ${p.id} at ${formatLocal(p.at, settings.timezone)}` });
    }
  }
  for (const s of loggedLegSessions(engine)) {
    sessions.push({ start: s.start, end: s.end, sets: s.sets, describe: `the heavy leg session logged at ${formatLocal(s.start, settings.timezone)}` });
  }
  return { warnings: runLegSpacingForRun({ at, type: args.doc.type, timeSource: placed.source }, sessions, settings.timezone), at, timezone: settings.timezone };
}
