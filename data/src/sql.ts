/**
 * One backend/seed/reference.sql statement for a reference row: inserts it, or updates it only when a column
 * differs. The seed runs on every deploy, and D1 bills each row written (plus every index entry it touches), so an
 * unchanged row must cost nothing: INSERT OR REPLACE would delete and re-insert it every time.
 * `values` are SQL literals in `columns` order; `key` is the table's primary key.
 */
export function upsertSql(table: string, key: readonly string[], columns: readonly string[], values: readonly string[]): string {
  if (values.length !== columns.length) throw new Error(`${table}: ${values.length} values for ${columns.length} columns`);
  const rest = columns.filter((c) => !key.includes(c));
  const list = (prefix: string) => `(${rest.map((c) => `${prefix}${c}`).join(', ')})`;
  return (
    `INSERT INTO ${table} (${columns.join(', ')}) VALUES (${values.join(', ')}) ` +
    `ON CONFLICT(${key.join(', ')}) DO UPDATE SET ${list('')} = ${list('excluded.')} ` +
    `WHERE ${list(`${table}.`)} IS NOT ${list('excluded.')};`
  );
}
