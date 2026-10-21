import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { CoachTask, type StoredCoachTask } from '../shared/coach';

/**
 * Coach tasks (#40 - Limitations and coach tasks): something the coach must do later, on a date (`due_on`), when a
 * condition holds, or both. Table `coach_tasks` (migration 0030; server-only).
 */

interface Row {
  id: string; title: string; due_on: string | null; condition: string | null; status: StoredCoachTask['status'];
  outcome: string | null; done_at: string | null;
}

const COLUMNS = 'id, title, due_on, condition, status, outcome, done_at';

/** What upsert_coach_task takes: an omitted field keeps the stored value; null clears due_on, condition and outcome. */
export interface CoachTaskInput {
  id?: string;
  title?: string;
  due_on?: string | null;
  condition?: string | null;
  status?: StoredCoachTask['status'];
  outcome?: string | null;
}

const notFound = (id: string) => new ApiError(404, 'not_found', `coach task '${id}' not found; get_training_state lists the open coach tasks`);

const toStored = (r: Row): StoredCoachTask => ({
  id: r.id, title: r.title, due_on: r.due_on, condition: r.condition, status: r.status, outcome: r.outcome, done_at: r.done_at,
});

/**
 * Creates a task, or changes the one `input.id` names (only the fields passed change). The merged task needs a title and
 * due_on, a condition or both. Status `done` stamps done_at; any other status clears it.
 */
export async function upsertCoachTask(db: D1Database, userId: string, input: CoachTaskInput, now: number): Promise<StoredCoachTask> {
  const current = input.id !== undefined
    ? await db.prepare(`SELECT ${COLUMNS} FROM coach_tasks WHERE id = ? AND user_id = ?`).bind(input.id, userId).first<Row>()
    : null;
  if (input.id !== undefined && !current) throw notFound(input.id);
  const parsed = CoachTask.safeParse({
    title: input.title ?? current?.title,
    due_on: input.due_on === undefined ? current?.due_on : input.due_on,
    condition: input.condition === undefined ? current?.condition : input.condition,
    status: input.status ?? current?.status ?? 'open',
    outcome: input.outcome === undefined ? current?.outcome : input.outcome,
  });
  if (!parsed.success) {
    throw new ApiError(400, 'bad_request',
      `invalid coach task: ${parsed.error.issues.map((i) => `${i.path.join('.') || '(root)'}: ${i.message}`).join('; ')}`);
  }
  const t = parsed.data;
  const at = new Date(now).toISOString();
  const doneAt = t.status === 'done' ? (current?.status === 'done' && current.done_at ? current.done_at : at) : null;
  const id = current?.id ?? uuidv7(now);
  if (current) {
    await db
      .prepare('UPDATE coach_tasks SET title = ?, due_on = ?, condition = ?, status = ?, outcome = ?, done_at = ?, updated_at = ? WHERE id = ? AND user_id = ?')
      .bind(t.title, t.due_on ?? null, t.condition ?? null, t.status, t.outcome ?? null, doneAt, at, id, userId)
      .run();
  } else {
    await db
      .prepare(`INSERT INTO coach_tasks (id, user_id, title, due_on, condition, status, outcome, done_at, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`)
      .bind(id, userId, t.title, t.due_on ?? null, t.condition ?? null, t.status, t.outcome ?? null, doneAt, at, at)
      .run();
  }
  return { id, title: t.title, due_on: t.due_on ?? null, condition: t.condition ?? null, status: t.status, outcome: t.outcome ?? null, done_at: doneAt };
}

/** Deletes a task of this account (404 when it is not found). */
export async function deleteCoachTask(db: D1Database, userId: string, id: string): Promise<void> {
  const res = await db.prepare('DELETE FROM coach_tasks WHERE id = ? AND user_id = ?').bind(id, userId).run();
  if ((res.meta.changes ?? 0) === 0) throw notFound(id);
}

/**
 * The open tasks, each with `due`: true when it has a due_on on or before `todayLocal` (overdue counts). Due ones come
 * first, then by due_on (tasks with only a condition last), then oldest first.
 */
export async function listOpenCoachTasks(db: D1Database, userId: string, todayLocal: string): Promise<(StoredCoachTask & { due: boolean })[]> {
  const { results } = await db
    .prepare(`SELECT ${COLUMNS} FROM coach_tasks WHERE user_id = ? AND status = 'open'
              ORDER BY (due_on IS NOT NULL AND due_on <= ?) DESC, due_on IS NULL, due_on, created_at, id`)
    .bind(userId, todayLocal)
    .all<Row>();
  return results.map((r) => ({ ...toStored(r), due: r.due_on !== null && r.due_on <= todayLocal }));
}
