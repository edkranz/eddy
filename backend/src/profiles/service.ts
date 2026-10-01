import { ApiError } from '../lib/errors';

export interface EquipmentProfileDto { id: string; name: string; equipment: string[]; default_weekdays: number[] }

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
    .prepare('SELECT id, name, equipment, default_weekdays FROM equipment_profiles WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId)
    .all<{ id: string; name: string; equipment: string; default_weekdays: string }>();
  return results.map((r) => ({ id: r.id, name: r.name, equipment: jsonArray<string>(r.equipment), default_weekdays: jsonArray<number>(r.default_weekdays) }));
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
