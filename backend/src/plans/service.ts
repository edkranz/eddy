import { z } from 'zod';
import { loadSlotTimes, slotTimeFor } from '../coach/schedule';
import { decodeRow, readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { localDate, nowIso } from '../lib/time';
import { addDays, daysBetween, planStartEpoch } from '../lib/zoned';
import { findEquipmentProfile, resolveEquipmentProfile, type EquipmentProfileDto } from '../profiles/service';
import {
  PlanKind, RestDoc, RestFields, RunDoc, RunInput, runTitle, type PlanDoc,
} from '../shared/plan-docs';
import {
  LocalDate, PlannedStatus, RemindBeforeMin, REMINDER_NEEDS_START_MESSAGE, StartTime, type PlannedWorkoutDto, type RunActual, type Warning,
} from '../shared/plans';
import { TemplateDoc } from '../shared/template-doc';
import { reconcileRunMatches } from './run-matching';
import { loadPlanSettings } from './settings';
import { validatePlanForUser, validateRunPlanForUser } from './validation-service';

export const MAX_PLAN_RANGE_DAYS = 62;

const KIND_HELP =
  'strength (default): a session of exercises in doc. run: a planned run described by the run object (no doc). ' +
  'rest: an explicit rest day, optionally with rest.note (no doc, no start_time, no reminder); it must be the only plan on its date.';
const RUN_HELP =
  'Run plans only (required for kind "run"): {type: easy|recovery|tempo|intervals|long|race, distance_km (0.1-100), duration_min (1-600), ' +
  'pace {from,to} as min:sec per km with from <= to, or hr_zone 1-5 (not both), description (structure, e.g. intervals; max 500), notes (max 500)}. ' +
  'Needs at least one of distance_km, duration_min or description.';
const REST_HELP = 'Rest plans only: {note} (optional, max 300 chars), e.g. "Walk 30 min, mobility optional".';

export const CreatePlanInput = z.object({
  date: LocalDate,
  kind: PlanKind.optional().describe(`Plan kind. ${KIND_HELP}`),
  name: z.string().trim().min(1).max(120).optional()
    .describe('Short name shown in the app, e.g. "Push A". Required for strength; run plans default to the run type ("Easy run", "Intervals") and rest days to "Rest"'),
  doc: TemplateDoc.optional().describe('Strength plans only (required for strength): the TemplateDoc with the exercises'),
  run: RunInput.optional().describe(RUN_HELP),
  rest: RestFields.optional().describe(REST_HELP),
  rationale: z.string().trim().min(1).max(4000).describe('2-5 sentences citing recovery %, weekly sets and progression targets'),
  equipment_profile: z.string().min(1).optional().describe('Strength plans only: equipment profile id or name, from list_equipment_profiles'),
  variant_group: z.string().trim().min(1).max(64).optional()
    .describe('Strength plans only: same value on alternative plans for the same day, e.g. the date. Runs and rest days cannot be variants'),
  start_time: StartTime.optional()
    .describe("Local start time HH:MM in the user's timezone (get_settings.timezone), e.g. \"17:30\". Omit when the time is unknown: the app then sends no reminder and does not hold GTG prompts for this plan. Not for rest days."),
  remind_before_min: RemindBeforeMin.optional()
    .describe('Minutes before start_time to send the app reminder (0 = at the start, 1440 = 24 hours before). Needs start_time. Omit for no reminder. Not for rest days.'),
});
export type CreatePlanInput = z.input<typeof CreatePlanInput>;

export const UpdatePlanInput = z.object({
  id: z.string().min(1).describe('Planned workout id from get_planned_workouts'),
  date: LocalDate.optional(),
  kind: PlanKind.optional().describe(`Changes the plan's kind; pass the new kind's doc, run or rest object with it (rest needs none). ${KIND_HELP}`),
  name: z.string().trim().min(1).max(120).optional(),
  doc: TemplateDoc.optional().describe('Strength plans only: replaces the TemplateDoc'),
  run: RunInput.optional().describe(`Replaces the whole run description. ${RUN_HELP}`),
  rest: RestFields.optional().describe(REST_HELP),
  rationale: z.string().trim().min(1).max(4000).optional(),
  equipment_profile: z.string().min(1).nullable().optional().describe('Strength plans only: profile id or name; null clears it'),
  variant_group: z.string().trim().min(1).max(64).nullable().optional().describe('Strength plans only; null clears it'),
  status: PlannedStatus.optional(),
  start_time: StartTime.nullable().optional()
    .describe("Local start time HH:MM in the user's timezone, e.g. \"17:30\"; null makes the plan untimed and also clears remind_before_min"),
  remind_before_min: RemindBeforeMin.nullable().optional()
    .describe('Minutes before start_time for the app reminder (0 = at the start, 1440 = 24 hours before); needs start_time; null removes the reminder'),
});
export type UpdatePlanInput = z.input<typeof UpdatePlanInput>;

/** Derived starts_at and remind_at (ISO), computed from the stored row in the user's timezone on every response. */
function planInstants(date: string, startTime: string | null, remindBeforeMin: number | null, timezone: string) {
  if (startTime === null) return { starts_at: null, remind_at: null };
  const start = planStartEpoch(date, startTime, timezone);
  return {
    starts_at: new Date(start).toISOString(),
    remind_at: remindBeforeMin === null ? null : new Date(start - remindBeforeMin * 60_000).toISOString(),
  };
}

function toDto(row: WireRow, timezone: string): PlannedWorkoutDto {
  const startTime = (row.start_time as string | null) ?? null;
  const remindBeforeMin = (row.remind_before_min as number | null) ?? null;
  return {
    id: row.id as string,
    date: row.date as string,
    kind: ((row.kind as string | null) ?? 'strength') as PlanKind,
    name: row.name as string,
    status: row.status as PlannedWorkoutDto['status'],
    created_by: row.created_by as PlannedWorkoutDto['created_by'],
    rationale: (row.rationale as string | null) ?? null,
    equipment_profile_id: (row.equipment_profile_id as string | null) ?? null,
    variant_group: (row.variant_group as string | null) ?? null,
    doc: row.doc as PlanDoc,
    doc_rev: (row.doc_rev as number | null) ?? 0,
    engine_warnings: (row.engine_warnings as Warning[] | null) ?? [],
    activity_id: (row.activity_id as string | null) ?? null,
    match_locked: row.match_locked === 1 || row.match_locked === true,
    start_time: startTime,
    remind_before_min: remindBeforeMin,
    ...planInstants(row.date as string, startTime, remindBeforeMin, timezone),
    created_at: row.created_at as string,
    updated_at: row.updated_at as string,
  };
}

function toRow(p: PlannedWorkoutDto): WireRow {
  return {
    id: p.id, date: p.date, name: p.name, status: p.status, created_by: p.created_by, rationale: p.rationale,
    equipment_profile_id: p.equipment_profile_id, variant_group: p.variant_group, doc: p.doc, doc_rev: p.doc_rev, engine_warnings: p.engine_warnings,
    start_time: p.start_time, remind_before_min: p.remind_before_min,
    kind: p.kind, activity_id: p.activity_id, match_locked: p.match_locked ? 1 : 0,
  };
}

const bad = (message: string) => new ApiError(400, 'bad_request', message);
const reminderNeedsStart = () => bad(REMINDER_NEEDS_START_MESSAGE);

/**
 * #34 - Training time per weekday: the weekly schedule's time for an untimed strength or run plan that is still planned,
 * so the coach can set it explicitly (start_time drives reminders, so it is never applied automatically).
 */
async function startTimeSuggestion(
  db: D1Database, userId: string, plan: { kind: PlanKind; date: string; status: string; start_time: string | null },
): Promise<{ start_time_suggestion: string } | Record<string, never>> {
  if (plan.start_time !== null || plan.status !== 'planned' || plan.kind === 'rest') return {};
  const time = slotTimeFor(await loadSlotTimes(db, userId), plan.date, plan.kind);
  return time === null ? {} : { start_time_suggestion: time };
}

const round = (v: number, dp: number): number => Math.round(v * 10 ** dp) / 10 ** dp;

/** Seconds per km as "m:ss", rounded to the second (359.6 s → "6:00"). */
export function formatPace(secondsPerKm: number): string {
  const total = Math.round(secondsPerKm);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
}

/** §4: `actual` for run plans holding a live activity, from that activity's distance, duration and heart rate. */
async function attachActuals(db: D1Database, userId: string, plans: PlannedWorkoutDto[]): Promise<PlannedWorkoutDto[]> {
  const ids = [...new Set(plans.filter((p) => p.kind === 'run' && p.activity_id !== null).map((p) => p.activity_id!))];
  if (ids.length === 0) return plans;
  const actuals = new Map<string, RunActual>();
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const { results } = await db
      .prepare(`SELECT id, started_at, ended_at, distance_m, hr_avg FROM activities
                 WHERE user_id = ? AND deleted_at IS NULL AND id IN (${chunk.map(() => '?').join(', ')})`)
      .bind(userId, ...chunk)
      .all<{ id: string; started_at: string; ended_at: string; distance_m: number | null; hr_avg: number | null }>();
    for (const a of results) {
      const minutes = (Date.parse(a.ended_at) - Date.parse(a.started_at)) / 60_000;
      if (!Number.isFinite(minutes) || minutes < 0) continue;
      const km = a.distance_m !== null && a.distance_m > 0 ? a.distance_m / 1000 : null;
      actuals.set(a.id, {
        activity_id: a.id,
        distance_km: km === null ? null : round(km, 2),
        duration_min: round(minutes, 1),
        pace: km === null || minutes === 0 ? null : formatPace((minutes * 60) / km),
        pace_min_per_km: km === null || minutes === 0 ? null : round(minutes / km, 2),
        hr_avg: a.hr_avg !== null && a.hr_avg > 0 ? Math.round(a.hr_avg) : null,
      });
    }
  }
  return plans.map((p) => {
    const actual = p.activity_id !== null ? actuals.get(p.activity_id) : undefined;
    return actual ? { ...p, actual } : p;
  });
}

export async function listPlannedWorkouts(
  db: D1Database, userId: string, from: string, to: string, opts: { actuals?: boolean } = {},
): Promise<PlannedWorkoutDto[]> {
  const span = daysBetween(from, to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'to' (${to}) is before 'from' (${from})`);
  if (span > MAX_PLAN_RANGE_DAYS) throw new ApiError(400, 'bad_request', `date range too large: at most ${MAX_PLAN_RANGE_DAYS} days`);
  const { results } = await db
    .prepare('SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND date >= ? AND date <= ? ORDER BY date, created_at')
    .bind(userId, from, to)
    .all<Record<string, unknown>>();
  const { timezone } = await loadPlanSettings(db, userId);
  const plans = results.map((r) => toDto(decodeRow(SYNC_TABLES.planned_workouts!, r), timezone));
  return opts.actuals ? attachActuals(db, userId, plans) : plans;
}

export async function getPlannedWorkout(db: D1Database, userId: string, id: string, timezone?: string): Promise<PlannedWorkoutDto> {
  const row = await readSyncedRow(db, userId, 'planned_workouts', id);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', `planned workout '${id}' not found; call get_planned_workouts(from, to) to list plan ids`);
  }
  return toDto(row, timezone ?? (await loadPlanSettings(db, userId)).timezone);
}

/** The doc and default name for `kind` from the tool input, falling back to the current plan's doc of the same kind. */
function resolveDoc(
  kind: PlanKind,
  input: { doc?: TemplateDoc; run?: z.input<typeof RunInput>; rest?: z.input<typeof RestFields> },
  current: PlannedWorkoutDto | null,
): { doc: PlanDoc; defaultName: string | null } {
  const same = current !== null && current.kind === kind;
  const others = (['doc', 'run', 'rest'] as const).filter((k) => input[k] !== undefined && k !== (kind === 'strength' ? 'doc' : kind));
  if (others.length > 0) {
    const what = others.map((k) => (k === 'doc' ? 'doc (strength only)' : `${k} (kind "${k}" only)`)).join(' and ');
    throw bad(`a ${kind} plan cannot take ${what}. Pass kind to change the plan's kind, with the matching doc, run or rest object.`);
  }
  if (kind === 'strength') {
    const doc = input.doc ?? (same ? (current.doc as TemplateDoc) : undefined);
    if (!doc) throw bad('a strength plan needs doc: a TemplateDoc with at least one block of exercises (see the doc format below). For a run use kind "run" with a run object; for a rest day use kind "rest".');
    return { doc, defaultName: null };
  }
  if (kind === 'run') {
    const fields = input.run ?? (same ? (current.doc as RunDoc) : undefined);
    if (!fields) throw bad('a run plan needs a run object, e.g. {"type":"easy","distance_km":8,"pace":{"from":"5:15","to":"5:30"}}; it needs at least one of distance_km, duration_min or description');
    const doc = RunDoc.parse({ ...fields, v: 1 });
    return { doc, defaultName: runTitle(doc.type) };
  }
  const note = input.rest?.note ?? (same && input.rest === undefined ? (current.doc as RestDoc).note : undefined);
  return { doc: note === undefined ? { v: 1 } : { v: 1, note }, defaultName: 'Rest' };
}

/** §3.4: kind-specific rules that do not need the database. */
function assertKindFields(kind: PlanKind, p: { variant_group: string | null; equipment_profile_id: string | null; start_time: string | null; remind_before_min: number | null }) {
  if (kind === 'strength') return;
  if (p.variant_group !== null) {
    throw bad(`${kind === 'run' ? 'run plans' : 'rest days'} cannot be in a variant group: variants are location alternatives for strength sessions. Leave variant_group out (or pass null)${kind === 'run' ? '; a run can share its date with strength plans and other runs' : ''}.`);
  }
  if (p.equipment_profile_id !== null) throw bad('equipment_profile applies only to strength plans; leave it out (or pass null) for runs and rest days.');
  if (kind === 'rest' && (p.start_time !== null || p.remind_before_min !== null)) {
    throw bad('rest days have no start_time and no reminder; leave both out (or pass null).');
  }
}

interface OtherPlanRef { id: string; name: string; kind: PlanKind; status: string; start_time: string | null }

/**
 * §3.4 exclusive rest: a rest plan cannot share its date with another live, non-skipped plan of any kind, and no plan
 * can join a date that has one. Skipped plans (and a skipped candidate) never conflict.
 */
async function assertRestExclusive(
  db: D1Database, userId: string, plan: { id: string | null; date: string; kind: PlanKind; status: string },
): Promise<void> {
  if (plan.status === 'skipped') return;
  const { results } = await db
    .prepare(`SELECT id, name, kind, status, start_time FROM planned_workouts
               WHERE user_id = ? AND date = ? AND deleted_at IS NULL AND status <> 'skipped' AND id <> ? ORDER BY created_at, id`)
    .bind(userId, plan.date, plan.id ?? '')
    .all<OtherPlanRef>();
  const conflicts = plan.kind === 'rest' ? results : results.filter((r) => r.kind === 'rest');
  if (conflicts.length === 0) return;
  const list = conflicts.map((r) => `"${r.name}" (${r.kind}, ${r.status}, id ${r.id})`).join('; ');
  const message = plan.kind === 'rest'
    ? `rest_conflict: ${plan.date} already has ${conflicts.length === 1 ? 'a plan' : `${conflicts.length} plans`}: ${list}. A rest day must be the only plan on its date. ` +
      'To make it a rest day, delete those plans (delete_planned_workout), set them to skipped (update_planned_workout status "skipped") ' +
      'or turn one of them into the rest day (update_planned_workout with kind "rest"); otherwise put the rest day on another date.'
    : `rest_conflict: ${plan.date} is a rest day: ${list}. A rest day must be the only plan on its date. ` +
      'To train that day, delete the rest plan (delete_planned_workout), set it to skipped, or turn it into this session ' +
      '(update_planned_workout with its id and the new kind); otherwise plan the session on another date.';
  throw new ApiError(409, 'rest_conflict', message, { other_plans: conflicts });
}

/** Warnings that depend on the doc alone, recomputed when a started plan's doc changes. */
const DOC_SAFETY_CODES: ReadonlySet<string> = new Set(['equipment_missing', 'avoided_exercise', 'limitation', 'load_unavailable']);

/** Engine warnings for a plan of any kind (rest days get none). */
async function warningsFor(
  db: D1Database, userId: string,
  p: { id: string | null; kind: PlanKind; date: string; doc: PlanDoc; start_time: string | null; variant_group: string | null },
  profile: EquipmentProfileDto | null, now: number,
): Promise<Warning[]> {
  const excludePlanId = p.id ?? undefined;
  if (p.kind === 'strength') {
    return (await validatePlanForUser(db, userId, {
      date: p.date, doc: p.doc as TemplateDoc, profile, excludePlanId, variantGroup: p.variant_group, startTime: p.start_time,
    }, now)).warnings;
  }
  if (p.kind === 'run') {
    return (await validateRunPlanForUser(db, userId, { date: p.date, doc: p.doc as RunDoc, startTime: p.start_time, excludePlanId }, now)).warnings;
  }
  return [];
}

/**
 * §3.5: after Claude writes a run plan, or turns a run into another kind, the plan's date and its old date are
 * re-matched: the plan may take a run already imported, and a run it gave up may go to another plan on the old date.
 */
async function matchAfterWrite(db: D1Database, userId: string, kinds: PlanKind[], dates: string[]): Promise<boolean> {
  if (!kinds.includes('run')) return false;
  return (await reconcileRunMatches(db, userId, dates)) > 0;
}

export async function createPlannedWorkout(
  db: D1Database, userId: string, input: CreatePlanInput, opts: { createdBy: 'claude' | 'user'; now: number },
) {
  const kind = input.kind ?? 'strength';
  const { doc, defaultName } = resolveDoc(kind, input, null);
  const name = input.name ?? defaultName;
  if (name === null) throw bad('name is required for a strength plan, e.g. "Push A"');
  const startTime = input.start_time ?? null;
  const remindBeforeMin = input.remind_before_min ?? null;
  assertKindFields(kind, {
    variant_group: input.variant_group ?? null, equipment_profile_id: input.equipment_profile ?? null, start_time: startTime, remind_before_min: remindBeforeMin,
  });
  if (remindBeforeMin !== null && startTime === null) throw reminderNeedsStart();
  await assertRestExclusive(db, userId, { id: null, date: input.date, kind, status: 'planned' });
  const profile = input.equipment_profile ? await resolveEquipmentProfile(db, userId, input.equipment_profile) : null;
  const warnings = await warningsFor(db, userId, {
    id: null, kind, date: input.date, doc, start_time: startTime, variant_group: input.variant_group ?? null,
  }, profile, opts.now);
  const { timezone } = await loadPlanSettings(db, userId);
  const id = uuidv7();
  let row = await writeSyncedRow(db, userId, 'planned_workouts', {
    id, date: input.date, name, status: 'planned', created_by: opts.createdBy, rationale: input.rationale,
    equipment_profile_id: profile?.id ?? null, variant_group: input.variant_group ?? null, doc, doc_rev: 0, engine_warnings: warnings,
    start_time: startTime, remind_before_min: remindBeforeMin, kind, activity_id: null, match_locked: 0,
  });
  if (await matchAfterWrite(db, userId, [kind], [input.date])) row = (await readSyncedRow(db, userId, 'planned_workouts', id))!;
  const others = (await listPlannedWorkouts(db, userId, input.date, input.date)).filter((p) => p.id !== id);
  return {
    kind,
    planned_workout: toDto(row, timezone),
    warnings,
    ...(await startTimeSuggestion(db, userId, { kind, date: input.date, status: 'planned', start_time: startTime })),
    other_plans_on_date: others.map((p) => ({
      id: p.id, kind: p.kind, name: p.name, status: p.status, variant_group: p.variant_group, equipment_profile_id: p.equipment_profile_id,
      start_time: p.start_time,
    })),
  };
}

export async function updatePlannedWorkout(db: D1Database, userId: string, input: UpdatePlanInput, now: number) {
  const { timezone } = await loadPlanSettings(db, userId);
  const current = await getPlannedWorkout(db, userId, input.id, timezone);
  const kind = input.kind ?? current.kind;
  const kindChanges = kind !== current.kind;
  // Notifications §6.3: clearing start_time clears the reminder too (unless a reminder is passed, which then fails).
  // A plan turned into a rest day drops its time and reminder.
  const toRest = kindChanges && kind === 'rest';
  const startTime = input.start_time === undefined ? (toRest ? null : current.start_time) : input.start_time;
  const clearsReminder = input.start_time === null && input.remind_before_min === undefined && current.remind_before_min !== null;
  const remindBeforeMin = input.remind_before_min !== undefined ? input.remind_before_min
    : input.start_time === null || toRest ? null : current.remind_before_min;
  const changesTime = startTime !== current.start_time || remindBeforeMin !== current.remind_before_min;
  const changesDoc = input.doc !== undefined || input.run !== undefined || input.rest !== undefined || kindChanges;
  // The user's own progress is never undone. A done plan is fully locked. A started plan keeps its date, kind, status,
  // equipment profile, variant group, time and reminder, but the coach may still change the doc of a strength session
  // (and its name and rationale): the app applies the new doc to the exercises with no logged sets.
  // Only started → done may follow once a plan is started.
  const changesStatus = input.status !== undefined && input.status !== current.status
    && !(current.status === 'started' && input.status === 'done');
  const changesVariant = input.variant_group !== undefined && input.variant_group !== current.variant_group;
  const changesPlace = input.date !== undefined || kindChanges || input.equipment_profile !== undefined || changesVariant || changesTime;
  const lockedStarted = current.status === 'started' && (changesPlace || changesStatus || (changesDoc && current.kind !== 'strength'));
  const lockedDone = current.status === 'done'
    && (changesPlace || changesStatus || changesDoc || input.name !== undefined || input.rationale !== undefined);
  if (lockedStarted || lockedDone) {
    throw new ApiError(409, 'conflict',
      current.status === 'done'
        ? `planned workout '${current.id}' is already done; its status, kind, date, doc, equipment profile, start time and reminder can no longer change. Create a new plan instead.`
        : `planned workout '${current.id}' is already started; its status, kind, date, equipment profile, variant group, start time and reminder can no longer change (its exercises, name and rationale can). Create a new plan instead.`);
  }

  const { doc, defaultName } = changesDoc ? resolveDoc(kind, input, current) : { doc: current.doc, defaultName: null };
  // A run's default name follows its type; a name Claude chose is kept.
  const keepsDefaultName = current.kind === 'run' && current.name === runTitle((current.doc as RunDoc).type);
  let name = input.name ?? (kindChanges || (kind === 'run' && keepsDefaultName) ? defaultName : current.name) ?? null;
  if (name === null) {
    if (kindChanges) throw bad('pass name when you turn a plan into a strength session, e.g. "Push A"');
    name = current.name;
  }

  // A plan that stops being a strength session leaves its variant group and equipment profile.
  const leavesStrength = kindChanges && current.kind === 'strength';
  const variantGroup = input.variant_group !== undefined ? input.variant_group : leavesStrength ? null : current.variant_group;
  let profile: EquipmentProfileDto | null;
  if (input.equipment_profile === null) profile = null;
  else if (input.equipment_profile !== undefined) profile = await resolveEquipmentProfile(db, userId, input.equipment_profile);
  else if (leavesStrength) profile = null;
  else profile = current.equipment_profile_id ? await findEquipmentProfile(db, userId, current.equipment_profile_id) : null;
  const profileId = input.equipment_profile === undefined && !leavesStrength ? current.equipment_profile_id : (profile?.id ?? null);

  const next: PlannedWorkoutDto = {
    ...current,
    kind,
    date: input.date ?? current.date,
    name,
    doc,
    doc_rev: changesDoc ? current.doc_rev + 1 : current.doc_rev,
    rationale: input.rationale ?? current.rationale,
    variant_group: variantGroup,
    status: input.status ?? current.status,
    equipment_profile_id: profileId,
    start_time: startTime,
    remind_before_min: remindBeforeMin,
    // A run's match belongs to its date and kind: changing either drops an automatic match.
    ...(kindChanges || (input.date !== undefined && input.date !== current.date) ? { activity_id: null, match_locked: false } : {}),
  };
  assertKindFields(kind, next);
  if (remindBeforeMin !== null && startTime === null) throw reminderNeedsStart();
  await assertRestExclusive(db, userId, { id: current.id, date: next.date, kind, status: next.status });

  let warnings = current.engine_warnings;
  const target = { id: current.id, kind, date: next.date, doc: next.doc, start_time: next.start_time, variant_group: next.variant_group };
  if (next.status === 'planned') {
    warnings = await warningsFor(db, userId, target, profile, now);
  } else if (next.status === 'started' && changesDoc) {
    // #33 - Edit a started plan: the time-based warnings would count the session's own logged sets, so they stay as
    // stored; the checks that read only the doc (equipment, avoid list, limitations) run on the new doc.
    const fresh = (await warningsFor(db, userId, target, profile, now)).filter((w) => DOC_SAFETY_CODES.has(w.code));
    warnings = [...current.engine_warnings.filter((w) => !DOC_SAFETY_CODES.has(w.code)), ...fresh];
  }
  let row = await writeSyncedRow(db, userId, 'planned_workouts', toRow({ ...next, engine_warnings: warnings }));
  if (await matchAfterWrite(db, userId, [current.kind, kind], [current.date, next.date])) row = (await readSyncedRow(db, userId, 'planned_workouts', current.id))!;
  return {
    kind,
    planned_workout: toDto(row, timezone),
    warnings,
    ...(await startTimeSuggestion(db, userId, next)),
    ...(current.status === 'started' && changesDoc
      ? { note: 'The app applies this to exercises with no logged sets; exercises already started keep what was logged.' } : {}),
    ...(clearsReminder ? { note: 'start_time was cleared, so remind_before_min was cleared too: the plan is untimed and the app sends no reminder.' } : {}),
  };
}

export async function deletePlannedWorkout(db: D1Database, userId: string, id: string): Promise<{ deleted: string }> {
  const current = await getPlannedWorkout(db, userId, id);
  if (current.status === 'started' || current.status === 'done') {
    throw new ApiError(409, 'conflict', `planned workout '${id}' is ${current.status}; it is part of the training history and cannot be deleted`);
  }
  await writeSyncedRow(db, userId, 'planned_workouts', { ...toRow(current), deleted_at: nowIso() });
  return { deleted: id };
}

/** What Claude may send to update_planned_workout: the app alone marks a plan started or done (through sync). */
export const UpdatePlanToolInput = UpdatePlanInput.extend({
  status: z.enum(['planned', 'skipped']).optional().describe('planned or skipped; the app sets started and done (runs are done when a Health run matches)'),
});

/** get_training_state.upcoming: every plan from today to 6 days ahead, by date and start time, with its kind. */
export async function listUpcomingPlans(db: D1Database, userId: string, now: number) {
  const { timezone } = await loadPlanSettings(db, userId);
  const today = localDate(new Date(now).toISOString(), timezone);
  const plans = await listPlannedWorkouts(db, userId, today, addDays(today, 6));
  return plans
    .sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : (a.start_time ?? '99:99') < (b.start_time ?? '99:99') ? -1 : (a.start_time ?? '99:99') > (b.start_time ?? '99:99') ? 1 : 0))
    .map((p) => ({
      id: p.id, date: p.date, kind: p.kind, name: p.name, status: p.status, start_time: p.start_time,
      ...(p.kind === 'run' ? { run: p.doc as RunDoc, activity_id: p.activity_id } : {}),
      ...(p.kind === 'rest' && (p.doc as RestDoc).note !== undefined ? { note: (p.doc as RestDoc).note } : {}),
    }));
}
