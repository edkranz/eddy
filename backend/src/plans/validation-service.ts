import { decodeRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { loadEngineExercises, loadEngineInput } from '../engine/load';
import { validatePlan, type PlanExercise, type PlanProfile, type ProjectedPlan } from '../engine/validate-plan';
import { loadCatalog, type CatalogExercise } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { localDate } from '../lib/time';
import { isHhMm, planStartEpoch } from '../lib/zoned';
import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { loadOtherPlanned } from './other-planned';
import { loadPlanSettings } from './settings';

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
    out.set(e.id, { id: e.id, name: e.name, category: e.category, equipment: e.equipment, muscles: e.muscles, straightArm: e.straight_arm });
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
 * Planned sessions from `fromDate` up to the day before `beforeDate`. Keeps one variant per variant_group per day.
 * A started or done plan is left out: its logged sets are already in the history. Each is placed at its own
 * start_time, else at `fallbackTime` (preferred_training_time).
 */
async function earlierSessions(
  db: D1Database, userId: string, fromDate: string, beforeDate: string, excludeId: string | undefined,
  fallbackTime: string, timezone: string, now: number,
): Promise<ProjectedPlan[]> {
  if (beforeDate <= fromDate) return [];
  const { results } = await db
    .prepare(`SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND status = 'planned'
              AND date >= ? AND date < ? ORDER BY date, created_at`)
    .bind(userId, fromDate, beforeDate)
    .all<Record<string, unknown>>();
  const seen = new Set<string>();
  const out: ProjectedPlan[] = [];
  for (const raw of results) {
    const row = decodeRow(SYNC_TABLES.planned_workouts!, raw);
    const id = row.id as string;
    if (id === excludeId) continue;
    const key = `${row.date as string}|${(row.variant_group as string | null) ?? id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const time = typeof row.start_time === 'string' && isHhMm(row.start_time) ? row.start_time : fallbackTime;
    out.push({ id, doc: row.doc as TemplateDoc, at: Math.max(planStartEpoch(row.date as string, time, timezone), now) });
  }
  return out;
}

export async function validatePlanForUser(db: D1Database, userId: string, args: ValidateArgs, now: number): Promise<ValidationOutcome> {
  const catalog = await loadCatalog(db, userId);
  assertKnownExercises(docExerciseIds(args.doc), catalog);
  const settings = await loadPlanSettings(db, userId);
  const at = Math.max(planStartEpoch(args.date, args.startTime ?? settings.preferredTrainingTime, settings.timezone), now);
  const today = localDate(new Date(now).toISOString(), settings.timezone);
  const earlierPlans = (
    await earlierSessions(db, userId, today, args.date, args.excludePlanId, settings.preferredTrainingTime, settings.timezone, now)
  ).filter((p) => p.at < at);
  // M5 straight_arm_spacing looks 48 h ahead too: sessions on the next two days (never fatigue-projected).
  const laterPlans = (
    await earlierSessions(db, userId, addDays(args.date, 1), addDays(args.date, 3), args.excludePlanId, settings.preferredTrainingTime, settings.timezone, now)
  ).filter((p) => p.at > at);
  // M6 interference compares the candidate with planned sessions from the day before to the day after.
  const otherPlanned = await loadOtherPlanned(db, userId, args.date, {
    excludeId: args.excludePlanId ?? null, variantGroup: args.variantGroup ?? null, now,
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
    timezone: settings.timezone,
  });
  return { warnings, at, timezone: settings.timezone };
}
