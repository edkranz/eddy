import { foodsToSql } from './foods/sql';
import { skillRowsToSql } from './skills';
import { upsertSql } from './sql';
import type { ExerciseDef, ExerciseRow, Reference } from './types';

/** created_at/updated_at for global reference rows. Fixed so rebuilding does not churn the outputs. */
export const REF_TIMESTAMP = '2026-01-01T00:00:00.000Z';

export function toExerciseRow(def: ExerciseDef, refVersion: number): ExerciseRow {
  return {
    ...def,
    user_id: null,
    ref_version: refVersion,
    created_at: REF_TIMESTAMP,
    updated_at: REF_TIMESTAMP,
    deleted_at: null,
    server_seq: 0,
  };
}

/** One SQL literal. Objects and arrays become JSON text; booleans become 0/1. */
export function sqlLiteral(v: unknown): string {
  if (v === null || v === undefined) return 'NULL';
  if (typeof v === 'boolean') return v ? '1' : '0';
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) throw new Error(`non-finite number ${v}`);
    return String(v);
  }
  const s = typeof v === 'string' ? v : JSON.stringify(v);
  if (/[\r\n]/.test(s)) throw new Error(`raw newline in SQL literal: ${s.slice(0, 60)}`);
  return `'${s.replace(/'/g, "''")}'`;
}

function upsert(table: string, key: string, row: Record<string, unknown>): string {
  const cols = Object.keys(row);
  return upsertSql(table, [key], cols, cols.map((c) => sqlLiteral(row[c])));
}

const EXERCISE_COLUMNS = [
  'id', 'user_id', 'name', 'source', 'category', 'equipment', 'equipment_alternatives', 'mechanic', 'force', 'level', 'instructions',
  'tracking_type', 'bw_factor', 'eccentric_heavy', 'straight_arm', 'muscles', 'media', 'aliases', 'ref_version',
  'created_at', 'updated_at', 'deleted_at', 'server_seq',
] as const;

const MUSCLE_COLUMNS = [
  'id', 'name', 'region', 'musclemap_ids', 'tau_h', 'capacity_c', 'weekly_target_min', 'weekly_target_max', 'ref_version',
] as const;

function pick<K extends string>(row: Record<string, unknown>, cols: readonly K[]): Record<K, unknown> {
  return Object.fromEntries(cols.map((c) => [c, row[c]])) as Record<K, unknown>;
}

/** backend/seed/reference.sql. Exactly one statement per line (backend/vitest.config.ts relies on it). */
export function toSql(ref: Reference): string {
  const lines = [
    ...ref.muscles.map((m) => upsert('muscles', 'id', pick(m as unknown as Record<string, unknown>, MUSCLE_COLUMNS))),
    ...ref.exercises.map((e) => upsert('exercises', 'id', pick(e as unknown as Record<string, unknown>, EXERCISE_COLUMNS))),
    ...(ref.skills.length > 0 ? skillRowsToSql(ref).trimEnd().split('\n') : []),
    ...foodsToSql(ref.foods),
    upsert('reference_meta', 'key', { key: 'version', value: String(ref.version) }),
  ];
  return lines.join('\n') + '\n';
}

/** ios/Eddy/Resources/reference.json. One row per line for readable diffs. */
export function toJson(ref: Reference): string {
  const arr = (rows: unknown[]) => (rows.length === 0 ? '[]' : `[\n${rows.map((r) => JSON.stringify(r)).join(',\n')}\n]`);
  return (
    `{"version":${ref.version},\n` +
    `"muscles":${arr(ref.muscles)},\n` +
    `"exercises":${arr(ref.exercises)},\n` +
    `"skills":${arr(ref.skills)},\n` +
    `"skill_steps":${arr(ref.skill_steps)},\n` +
    `"skill_step_prereqs":${arr(ref.skill_step_prereqs)},\n` +
    `"foods":${arr(ref.foods)},\n` +
    `"routine_templates":${arr(ref.routine_templates)}}\n`
  );
}
