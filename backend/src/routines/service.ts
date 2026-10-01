import { z } from 'zod';
import { decodeRow, readSyncedRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { loadCatalog } from '../exercises/catalog';
import { assertKnownExercises, docExerciseIds } from '../exercises/resolve';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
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
