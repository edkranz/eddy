import { z } from 'zod';
import { decodeRow, readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import { daysBetween } from '../lib/zoned';
import { findEquipmentProfile, resolveEquipmentProfile, type EquipmentProfileDto } from '../profiles/service';
import { LocalDate, PlannedStatus, type PlannedWorkoutDto, type Warning } from '../shared/plans';
import { TemplateDoc } from '../shared/template-doc';
import { validatePlanForUser } from './validation-service';

export const MAX_PLAN_RANGE_DAYS = 62;

export const CreatePlanInput = z.object({
  date: LocalDate,
  name: z.string().trim().min(1).max(120).describe('Short session name shown in the app, e.g. "Push A"'),
  doc: TemplateDoc,
  rationale: z.string().trim().min(1).max(4000).describe('2-5 sentences citing recovery %, weekly sets and progression targets'),
  equipment_profile: z.string().min(1).optional().describe('Equipment profile id or name, from list_equipment_profiles'),
  variant_group: z.string().trim().min(1).max(64).optional().describe('Same value on alternative plans for the same day, e.g. the date'),
});
export type CreatePlanInput = z.infer<typeof CreatePlanInput>;

export const UpdatePlanInput = z.object({
  id: z.string().min(1).describe('Planned workout id from get_planned_workouts'),
  date: LocalDate.optional(),
  name: z.string().trim().min(1).max(120).optional(),
  doc: TemplateDoc.optional(),
  rationale: z.string().trim().min(1).max(4000).optional(),
  equipment_profile: z.string().min(1).nullable().optional().describe('Profile id or name; null clears it'),
  variant_group: z.string().trim().min(1).max(64).nullable().optional(),
  status: PlannedStatus.optional(),
});
export type UpdatePlanInput = z.infer<typeof UpdatePlanInput>;

function toDto(row: WireRow): PlannedWorkoutDto {
  return {
    id: row.id as string,
    date: row.date as string,
    name: row.name as string,
    status: row.status as PlannedWorkoutDto['status'],
    created_by: row.created_by as PlannedWorkoutDto['created_by'],
    rationale: (row.rationale as string | null) ?? null,
    equipment_profile_id: (row.equipment_profile_id as string | null) ?? null,
    variant_group: (row.variant_group as string | null) ?? null,
    doc: row.doc as TemplateDoc,
    engine_warnings: (row.engine_warnings as Warning[] | null) ?? [],
    created_at: row.created_at as string,
    updated_at: row.updated_at as string,
  };
}

function toRow(p: PlannedWorkoutDto): WireRow {
  return {
    id: p.id, date: p.date, name: p.name, status: p.status, created_by: p.created_by, rationale: p.rationale,
    equipment_profile_id: p.equipment_profile_id, variant_group: p.variant_group, doc: p.doc, engine_warnings: p.engine_warnings,
  };
}

export async function listPlannedWorkouts(db: D1Database, userId: string, from: string, to: string): Promise<PlannedWorkoutDto[]> {
  const span = daysBetween(from, to);
  if (span < 0) throw new ApiError(400, 'bad_request', `'to' (${to}) is before 'from' (${from})`);
  if (span > MAX_PLAN_RANGE_DAYS) throw new ApiError(400, 'bad_request', `date range too large: at most ${MAX_PLAN_RANGE_DAYS} days`);
  const { results } = await db
    .prepare('SELECT * FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND date >= ? AND date <= ? ORDER BY date, created_at')
    .bind(userId, from, to)
    .all<Record<string, unknown>>();
  return results.map((r) => toDto(decodeRow(SYNC_TABLES.planned_workouts!, r)));
}

export async function getPlannedWorkout(db: D1Database, userId: string, id: string): Promise<PlannedWorkoutDto> {
  const row = await readSyncedRow(db, userId, 'planned_workouts', id);
  if (!row || row.deleted_at) {
    throw new ApiError(404, 'not_found', `planned workout '${id}' not found; call get_planned_workouts(from, to) to list plan ids`);
  }
  return toDto(row);
}

export async function createPlannedWorkout(
  db: D1Database, userId: string, input: CreatePlanInput, opts: { createdBy: 'claude' | 'user'; now: number },
) {
  const profile = input.equipment_profile ? await resolveEquipmentProfile(db, userId, input.equipment_profile) : null;
  const { warnings } = await validatePlanForUser(db, userId, { date: input.date, doc: input.doc, profile, variantGroup: input.variant_group ?? null }, opts.now);
  const id = uuidv7();
  const row = await writeSyncedRow(db, userId, 'planned_workouts', {
    id, date: input.date, name: input.name, status: 'planned', created_by: opts.createdBy, rationale: input.rationale,
    equipment_profile_id: profile?.id ?? null, variant_group: input.variant_group ?? null, doc: input.doc, engine_warnings: warnings,
  });
  const others = (await listPlannedWorkouts(db, userId, input.date, input.date)).filter((p) => p.id !== id);
  return {
    planned_workout: toDto(row),
    warnings,
    other_plans_on_date: others.map((p) => ({ id: p.id, name: p.name, status: p.status, variant_group: p.variant_group, equipment_profile_id: p.equipment_profile_id })),
  };
}

export async function updatePlannedWorkout(db: D1Database, userId: string, input: UpdatePlanInput, now: number) {
  const current = await getPlannedWorkout(db, userId, input.id);
  const changesContent = input.doc !== undefined || input.date !== undefined || input.equipment_profile !== undefined;
  const locked = current.status === 'started' || current.status === 'done';
  // The user's own progress is never undone: only started → done may follow once a plan is started.
  const changesStatus = input.status !== undefined && input.status !== current.status
    && !(current.status === 'started' && input.status === 'done');
  if (locked && (changesContent || changesStatus)) {
    throw new ApiError(409, 'conflict',
      `planned workout '${current.id}' is already ${current.status}; its status, date, doc and equipment profile can no longer change. Create a new plan instead.`);
  }

  let profile: EquipmentProfileDto | null;
  if (input.equipment_profile === null) profile = null;
  else if (input.equipment_profile !== undefined) profile = await resolveEquipmentProfile(db, userId, input.equipment_profile);
  else profile = current.equipment_profile_id ? await findEquipmentProfile(db, userId, current.equipment_profile_id) : null;

  const next: PlannedWorkoutDto = {
    ...current,
    date: input.date ?? current.date,
    name: input.name ?? current.name,
    doc: input.doc ?? current.doc,
    rationale: input.rationale ?? current.rationale,
    variant_group: input.variant_group === undefined ? current.variant_group : input.variant_group,
    status: input.status ?? current.status,
    equipment_profile_id: input.equipment_profile === undefined ? current.equipment_profile_id : (profile?.id ?? null),
  };

  let warnings = current.engine_warnings;
  if (next.status === 'planned') {
    ({ warnings } = await validatePlanForUser(db, userId, { date: next.date, doc: next.doc, profile, excludePlanId: current.id, variantGroup: next.variant_group }, now));
  }
  const row = await writeSyncedRow(db, userId, 'planned_workouts', toRow({ ...next, engine_warnings: warnings }));
  return { planned_workout: toDto(row), warnings };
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
  status: z.enum(['planned', 'skipped']).optional().describe('planned or skipped; the app sets started and done'),
});
