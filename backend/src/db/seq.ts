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
