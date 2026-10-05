import { z } from 'zod';
import { decodeRow, readSyncedRow, writeSyncedRow, writeSyncedRows, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { loadCatalog } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { resolveNamed } from '../lib/resolve-named';
import { TemplateDoc } from '../shared/template-doc';

export interface RoutineFolderDto { id: string; name: string; sort: number }
export interface RoutineDto { id: string; folder_id: string | null; name: string; notes: string | null; doc: TemplateDoc; sort: number; updated_at: string }

export const CreateRoutineInput = z.object({
  name: z.string().trim().min(1).max(120),
  folder_id: z.string().min(1).optional().describe('Folder id from list_routines; omit for no folder'),
  notes: z.string().max(4000).optional(),
  doc: TemplateDoc,
});
export type CreateRoutineInput = z.infer<typeof CreateRoutineInput>;

export const UpdateRoutineInput = z.object({
  id: z.string().min(1).describe('Routine id from list_routines'),
  name: z.string().trim().min(1).max(120).optional(),
  folder_id: z.string().min(1).nullable().optional().describe('Folder id; null removes the routine from its folder'),
  notes: z.string().max(4000).nullable().optional(),
  doc: TemplateDoc.optional(),
});
export type UpdateRoutineInput = z.infer<typeof UpdateRoutineInput>;

function toDto(row: WireRow): RoutineDto {
  return {
    id: row.id as string, folder_id: (row.folder_id as string | null) ?? null, name: row.name as string,
    notes: (row.notes as string | null) ?? null, doc: row.doc as TemplateDoc, sort: Number(row.sort ?? 0), updated_at: row.updated_at as string,
  };
}

export async function listRoutines(db: D1Database, userId: string): Promise<{ folders: RoutineFolderDto[]; routines: RoutineDto[] }> {
  const folders = (await db.prepare('SELECT id, name, sort FROM routine_folders WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId).all<RoutineFolderDto>()).results;
  const { results } = await db.prepare('SELECT * FROM routines WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name')
    .bind(userId).all<Record<string, unknown>>();
  return { folders, routines: results.map((r) => toDto(decodeRow(SYNC_TABLES.routines!, r))) };
}

async function assertFolder(db: D1Database, userId: string, folderId: string): Promise<void> {
  const row = await db.prepare('SELECT id FROM routine_folders WHERE id = ? AND user_id = ? AND deleted_at IS NULL').bind(folderId, userId).first();
  if (!row) throw new ApiError(404, 'not_found', `routine folder '${folderId}' not found; list_routines shows folder ids, or omit folder_id`);
}

async function assertDocExercises(db: D1Database, userId: string, doc: TemplateDoc): Promise<void> {
  assertKnownExercises(docExerciseIds(doc), await loadCatalog(db, userId));
}

export async function createRoutine(db: D1Database, userId: string, input: CreateRoutineInput): Promise<RoutineDto> {
  await assertDocExercises(db, userId, input.doc);
  if (input.folder_id) await assertFolder(db, userId, input.folder_id);
  const next = await db.prepare('SELECT COALESCE(MAX(sort), -1) + 1 AS sort FROM routines WHERE user_id = ? AND deleted_at IS NULL')
    .bind(userId).first<{ sort: number }>();
  const row = await writeSyncedRow(db, userId, 'routines', {
    id: uuidv7(), folder_id: input.folder_id ?? null, name: input.name, notes: input.notes ?? null, doc: input.doc, sort: next?.sort ?? 0,
  });
  return toDto(row);
}

export async function updateRoutine(db: D1Database, userId: string, input: UpdateRoutineInput): Promise<RoutineDto> {
  const current = await readSyncedRow(db, userId, 'routines', input.id);
  if (!current || current.deleted_at) throw new ApiError(404, 'not_found', `routine '${input.id}' not found; call list_routines to see routine ids`);
  if (input.doc) await assertDocExercises(db, userId, input.doc);
  if (input.folder_id) await assertFolder(db, userId, input.folder_id);
  const row = await writeSyncedRow(db, userId, 'routines', {
    ...current,
    name: input.name ?? current.name,
    folder_id: input.folder_id === undefined ? current.folder_id : input.folder_id,
    notes: input.notes === undefined ? current.notes : input.notes,
    doc: input.doc ?? current.doc,
  });
  return toDto(row);
}

// ---------- v1.1 (MCP parity): delete routines, manage folders ----------

async function routineRows(db: D1Database, userId: string): Promise<(WireRow & { id: string; name: string })[]> {
  const { results } = await db.prepare('SELECT * FROM routines WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name').bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES.routines!, r) as WireRow & { id: string; name: string });
}

async function folderRows(db: D1Database, userId: string): Promise<(WireRow & { id: string; name: string })[]> {
  const { results } = await db.prepare('SELECT * FROM routine_folders WHERE user_id = ? AND deleted_at IS NULL ORDER BY sort, name').bind(userId).all<Record<string, unknown>>();
  return results.map((r) => decodeRow(SYNC_TABLES.routine_folders!, r) as WireRow & { id: string; name: string });
}

const resolveFolder = async (db: D1Database, userId: string, query: string) =>
  resolveNamed(await folderRows(db, userId), query, 'routine folder', 'call list_routines to see folder ids');

export async function deleteRoutine(db: D1Database, userId: string, query: string) {
  const routine = resolveNamed(await routineRows(db, userId), query, 'routine', 'call list_routines to see routine ids');
  await writeSyncedRow(db, userId, 'routines', { ...routine, deleted_at: new Date().toISOString() });
  return { deleted: routine.id, name: routine.name, note: 'Workouts logged from it keep their history.' };
}

export async function createRoutineFolder(db: D1Database, userId: string, name: string): Promise<RoutineFolderDto> {
  const folders = await folderRows(db, userId);
  const clash = folders.find((f) => f.name.trim().toLowerCase() === name.trim().toLowerCase());
  if (clash) throw new ApiError(409, 'conflict', `a routine folder named '${clash.name}' already exists (id ${clash.id})`);
  const sort = folders.reduce((m, f) => Math.max(m, Number(f.sort ?? 0)), -1) + 1;
  const row = await writeSyncedRow(db, userId, 'routine_folders', { id: uuidv7(), name, sort });
  return { id: row.id as string, name: row.name as string, sort: Number(row.sort) };
}

export async function renameRoutineFolder(db: D1Database, userId: string, query: string, name: string): Promise<RoutineFolderDto> {
  const folder = await resolveFolder(db, userId, query);
  const row = await writeSyncedRow(db, userId, 'routine_folders', { ...folder, name });
  return { id: row.id as string, name: row.name as string, sort: Number(row.sort) };
}

/** Tombstones a folder. Its routines move out of the folder, or are deleted too with `deleteRoutines`. */
export async function deleteRoutineFolder(db: D1Database, userId: string, query: string, deleteRoutines: boolean) {
  const folder = await resolveFolder(db, userId, query);
  const inside = (await routineRows(db, userId)).filter((r) => r.folder_id === folder.id);
  const at = new Date().toISOString();
  await writeSyncedRows(db, userId, [
    ...inside.map((r) => ({ table: 'routines', row: deleteRoutines ? { ...r, deleted_at: at } : { ...r, folder_id: null } })),
    { table: 'routine_folders', row: { ...folder, deleted_at: at } },
  ]);
  return {
    deleted: folder.id, name: folder.name,
    routines: deleteRoutines ? { deleted: inside.map((r) => r.id) } : { moved_out_of_folder: inside.map((r) => r.id) },
  };
}
