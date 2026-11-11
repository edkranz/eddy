// The ONLY engine file that touches D1. Everything else in engine/ is pure.
import { loadEngineActivities } from '../activities/repo';
import { loadGtgEngineData } from '../gtg/repo';
import { DEFAULT_TIMEZONE, DEFAULT_TRAINING_TIME, isTimeZone } from '../plans/settings';
import { isHhMm, isLocalDate } from '../lib/zoned';
import { loadEngineSkillData } from '../skills/repo';
import { parseStringSets } from '../lib/json';
import { TemplateDoc } from '../shared/template-doc';
import { loadExerciseSettingsMap } from '../exercises/settings';
import { resolveHrParams } from './cardio';
import { LOAD_WINDOW_MS, resolveMuscleParams } from './params';
import { DEFAULT_DUMBBELL_INCREMENT_KG } from './progression';
import { resolveFlexGoalMuscles } from './stretch';
import { listEquipmentProfiles } from '../profiles/service';
import { type TemplateSource, templateTargets } from './template-targets';
import type {
  EngineExercise, EngineInput, EngineSet, EngineSkillGoal, MuscleOverride, MuscleParams, PlateInventory, TrainingStatus,
} from './types';

interface SettingsRow {
  timezone: string; preferred_training_time: string | null; training_status: string; sex: string | null; birth_year: number | null;
  hr_rest: number | null; hr_max: number | null; protein_g_per_kg: number; bar_kg: number; plates: string;
  today_profile: string | null; dumbbell_increment_kg: number | null;
  cable_increment_kg: number | null; machine_increment_kg: number | null;
}
interface MuscleRow { id: string; tau_h: number; capacity_c: number; weekly_target_min: number; weekly_target_max: number }
interface OverrideRow {
  muscle_id: string; tau_h: number | null; capacity_c: number | null;
  weekly_target_min: number | null; weekly_target_max: number | null;
}
interface ExerciseRow {
  id: string; name: string; category: string; mechanic: string | null; equipment: string;
  /** Absent in rows selected before migration 0026 / by tests that predate it. */
  equipment_alternatives?: string | null; tracking_type: string;
  bw_factor: number | null; eccentric_heavy: number; straight_arm: number; muscles: string;
}
export interface SetRow {
  id: string; sort: number; type: string; side: string | null; weight_kg: number | null; added_kg: number | null;
  assist_kg: number | null; reps: number | null; hold_s: number | null; duration_s: number | null;
  distance_m: number | null; rir: number | null; rir_estimated: number; completed_at: string | null;
  is_max_test: number; exercise_id: string; wex_sort: number; workout_id: string; started_at: string;
  routine_id: string | null; planned_workout_id: string | null;
  /** Absent in rows selected by tests that predate migration 0027. */
  exclude_from_trends?: number;
}

const D1_MAX_PARAMS = 90;

function parseJson<T>(raw: string | null | undefined, fallback: T): T {
  if (raw === null || raw === undefined) return fallback;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

/** exercises.equipment is a JSON array (spec §5); tolerate a bare string too. */
export function parseEquipment(raw: string): string[] {
  const parsed = parseJson<unknown>(raw, raw);
  if (Array.isArray(parsed)) return parsed.filter((e): e is string => typeof e === 'string');
  return typeof parsed === 'string' && parsed.length > 0 ? [parsed] : [];
}

/** exercises.equipment_alternatives is a JSON string[][]; anything else reads as none. */
export function parseEquipmentAlternatives(raw: string | null | undefined): string[][] {
  return parseStringSets(raw);
}

export function toEngineExercise(row: ExerciseRow): EngineExercise {
  const muscles = parseJson<{ muscle_id?: string; role?: string }[]>(row.muscles, [])
    .filter((m) => typeof m.muscle_id === 'string' && (m.role === 'primary' || m.role === 'secondary'))
    .map((m) => ({ muscleId: m.muscle_id as string, role: m.role as 'primary' | 'secondary' }));
  return {
    id: row.id,
    name: row.name,
    category: row.category as EngineExercise['category'],
    mechanic: row.mechanic === 'compound' || row.mechanic === 'isolation' ? row.mechanic : null,
    equipment: parseEquipment(row.equipment),
    equipmentAlternatives: parseEquipmentAlternatives(row.equipment_alternatives),
    trackingType: row.tracking_type as EngineExercise['trackingType'],
    bwFactor: row.bw_factor,
    eccentricHeavy: row.eccentric_heavy === 1,
    straightArm: row.straight_arm === 1,
    muscles,
  };
}

/** null when the workout start is not a valid timestamp (a malformed row must not break the engine);
 *  a malformed completed_at falls back to the workout start. */
export function toEngineSet(row: SetRow): EngineSet | null {
  const startedAt = Date.parse(row.started_at);
  if (!Number.isFinite(startedAt)) return null;
  const completedAt = row.completed_at ? Date.parse(row.completed_at) : Number.NaN;
  return {
    id: row.id,
    workoutId: row.workout_id,
    workoutStartedAt: startedAt,
    exerciseId: row.exercise_id,
    at: Number.isFinite(completedAt) ? completedAt : startedAt,
    sort: row.wex_sort * 1000 + row.sort,
    type: row.type as EngineSet['type'],
    side: row.side === 'left' || row.side === 'right' ? row.side : null,
    weightKg: row.weight_kg,
    addedKg: row.added_kg,
    assistKg: row.assist_kg,
    reps: row.reps,
    holdS: row.hold_s,
    durationS: row.duration_s,
    distanceM: row.distance_m,
    rir: row.rir,
    rirEstimated: row.rir_estimated === 1,
    isMaxTest: row.is_max_test === 1,
    ...(row.exclude_from_trends === 1 ? { excludeFromTrends: true } : {}),
  };
}

/** Reference exercises plus the user's custom ones, limited to `ids` (the ones that appear in the sets). */
export async function loadEngineExercises(db: D1Database, userId: string, ids: string[]): Promise<Map<string, EngineExercise>> {
  const out = new Map<string, EngineExercise>();
  for (let i = 0; i < ids.length; i += D1_MAX_PARAMS) {
    const chunk = ids.slice(i, i + D1_MAX_PARAMS);
    const { results } = await db
      .prepare(`SELECT id, name, category, mechanic, equipment, equipment_alternatives, tracking_type, bw_factor, eccentric_heavy,
                       straight_arm, muscles
                FROM exercises WHERE (user_id IS NULL OR user_id = ?) AND id IN (${chunk.map(() => '?').join(',')})`)
      .bind(userId, ...chunk)
      .all<ExerciseRow>();
    for (const r of results) out.set(r.id, toEngineExercise(r));
  }
  return out;
}

async function loadRoutineDocs(db: D1Database, userId: string, ids: string[]): Promise<Map<string, TemplateDoc>> {
  const docs = new Map<string, TemplateDoc>();
  for (let i = 0; i < ids.length; i += D1_MAX_PARAMS) {
    const chunk = ids.slice(i, i + D1_MAX_PARAMS);
    const { results } = await db
      .prepare(`SELECT id, doc FROM routines WHERE user_id = ? AND id IN (${chunk.map(() => '?').join(',')})`)
      .bind(userId, ...chunk)
      .all<{ id: string; doc: string }>();
    for (const r of results) {
      const parsed = TemplateDoc.safeParse(parseJson<unknown>(r.doc, null));
      if (parsed.success) docs.set(r.id, parsed.data);
    }
  }
  return docs;
}

/**
 * Template docs of the plans workouts were started from (planned_workouts.doc), by plan id. A run or rest plan has no
 * template doc, so it fails the parse and is left out, like a routine whose doc is malformed.
 */
async function loadPlanDocs(db: D1Database, userId: string, ids: string[]): Promise<Map<string, TemplateDoc>> {
  const docs = new Map<string, TemplateDoc>();
  for (let i = 0; i < ids.length; i += D1_MAX_PARAMS) {
    const chunk = ids.slice(i, i + D1_MAX_PARAMS);
    const { results } = await db
      .prepare(`SELECT id, doc FROM planned_workouts WHERE user_id = ? AND kind = 'strength' AND id IN (${chunk.map(() => '?').join(',')})`)
      .bind(userId, ...chunk)
      .all<{ id: string; doc: string }>();
    for (const r of results) {
      const parsed = TemplateDoc.safeParse(parseJson<unknown>(r.doc, null));
      if (parsed.success) docs.set(r.id, parsed.data);
    }
  }
  return docs;
}

/**
 * M7: muscles targeted by the active flexibility goals (contracts §7 "Stretch dose"). Step exercises the user has
 * not logged are not in `exercises` (it holds logged ones only), so their muscles are read here.
 */
export async function loadFlexibilityGoalMuscles(
  db: D1Database, userId: string, goals: EngineSkillGoal[], exercises: Map<string, EngineExercise>,
): Promise<string[]> {
  const flex = goals.filter((g) => g.active && g.skill.kind === 'flexibility');
  if (flex.length === 0) return [];
  const steps = flex.flatMap((g) =>
    g.skill.steps.flatMap((s) => (s.exerciseId ? [{ skillId: g.skill.id, exerciseId: s.exerciseId }] : [])));
  const missing = [...new Set(steps.map((s) => s.exerciseId))].filter((id) => !exercises.has(id));
  const extra = await loadEngineExercises(db, userId, missing);
  return resolveFlexGoalMuscles(flex.map((g) => g.skill.id), steps, new Map([...exercises, ...extra]));
}

const FOOD_LOG_WINDOW_MS = 9 * 86_400_000;

/** M9: food logs covering today plus the 7 prior local days (9 days of UTC slack covers any time zone). */
export async function loadFoodLogs(db: D1Database, userId: string, now: number): Promise<{ at: number; proteinG: number }[]> {
  const since = new Date(now - FOOD_LOG_WINDOW_MS).toISOString();
  const { results } = await db
    .prepare('SELECT at, protein_g FROM food_logs WHERE user_id = ? AND deleted_at IS NULL AND at >= ? ORDER BY at')
    .bind(userId, since)
    .all<{ at: string; protein_g: number }>();
  return results
    .map((r) => ({ at: Date.parse(r.at), proteinG: r.protein_g }))
    .filter((l) => Number.isFinite(l.at) && Number.isFinite(l.proteinG));
}

/** M9: what `proteinSummary` needs besides the logs, with the same fallbacks as `loadEngineInput`. */
export async function loadProteinContext(
  db: D1Database,
  userId: string,
): Promise<{ timezone: string; proteinGPerKg: number; bodyweightKg: number | null }> {
  const [settings, weight] = await Promise.all([
    db.prepare('SELECT timezone, protein_g_per_kg FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
      .bind(userId, userId)
      .first<{ timezone: string | null; protein_g_per_kg: number | null }>(),
    db.prepare("SELECT value FROM body_measurements WHERE user_id = ? AND kind = 'weight' AND deleted_at IS NULL ORDER BY at DESC LIMIT 1")
      .bind(userId)
      .first<{ value: number }>(),
  ]);
  return {
    timezone: settings?.timezone && isTimeZone(settings.timezone) ? settings.timezone : DEFAULT_TIMEZONE,
    proteinGPerKg: settings?.protein_g_per_kg ?? 1.6,
    bodyweightKg: weight?.value ?? null,
  };
}

/**
 * Reads everything computeTrainingState needs for one user. Sets come from the last 56 days
 * (8 weeks, for the deload fallback rule and the 28-day novelty look-back); recoveryAt itself
 * only sums the last 21 days. Sets with completed_at NULL count only for Hevy-imported workouts
 * (an app set that was never ticked was not done).
 */
export async function loadEngineInput(db: D1Database, userId: string, now: number): Promise<EngineInput> {
  const from = new Date(now - LOAD_WINDOW_MS).toISOString();
  const to = new Date(now).toISOString();

  const [settings, muscleRows, overrideRows, setRows, bodyweight, activities, profiles, exerciseSettings] = await Promise.all([
    db.prepare(`SELECT timezone, preferred_training_time, training_status, sex, birth_year, hr_rest, hr_max, protein_g_per_kg, bar_kg, plates, today_profile, dumbbell_increment_kg,
                       cable_increment_kg, machine_increment_kg
                FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
      .bind(userId, userId).first<SettingsRow>(),
    db.prepare('SELECT id, tau_h, capacity_c, weekly_target_min, weekly_target_max FROM muscles ORDER BY id')
      .all<MuscleRow>(),
    db.prepare(`SELECT muscle_id, tau_h, capacity_c, weekly_target_min, weekly_target_max
                FROM user_muscle_overrides WHERE user_id = ? AND deleted_at IS NULL
                ORDER BY updated_at ASC, id ASC`)
      .bind(userId).all<OverrideRow>(),
    db.prepare(`SELECT s.id, s.sort, s.type, s.side, s.weight_kg, s.added_kg, s.assist_kg, s.reps, s.hold_s,
                       s.duration_s, s.distance_m, s.rir, s.rir_estimated, s.completed_at, s.is_max_test,
                       we.exercise_id, we.sort AS wex_sort, we.exclude_from_trends, w.id AS workout_id, w.started_at, w.routine_id, w.planned_workout_id
                FROM sets s
                JOIN workout_exercises we ON we.id = s.workout_exercise_id AND we.user_id = s.user_id
                JOIN workouts w ON w.id = we.workout_id AND w.user_id = s.user_id
                WHERE s.user_id = ? AND s.deleted_at IS NULL AND we.deleted_at IS NULL AND w.deleted_at IS NULL
                  AND w.started_at >= ? AND w.started_at <= ?
                  AND (s.completed_at IS NOT NULL OR w.source = 'hevy_import')
                ORDER BY w.started_at, we.sort, s.sort`)
      .bind(userId, from, to).all<SetRow>(),
    db.prepare(`SELECT value FROM body_measurements
                WHERE user_id = ? AND kind = 'weight' AND deleted_at IS NULL ORDER BY at DESC LIMIT 1`)
      .bind(userId).first<{ value: number }>(),
    loadEngineActivities(db, userId, now),
    listEquipmentProfiles(db, userId),
    loadExerciseSettingsMap(db, userId),
  ]);

  const reference: MuscleParams[] = muscleRows.results.map((m) => ({
    id: m.id, tauH: m.tau_h, capacityC: m.capacity_c, weeklyMin: m.weekly_target_min, weeklyMax: m.weekly_target_max,
  }));
  const overrides: MuscleOverride[] = overrideRows.results.map((o) => ({
    muscleId: o.muscle_id, tauH: o.tau_h, capacityC: o.capacity_c,
    weeklyMin: o.weekly_target_min, weeklyMax: o.weekly_target_max,
  }));

  const sets = setRows.results.map(toEngineSet).filter((s): s is EngineSet => s !== null);
  // M8: a bad stored timezone must not fail the request (same fallback as plan validation).
  const timezone = settings?.timezone && isTimeZone(settings.timezone) ? settings.timezone : DEFAULT_TIMEZONE;
  const preferredTime = settings?.preferred_training_time && isHhMm(settings.preferred_training_time)
    ? settings.preferred_training_time : DEFAULT_TRAINING_TIME;
  const gtg = await loadGtgEngineData(db, userId, now, timezone, preferredTime);
  // GTG and upcoming-session exercises may never have been logged in a workout; the engine needs their muscles.
  const exercises = await loadEngineExercises(db, userId, [...new Set([
    ...sets.map((s) => s.exerciseId),
    ...gtg.programs.map((p) => p.exerciseId),
    ...gtg.sets.map((s) => s.exerciseId),
    ...gtg.plannedSessions.flatMap((p) => p.mainExerciseIds),
  ])]);

  const workouts = new Map<string, {
    startedAt: number; routineId: string | null; plannedWorkoutId: string | null; exerciseIds: Set<string>;
  }>();
  for (const r of setRows.results) {
    const startedAt = Date.parse(r.started_at);
    if (!Number.isFinite(startedAt)) continue;
    let w = workouts.get(r.workout_id);
    if (!w) {
      w = { startedAt, routineId: r.routine_id, plannedWorkoutId: r.planned_workout_id, exerciseIds: new Set() };
      workouts.set(r.workout_id, w);
    }
    w.exerciseIds.add(r.exercise_id);
  }
  const routineIds = [...new Set([...workouts.values()].map((w) => w.routineId).filter((id): id is string => !!id))];
  const planIds = [...new Set([...workouts.values()].map((w) => w.plannedWorkoutId).filter((id): id is string => !!id))];
  // A workout started from a plan has no routine (#31 - next_target rep range): its rep range is the plan's doc. One query each.
  const [docs, planDocs] = await Promise.all([loadRoutineDocs(db, userId, routineIds), loadPlanDocs(db, userId, planIds)]);
  const sources: TemplateSource[] = [...workouts.values()].map((w) => ({
    startedAt: w.startedAt,
    exerciseIds: [...w.exerciseIds],
    doc: (w.plannedWorkoutId ? planDocs.get(w.plannedWorkoutId) : undefined) ?? (w.routineId ? docs.get(w.routineId) : undefined) ?? null,
  }));

  const plates = parseJson<{ kg: number; count: number }[]>(settings?.plates, []);
  const plateInventory: PlateInventory = {
    barKg: settings?.bar_kg ?? 20,
    dumbbellIncrementKg: settings?.dumbbell_increment_kg ?? DEFAULT_DUMBBELL_INCREMENT_KG,
    plates: Array.isArray(plates) ? plates.filter((p) => typeof p?.kg === 'number' && typeof p?.count === 'number') : [],
    // Only a step above 0 counts: 0 would make the load grid NaN.
    ...(settings?.cable_increment_kg != null && settings.cable_increment_kg > 0 ? { cableIncrementKg: settings.cable_increment_kg } : {}),
    ...(settings?.machine_increment_kg != null && settings.machine_increment_kg > 0 ? { machineIncrementKg: settings.machine_increment_kg } : {}),
  };
  const skillData = await loadEngineSkillData(db, userId);
  const trainingStatus: TrainingStatus = settings?.training_status === 'untrained' ? 'untrained' : 'trained';
  // M6: hr_max defaults to 208 − 0.7 × age from birth_year; sex outside male/female is null (male constants).
  const hr = resolveHrParams(
    settings ? { hr_rest: settings.hr_rest, hr_max: settings.hr_max, birth_year: settings.birth_year, sex: settings.sex } : null,
    now,
  );

  return {
    now,
    timezone,
    trainingStatus,
    muscles: resolveMuscleParams(reference, overrides),
    exercises,
    sets,
    gtgSets: gtg.sets,
    gtgPrograms: gtg.programs,
    plannedSessions: gtg.plannedSessions,
    activities,
    bodyweightKg: bodyweight?.value ?? null,
    hrRest: hr.hrRest,
    hrMax: hr.hrMax,
    sex: hr.sex,
    proteinGPerKg: settings?.protein_g_per_kg ?? 1.6,
    foodLogs: await loadFoodLogs(db, userId, now),
    ...skillData,
    templateTargets: templateTargets(sources),
    plateInventory,
    exerciseSettings,
    flexibilityGoalMuscles: await loadFlexibilityGoalMuscles(db, userId, skillData.skillGoals, exercises),
    equipmentProfiles: profiles.map((p) => ({ id: p.id, defaultWeekdays: p.default_weekdays, availableLoads: p.available_loads })),
    todayProfile: parseTodayProfile(settings?.today_profile),
  };
}

/** user_settings.today_profile → engine form; anything malformed (a client bug) reads as "not picked". */
export function parseTodayProfile(raw: string | null | undefined): { date: string; profileId: string } | null {
  const v = parseJson<unknown>(raw, null);
  if (!v || typeof v !== 'object' || Array.isArray(v)) return null;
  const { date, profile_id: profileId } = v as Record<string, unknown>;
  return typeof date === 'string' && isLocalDate(date) && typeof profileId === 'string' && profileId.length > 0 ? { date, profileId } : null;
}
