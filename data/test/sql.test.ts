import { describe, expect, it } from 'vitest';
import { upsertSql } from '../src/sql';

describe('upsertSql', () => {
  it('updates an existing row only when a non-key column differs', () => {
    expect(upsertSql('t', ['id'], ['id', 'a', 'b'], ["'x'", '1', 'NULL'])).toBe(
      "INSERT INTO t (id, a, b) VALUES ('x', 1, NULL) ON CONFLICT(id) DO UPDATE SET (a, b) = (excluded.a, excluded.b) WHERE (t.a, t.b) IS NOT (excluded.a, excluded.b);",
    );
  });

  it('rejects a value count that does not match the columns', () => {
    expect(() => upsertSql('t', ['id'], ['id', 'a'], ["'x'"])).toThrow(/1 values for 2 columns/);
  });
});
