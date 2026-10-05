import { z } from 'zod';
import { liveRowsWhere, writeSyncedRows, type WireRow } from '../db/server-write';
import { effectiveTauH, OVERRIDE_BOUNDS, resolveMuscleParams } from '../engine/params';
import type { MuscleOverride, MuscleParams } from '../engine/types';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { rankByName } from '../lib/fuzzy';

const B = OVERRIDE_BOUNDS;
export const SetMuscleOverrideInput = z.object({
  muscle_id: z.string().min(1).describe('Canonical muscle id, e.g. "chest", "quads"'),
  tau_h: z.number().min(B.tauH.min).max(B.tauH.max).nullable().optional()
    .describe(`Recovery time constant in hours (${B.tauH.min}-${B.tauH.max}); larger = slower recovery. null uses the reference value`),
  capacity_c: z.number().min(B.capacityC.min).max(B.capacityC.max).nullable().optional()
    .describe(`Fatigue capacity in hard sets (${B.capacityC.min}-${B.capacityC.max}); larger = each set fatigues less`),
  weekly_target_min: z.number().min(B.weekly.min).max(B.weekly.max).nullable().optional().describe('Weekly hard-set target, lower bound'),
  weekly_target_max: z.number().min(B.weekly.min).max(B.weekly.max).nullable().optional().describe('Weekly hard-set target, upper bound'),
});
export type SetMuscleOverrideInput = z.infer<typeof SetMuscleOverrideInput>;

interface MuscleRow { id: string; name: string; tau_h: number; capacity_c: number; weekly_target_min: number; weekly_target_max: number }

async function loadMuscles(db: D1Database): Promise<MuscleRow[]> {
  return (await db.prepare('SELECT id, name, tau_h, capacity_c, weekly_target_min, weekly_target_max FROM muscles ORDER BY id').all<MuscleRow>()).results;
}

async function loadOverrides(db: D1Database, userId: string): Promise<WireRow[]> {
  const { results } = await db
    .prepare('SELECT * FROM user_muscle_overrides WHERE user_id = ? AND deleted_at IS NULL ORDER BY updated_at ASC, id ASC')
    .bind(userId).all<WireRow>();
  return results;
}

function requireMuscle(muscles: MuscleRow[], id: string): MuscleRow {
  const m = muscles.find((x) => x.id === id);
  if (m) return m;
  const near = rankByName(id.replace(/_/g, ' '), muscles, (x) => [x.id.replace(/_/g, ' '), x.name], 3).filter((r) => r.score >= 0.2).map((r) => `'${r.item.id}'`);
  throw new ApiError(404, 'not_found',
    `muscle '${id}' not found${near.length ? `; did you mean ${near.join(' or ')}?` : ''}. Valid muscles: ${muscles.map((x) => x.id).join(', ')}`);
}

const toRef = (m: MuscleRow): MuscleParams => ({ id: m.id, tauH: m.tau_h, capacityC: m.capacity_c, weeklyMin: m.weekly_target_min, weeklyMax: m.weekly_target_max });
const toOverride = (o: WireRow): MuscleOverride => ({
  muscleId: o.muscle_id as string, tauH: (o.tau_h as number | null) ?? null, capacityC: (o.capacity_c as number | null) ?? null,
  weeklyMin: (o.weekly_target_min as number | null) ?? null, weeklyMax: (o.weekly_target_max as number | null) ?? null,
});

export async function getMuscleParams(db: D1Database, userId: string, muscleId?: string) {
  const [muscles, overrides, settings] = await Promise.all([
    loadMuscles(db), loadOverrides(db, userId),
    db.prepare('SELECT training_status FROM user_settings WHERE id = ? AND user_id = ?').bind(userId, userId).first<{ training_status: string }>(),
  ]);
  const selected = muscleId ? [requireMuscle(muscles, muscleId)] : muscles;
  const status = settings?.training_status === 'untrained' ? 'untrained' : 'trained';
  const effective = new Map(resolveMuscleParams(selected.map(toRef), overrides.map(toOverride)).map((p) => [p.id, p]));
  const latest = new Map<string, WireRow>();
  for (const o of overrides) latest.set(o.muscle_id as string, o);
  return {
    training_status: status,
    bounds: { tau_h: B.tauH, capacity_c: B.capacityC, weekly_target: B.weekly },
    muscles: selected.map((m) => {
      const e = effective.get(m.id)!;
      const o = latest.get(m.id);
      return {
        id: m.id, name: m.name,
        reference: { tau_h: m.tau_h, capacity_c: m.capacity_c, weekly_target_min: m.weekly_target_min, weekly_target_max: m.weekly_target_max },
        override: o ? { id: o.id, tau_h: o.tau_h ?? null, capacity_c: o.capacity_c ?? null, weekly_target_min: o.weekly_target_min ?? null, weekly_target_max: o.weekly_target_max ?? null } : null,
        effective: { tau_h: e.tauH, capacity_c: e.capacityC, weekly_target_min: e.weeklyMin, weekly_target_max: e.weeklyMax, tau_h_with_status: Math.round(effectiveTauH(e.tauH, status) * 10) / 10 },
      };
    }),
  };
}

export async function setMuscleOverride(db: D1Database, userId: string, input: SetMuscleOverrideInput) {
  const { muscle_id, ...fields } = input;
  if (Object.values(fields).every((v) => v === undefined)) {
    throw new ApiError(400, 'bad_request', 'pass at least one of tau_h, capacity_c, weekly_target_min, weekly_target_max (null resets that field)');
  }
  const muscle = requireMuscle(await loadMuscles(db), muscle_id);
  const rows = await liveRowsWhere(db, userId, 'user_muscle_overrides', 'muscle_id', [muscle.id]);
  rows.sort((a, b) => String(a.updated_at).localeCompare(String(b.updated_at)) || String(a.id).localeCompare(String(b.id)));
  const current = rows.at(-1);
  const next: WireRow = current
    ? { ...current }
    : { id: uuidv7(), muscle_id: muscle.id, tau_h: null, capacity_c: null, weekly_target_min: null, weekly_target_max: null };
  for (const [k, v] of Object.entries(fields)) if (v !== undefined) next[k] = v;
  const min = (next.weekly_target_min as number | null) ?? muscle.weekly_target_min;
  const max = (next.weekly_target_max as number | null) ?? muscle.weekly_target_max;
  if (max < min) throw new ApiError(400, 'bad_request', `weekly_target_max (${max}) is below weekly_target_min (${min}) for ${muscle.id}`);
  // One override row per muscle: older duplicates (from several devices) are tombstoned in the same batch.
  const at = new Date().toISOString();
  await writeSyncedRows(db, userId, [
    ...rows.slice(0, -1).map((r) => ({ table: 'user_muscle_overrides', row: { ...r, deleted_at: at } })),
    { table: 'user_muscle_overrides', row: next },
  ]);
  return getMuscleParams(db, userId, muscle.id);
}

export async function resetMuscleOverride(db: D1Database, userId: string, muscleId: string) {
  const all = muscleId === 'all';
  if (!all) requireMuscle(await loadMuscles(db), muscleId);
  const rows = all ? await loadOverrides(db, userId) : await liveRowsWhere(db, userId, 'user_muscle_overrides', 'muscle_id', [muscleId]);
  if (rows.length === 0) return { reset: [], note: all ? 'No overrides were set.' : `${muscleId} already uses the reference values.` };
  const at = new Date().toISOString();
  for (let i = 0; i < rows.length; i += 200) {
    await writeSyncedRows(db, userId, rows.slice(i, i + 200).map((r) => ({ table: 'user_muscle_overrides', row: { ...r, deleted_at: at } })));
  }
  return { reset: [...new Set(rows.map((r) => r.muscle_id as string))].sort() };
}
