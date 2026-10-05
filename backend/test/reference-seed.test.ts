import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';

// scripts/deploy.sh runs seed/reference.sql on every deploy, and D1 bills rows written (index entries included).
describe('reference seed', () => {
  it('writes no rows when re-run over unchanged data', async () => {
    const results = await env.DB.batch(env.TEST_SEED.map((sql) => env.DB.prepare(sql)));
    expect(results.length).toBeGreaterThan(2500);
    expect(results.reduce((n, r) => n + (r.meta.rows_written ?? 0), 0)).toBe(0);
  });
});
