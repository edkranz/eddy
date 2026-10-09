/**
 * Reserves `n` consecutive server_seq values for a user and returns the first.
 * Atomic in SQLite: a single UPSERT ... RETURNING.
 */
export async function allocateSeq(db: D1Database, userId: string, n: number): Promise<number> {
  if (!Number.isInteger(n) || n < 1) throw new Error(`allocateSeq: n must be a positive integer, got ${n}`);
  const row = await db
    .prepare(
      `INSERT INTO sync_counters (user_id, value) VALUES (?1, ?2)
       ON CONFLICT(user_id) DO UPDATE SET value = value + excluded.value
       RETURNING value`,
    )
    .bind(userId, n)
    .first<{ value: number }>();
  if (!row) throw new Error('allocateSeq: counter upsert returned no row');
  return row.value - n + 1;
}

/**
 * Reserving seqs with `allocateSeq` and then writing rows in a later statement leaves a window in which a
 * concurrent writer can commit higher seqs first. A pull in that window moves the client's cursor past the
 * lower seqs that have not been written yet, so the client never receives those rows.
 *
 * Instead, reserve the seqs inside the same `db.batch` (one transaction) as the rows that use them:
 * put `reserveSeqStatement(db, userId, n)` first, and give the i-th of the n rows
 * `server_seq = SEQ_FROM_COUNTER`, bound to `(userId, n - 1 - i)`. D1 runs batches one at a time, so every
 * seq a pull can see belongs to a committed row, and later commits always get higher seqs.
 *
 * The reservation also ties the batch to the account: it reserves nothing once the `users` row is gone (account
 * deletion removes the counter with it), so `SEQ_FROM_COUNTER` is NULL, the NOT NULL `server_seq` of the first
 * written row fails, and the whole batch rolls back. A request that passed requireUser just before the deletion
 * (or on another isolate's session cache, auth/middleware.ts) can therefore never write rows for an account that
 * is gone.
 */
export function reserveSeqStatement(db: D1Database, userId: string, n: number): D1PreparedStatement {
  if (!Number.isInteger(n) || n < 1) throw new Error(`reserveSeqStatement: n must be a positive integer, got ${n}`);
  return db
    .prepare(
      `INSERT INTO sync_counters (user_id, value) SELECT ?1, ?2 WHERE EXISTS (SELECT 1 FROM users WHERE id = ?1)
       ON CONFLICT(user_id) DO UPDATE SET value = value + excluded.value`,
    )
    .bind(userId, n);
}

/** SQL value for server_seq inside a batch that starts with `reserveSeqStatement`. Binds `(userId, fromEnd)`. */
export const SEQ_FROM_COUNTER = '((SELECT value FROM sync_counters WHERE user_id = ?) - ?)';
