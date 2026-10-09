import { decodeRow, SYNC_TABLES } from '../db/sync-tables';
import { unauthorized } from '../lib/errors';
import { nowIso } from '../lib/time';
import { EXPORT_FORMAT, EXPORT_VERSION, ROW_SECTIONS, toDocumentRow } from './format';

/**
 * Rows read per D1 query. A table is read in pages on its (user_id, server_seq) index, so the Worker holds at most one
 * page of rows at a time however many years of history the account has (memory stays flat; CPU grows linearly).
 */
export const EXPORT_PAGE_ROWS = 2000;

interface UserRow { id: string; email: string | null; created_at: string }

/** The account row, or 401 when it is gone (deleted while a token was still around). */
export async function loadExportUser(db: D1Database, userId: string): Promise<UserRow> {
  const user = await db.prepare('SELECT id, email, created_at FROM users WHERE id = ?').bind(userId).first<UserRow>();
  if (!user) throw unauthorized('Unknown user');
  return user;
}

/** The user's live rows of one synced table, oldest write first, one page per query. */
async function* liveRows(db: D1Database, userId: string, table: string): AsyncGenerator<Record<string, unknown>[]> {
  const def = SYNC_TABLES[table]!;
  let after = -1;
  for (;;) {
    const { results } = await db
      .prepare(`SELECT * FROM ${table} WHERE user_id = ? AND server_seq > ? ORDER BY server_seq LIMIT ?`)
      .bind(userId, after, EXPORT_PAGE_ROWS)
      .all<Record<string, unknown>>();
    if (results.length === 0) return;
    after = results[results.length - 1]!.server_seq as number;
    const live = results.filter((r) => r.deleted_at === null).map((r) => decodeRow(def, r));
    if (live.length > 0) yield live;
    if (results.length < EXPORT_PAGE_ROWS) return;
  }
}

/**
 * The export document as JSON text pieces, written as it is read: one piece per page of rows. Tombstones (deleted
 * rows) and secrets (API key hashes, sessions, OAuth and Strava tokens, which Eddy does not hold anyway) are never in it.
 */
export async function* exportDocument(db: D1Database, user: UserRow, exportedAt = nowIso()): AsyncGenerator<string> {
  const head = {
    format: EXPORT_FORMAT,
    version: EXPORT_VERSION,
    exported_at: exportedAt,
    user: { id: user.id, email: user.email, created_at: user.created_at },
  };
  yield JSON.stringify(head).slice(0, -1);

  const settings = await db
    .prepare('SELECT * FROM user_settings WHERE id = ? AND user_id = ? AND deleted_at IS NULL')
    .bind(user.id, user.id)
    .first<Record<string, unknown>>();
  yield `,"settings":${JSON.stringify(settings ? toDocumentRow('user_settings', decodeRow(SYNC_TABLES.user_settings!, settings)) : null)}`;

  for (const section of ROW_SECTIONS) {
    yield `,${JSON.stringify(section)}:[`;
    let first = true;
    for await (const page of liveRows(db, user.id, section)) {
      const text = page.map((r) => JSON.stringify(toDocumentRow(section, r))).join(',');
      yield first ? text : `,${text}`;
      first = false;
    }
    yield ']';
  }

  const { results: hevy } = await db
    .prepare('SELECT hevy_name, exercise_id FROM hevy_exercise_map WHERE user_id = ? ORDER BY hevy_name')
    .bind(user.id)
    .all<{ hevy_name: string; exercise_id: string }>();
  yield `,"hevy_exercise_map":${JSON.stringify(hevy)}}`;
}

/** A byte stream of `pieces`, pulled one piece at a time (the next D1 page is read only when the client takes more). */
export function streamOf(pieces: AsyncGenerator<string>): ReadableStream<Uint8Array> {
  const encoder = new TextEncoder();
  return new ReadableStream<Uint8Array>({
    async pull(controller) {
      try {
        const { value, done } = await pieces.next();
        if (done) controller.close();
        else controller.enqueue(encoder.encode(value));
      } catch (err) {
        // The client sees a cut-off body, which is not valid JSON: never a document that silently misses rows.
        console.error(JSON.stringify({ msg: 'account export failed mid-stream', error: err instanceof Error ? err.name : 'error' }));
        controller.error(err);
      }
    },
    async cancel() {
      await pieces.return(undefined);
    },
  });
}
