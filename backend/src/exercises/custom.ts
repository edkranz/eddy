import { z } from 'zod';
import { decodeRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { rankByName } from '../lib/fuzzy';
import { uuidv7 } from '../lib/ids';
import { resolveNamed } from '../lib/resolve-named';
import { EQUIPMENT, normaliseEquipment } from '../shared/vocab';
import { loadCatalog } from './catalog';
import { EXERCISE_CATEGORIES } from './search';
import { suggestExercises } from './suggest';

export const TRACKING_TYPES = ['weight_reps', 'bodyweight_reps', 'hold', 'reps_per_side', 'hold_per_side', 'duration', 'distance_duration'] as const;
const MuscleIds = z.array(z.string().min(1).max(40)).max(12);

const fields = {
  name: z.string().trim().min(1).max(120),
  category: z.enum(EXERCISE_CATEGORIES),
  tracking_type: z.enum(TRACKING_TYPES)
    .describe('weight_reps (loaded lifts), bodyweight_reps, hold, reps_per_side, hold_per_side, duration, distance_duration. Hold, hold_per_side and distance_duration sets can also record weight_kg (weighted holds and carries); the app shows and records it'),
  equipment: z.array(z.string().min(1).max(40)).max(10).describe(`From: ${EQUIPMENT.join(', ')}; [] = body weight only`),
  equipment_alternatives: z.array(z.array(z.string().min(1).max(40)).max(10)).max(6)
    .describe('Other equipment sets the exercise can be done with, each normalised like equipment; [] inside = body weight. Doable when equipment or any one set is owned'),
  primary_muscles: MuscleIds.min(1).describe('Canonical muscle ids (search_exercises lists them), e.g. ["chest"]'),
  secondary_muscles: MuscleIds,
  instructions: z.array(z.string().trim().min(1).max(500)).max(12),
  aliases: z.array(z.string().trim().min(1).max(120)).max(10),
  bw_factor: z.number().min(0).max(1.5).describe('Fraction of body weight moved, for bodyweight exercises (push-up ~0.64, pull-up ~1.0)'),
  mechanic: z.enum(['compound', 'isolation']),
  force: z.enum(['push', 'pull', 'static']),
  level: z.enum(['beginner', 'intermediate', 'expert']),
  eccentric_heavy: z.boolean().describe('Lots of eccentric damage (e.g. Nordic curls); slows recovery'),
  straight_arm: z.boolean().describe('Straight-arm calisthenics work (planche, front lever); spaced 48 h apart'),
};

export const CreateCustomExerciseInput = z.object({
  name: fields.name,
  category: fields.category,
  tracking_type: fields.tracking_type,
  equipment: fields.equipment.default([]),
  equipment_alternatives: fields.equipment_alternatives.default([]),
  primary_muscles: fields.primary_muscles,
  secondary_muscles: fields.secondary_muscles.default([]),
  instructions: fields.instructions.default([]),
  aliases: fields.aliases.default([]),
  bw_factor: fields.bw_factor.optional(),
  mechanic: fields.mechanic.optional(),
  force: fields.force.optional(),
  level: fields.level.optional(),
  eccentric_heavy: fields.eccentric_heavy.default(false),
  straight_arm: fields.straight_arm.default(false),
});
export type CreateCustomExerciseInput = z.infer<typeof CreateCustomExerciseInput>;

export const UpdateCustomExerciseInput = z.object({
  exercise: z.string().min(1).describe('Custom exercise id or exact name'),
  name: fields.name.optional(),
  category: fields.category.optional(),
  tracking_type: fields.tracking_type.optional(),
  equipment: fields.equipment.optional(),
  equipment_alternatives: fields.equipment_alternatives.optional(),
  primary_muscles: fields.primary_muscles.optional(),
  secondary_muscles: fields.secondary_muscles.optional(),
  instructions: fields.instructions.optional(),
  aliases: fields.aliases.optional(),
  bw_factor: fields.bw_factor.nullable().optional(),
  mechanic: fields.mechanic.nullable().optional(),
  force: fields.force.nullable().optional(),
  level: fields.level.nullable().optional(),
  eccentric_heavy: fields.eccentric_heavy.optional(),
  straight_arm: fields.straight_arm.optional(),
});
export type UpdateCustomExerciseInput = z.infer<typeof UpdateCustomExerciseInput>;

const bad = (message: string) => new ApiError(400, 'bad_request', message);

async function muscleIds(db: D1Database): Promise<string[]> {
  return (await db.prepare('SELECT id FROM muscles ORDER BY id').all<{ id: string }>()).results.map((r) => r.id);
}

function musclesJson(valid: string[], primary: string[], secondary: string[]) {
  const errors: string[] = [];
  for (const id of [...primary, ...secondary]) {
    if (valid.includes(id)) continue;
    const near = rankByName(id.replace(/_/g, ' '), valid, (m) => [m.replace(/_/g, ' ')], 2).filter((r) => r.score >= 0.2).map((r) => `'${r.item}'`);
    errors.push(`unknown muscle '${id}'${near.length ? `; did you mean ${near.join(' or ')}?` : ''}`);
  }
  if (errors.length) throw bad(`${errors.join('; ')}. Valid muscles: ${valid.join(', ')}`);
  const p = [...new Set(primary)];
  const s = [...new Set(secondary)].filter((m) => !p.includes(m));
  return [...p.map((muscle_id) => ({ muscle_id, role: 'primary' })), ...s.map((muscle_id) => ({ muscle_id, role: 'secondary' }))];
}

function view(r: WireRow) {
  const muscles = Array.isArray(r.muscles) ? (r.muscles as { muscle_id: string; role: string }[]) : [];
  return {
    exercise_id: r.id as string, name: r.name as string, category: r.category as string, tracking_type: r.tracking_type as string,
    equipment: r.equipment, equipment_alternatives: Array.isArray(r.equipment_alternatives) ? r.equipment_alternatives : [],
    primary_muscles: muscles.filter((m) => m.role === 'primary').map((m) => m.muscle_id),
    secondary_muscles: muscles.filter((m) => m.role === 'secondary').map((m) => m.muscle_id), instructions: r.instructions, aliases: r.aliases,
    bw_factor: r.bw_factor ?? null, mechanic: r.mechanic ?? null, force: r.force ?? null, level: r.level ?? null,
    eccentric_heavy: r.eccentric_heavy === true, straight_arm: r.straight_arm === true, custom: true,
  };
}

async function customRows(db: D1Database, userId: string): Promise<(WireRow & { id: string; name: string })[]> {
  const { results } = await db.prepare('SELECT * FROM exercises WHERE user_id = ? AND deleted_at IS NULL ORDER BY name').bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES.exercises!, r) as WireRow & { id: string; name: string });
}

async function resolveCustomExercise(db: D1Database, userId: string, query: string) {
  const rows = await customRows(db, userId);
  try {
    return resolveNamed(rows, query, 'custom exercise', 'create it with create_custom_exercise');
  } catch (e) {
    const global = await db.prepare('SELECT id, name FROM exercises WHERE id = ? AND user_id IS NULL AND deleted_at IS NULL').bind(query).first<{ id: string; name: string }>();
    if (global) throw bad(`'${global.id}' (${global.name}) is a reference exercise; only custom exercises can be changed. Create a variant with create_custom_exercise`);
    throw e;
  }
}

async function assertNameFree(db: D1Database, userId: string, name: string, exceptId?: string): Promise<void> {
  const key = name.trim().toLowerCase();
  const clash = [...(await loadCatalog(db, userId)).values()].find((e) => e.id !== exceptId && e.name.trim().toLowerCase() === key);
  if (clash) {
    throw new ApiError(409, 'conflict', `an exercise named '${clash.name}' already exists (id '${clash.id}'${clash.custom ? ', custom' : ''}); use it, or pick another name`);
  }
}

export async function createCustomExercise(db: D1Database, userId: string, input: CreateCustomExerciseInput) {
  await assertNameFree(db, userId, input.name);
  const muscles = musclesJson(await muscleIds(db), input.primary_muscles, input.secondary_muscles);
  const row = await writeSyncedRow(db, userId, 'exercises', {
    id: uuidv7(), name: input.name, source: 'custom', category: input.category, equipment: normaliseEquipment(input.equipment),
    equipment_alternatives: input.equipment_alternatives.map((set) => normaliseEquipment(set)),
    mechanic: input.mechanic ?? null, force: input.force ?? null, level: input.level ?? null, instructions: input.instructions,
    tracking_type: input.tracking_type, bw_factor: input.bw_factor ?? null, eccentric_heavy: input.eccentric_heavy,
    straight_arm: input.straight_arm, muscles, media: [], aliases: input.aliases, ref_version: null,
  });
  const similar = suggestExercises([...(await loadCatalog(db, userId)).values()].filter((e) => e.id !== row.id), input.name, 3)
    .map((e) => ({ exercise_id: e.id, name: e.name }));
  return { exercise: view(row), similar_existing: similar };
}

export async function updateCustomExercise(db: D1Database, userId: string, input: UpdateCustomExerciseInput) {
  const row = await resolveCustomExercise(db, userId, input.exercise);
  if (input.name !== undefined) await assertNameFree(db, userId, input.name, row.id);
  const current = view(row);
  const next: WireRow = { ...row };
  const { exercise: _q, primary_muscles, secondary_muscles, equipment, equipment_alternatives, ...rest } = input;
  for (const [k, v] of Object.entries(rest)) if (v !== undefined) next[k] = v;
  if (equipment) next.equipment = normaliseEquipment(equipment);
  if (equipment_alternatives) next.equipment_alternatives = equipment_alternatives.map((set) => normaliseEquipment(set));
  if (primary_muscles || secondary_muscles) {
    next.muscles = musclesJson(await muscleIds(db), primary_muscles ?? current.primary_muscles, secondary_muscles ?? current.secondary_muscles);
  }
  return { exercise: view(await writeSyncedRow(db, userId, 'exercises', next)) };
}

export async function deleteCustomExercise(db: D1Database, userId: string, query: string) {
  const row = await resolveCustomExercise(db, userId, query);
  const like = `%"${row.id}"%`;
  const [routines, plans, gtg] = await Promise.all([
    db.prepare('SELECT COUNT(*) AS n FROM routines WHERE user_id = ? AND deleted_at IS NULL AND doc LIKE ?').bind(userId, like).first<{ n: number }>(),
    db.prepare("SELECT COUNT(*) AS n FROM planned_workouts WHERE user_id = ? AND deleted_at IS NULL AND status = 'planned' AND doc LIKE ?").bind(userId, like).first<{ n: number }>(),
    db.prepare('SELECT COUNT(*) AS n FROM gtg_programs WHERE user_id = ? AND deleted_at IS NULL AND exercise_id = ?').bind(userId, row.id).first<{ n: number }>(),
  ]);
  await writeSyncedRow(db, userId, 'exercises', { ...row, deleted_at: new Date().toISOString() });
  const refs = { routines: routines?.n ?? 0, planned_workouts: plans?.n ?? 0, gtg_programs: gtg?.n ?? 0 };
  const used = refs.routines + refs.planned_workouts + refs.gtg_programs > 0;
  return {
    deleted: row.id, name: row.name, still_referenced_by: refs,
    note: used ? 'Some routines, plans or GTG programs still use this exercise; update them to another exercise.' : 'Logged sets keep their history.',
  };
}
