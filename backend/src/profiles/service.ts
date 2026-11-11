import { z } from 'zod';
import { readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { AvailableLoads, parseAvailableLoads } from '../shared/available-loads';
import { EQUIPMENT, normaliseEquipment } from '../shared/vocab';

export interface EquipmentProfileDto {
  id: string; name: string; equipment: string[]; default_weekdays: number[]; available_loads: AvailableLoads;
}

function jsonArray<T>(v: unknown): T[] {
  if (Array.isArray(v)) return v as T[];
  if (typeof v !== 'string') return [];
  try {
    const parsed: unknown = JSON.parse(v);
    return Array.isArray(parsed) ? (parsed as T[]) : [];
  } catch {
    return [];
  }
}

export async function listEquipmentProfiles(db: D1Database, userId: string): Promise<EquipmentProfileDto[]> {
  const { results } = await db
    .prepare('SELECT id, name, equipment, default_weekdays, available_loads FROM equipment_profiles WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId)
    .all<{ id: string; name: string; equipment: string; default_weekdays: string; available_loads: string | null }>();
  return results.map((r) => ({
    id: r.id, name: r.name, equipment: jsonArray<string>(r.equipment), default_weekdays: jsonArray<number>(r.default_weekdays),
    available_loads: parseAvailableLoads(r.available_loads),
  }));
}

export async function findEquipmentProfile(db: D1Database, userId: string, id: string): Promise<EquipmentProfileDto | null> {
  return (await listEquipmentProfiles(db, userId)).find((p) => p.id === id) ?? null;
}

/** Finds a profile by id, or by case-insensitive name. The error lists the valid choices. */
export async function resolveEquipmentProfile(db: D1Database, userId: string, idOrName: string): Promise<EquipmentProfileDto> {
  const profiles = await listEquipmentProfiles(db, userId);
  const byId = profiles.find((p) => p.id === idOrName);
  if (byId) return byId;
  const key = idOrName.trim().toLowerCase();
  const byName = profiles.filter((p) => p.name.trim().toLowerCase() === key);
  if (byName.length === 1) return byName[0]!;
  const available = profiles.map((p) => `${p.name} (id ${p.id})`).join(', ');
  if (byName.length > 1) {
    throw new ApiError(400, 'bad_request', `equipment profile name '${idOrName}' is ambiguous; pass one of these ids: ${available}`);
  }
  if (profiles.length === 0) {
    throw new ApiError(404, 'not_found', `equipment profile '${idOrName}' not found; this user has no equipment profiles yet, so omit equipment_profile`);
  }
  throw new ApiError(404, 'not_found', `equipment profile '${idOrName}' not found; available profiles: ${available}`);
}

// ---------- v1.1 writes (MCP parity) ----------

const Weekdays = z.array(z.number().int().min(1).max(7)).max(7).describe('ISO weekdays this profile is the default for: 1 = Monday … 7 = Sunday');
const LOADS_HELP =
  'The loads that really exist here, so next_target and plans only use weights that can be loaded. stacks: cable or machine stacks, each with ' +
  'exercise_ids (the exercises that use it) and either kg (every load, e.g. [11, 18, 25, 32, 39, 45, 52, 59]) or step_kg + min_kg + max_kg; ' +
  'dumbbells_kg: the dumbbells, per dumbbell (logged weights are pairs, 2 x each). A plan weight that does not exist gets a load_unavailable warning.';
const EquipmentList = z.array(z.string().min(1).max(40)).max(20)
  .describe(`Equipment from the vocabulary: ${EQUIPMENT.join(', ')}. [] or ["bodyweight"] means body weight only`);

export const CreateProfileInput = z.object({
  name: z.string().trim().min(1).max(60).describe('e.g. "Gym", "Home", "Travel"'),
  equipment: EquipmentList,
  default_weekdays: Weekdays.default([]),
  available_loads: AvailableLoads.optional().describe(LOADS_HELP),
});
export type CreateProfileInput = z.infer<typeof CreateProfileInput>;

export const UpdateProfileInput = z.object({
  profile: z.string().min(1).describe('Profile id or name from list_equipment_profiles'),
  name: z.string().trim().min(1).max(60).optional(),
  equipment: EquipmentList.optional().describe('Replaces the equipment list'),
  default_weekdays: Weekdays.optional(),
  available_loads: AvailableLoads.optional().describe(`Replaces all of available_loads. ${LOADS_HELP}`),
});
export type UpdateProfileInput = z.infer<typeof UpdateProfileInput>;

const weekdays = (days: number[]) => [...new Set(days)].sort((a, b) => a - b);

function profileView(row: WireRow) {
  return {
    id: row.id as string, name: row.name as string, equipment: jsonArray<string>(row.equipment),
    default_weekdays: jsonArray<number>(row.default_weekdays), sort: Number(row.sort ?? 0),
    available_loads: parseAvailableLoads(row.available_loads),
  };
}

function assertUniqueName(profiles: EquipmentProfileDto[], name: string, exceptId?: string): void {
  const clash = profiles.find((p) => p.id !== exceptId && p.name.trim().toLowerCase() === name.trim().toLowerCase());
  if (clash) throw new ApiError(409, 'conflict', `an equipment profile named '${clash.name}' already exists (id ${clash.id}); update it or pick another name`);
}

export async function createEquipmentProfile(db: D1Database, userId: string, input: CreateProfileInput) {
  const profiles = await listEquipmentProfiles(db, userId);
  assertUniqueName(profiles, input.name);
  const equipment = normaliseEquipment(input.equipment);
  const next = await db.prepare('SELECT COALESCE(MAX(sort), -1) + 1 AS sort FROM equipment_profiles WHERE user_id = ? AND deleted_at IS NULL')
    .bind(userId).first<{ sort: number }>();
  const row = await writeSyncedRow(db, userId, 'equipment_profiles', {
    id: uuidv7(), name: input.name, equipment, default_weekdays: weekdays(input.default_weekdays), sort: next?.sort ?? 0,
    available_loads: input.available_loads ?? null,
  });
  return { equipment_profile: profileView(row) };
}

async function requireProfileRow(db: D1Database, userId: string, idOrName: string): Promise<WireRow> {
  const profile = await resolveEquipmentProfile(db, userId, idOrName);
  const row = await readSyncedRow(db, userId, 'equipment_profiles', profile.id);
  if (!row || row.deleted_at) throw new ApiError(404, 'not_found', `equipment profile '${idOrName}' not found; call list_equipment_profiles`);
  return row;
}

export async function updateEquipmentProfile(db: D1Database, userId: string, input: UpdateProfileInput) {
  const row = await requireProfileRow(db, userId, input.profile);
  if (input.name !== undefined) assertUniqueName(await listEquipmentProfiles(db, userId), input.name, row.id as string);
  const saved = await writeSyncedRow(db, userId, 'equipment_profiles', {
    ...row,
    name: input.name ?? row.name,
    equipment: input.equipment ? normaliseEquipment(input.equipment) : row.equipment,
    default_weekdays: input.default_weekdays ? weekdays(input.default_weekdays) : row.default_weekdays,
    available_loads: input.available_loads ?? row.available_loads,
  });
  return { equipment_profile: profileView(saved) };
}

export async function deleteEquipmentProfile(db: D1Database, userId: string, idOrName: string) {
  const row = await requireProfileRow(db, userId, idOrName);
  await writeSyncedRow(db, userId, 'equipment_profiles', { ...row, deleted_at: new Date().toISOString() });
  return { deleted: row.id, name: row.name };
}
