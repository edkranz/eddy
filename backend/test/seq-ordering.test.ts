import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { commitHevyImport, previewHevyImport } from '../src/import/hevy/service';
import { uuidv7 } from '../src/lib/ids';
import { applyChanges, pullChanges } from '../src/sync/service';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import { createTestUser } from './helpers';

const T = '2026-09-30T10:00:00.000Z';
const folder = (name: string) => ({ table: 'routine_folders', row: { id: uuidv7(), name, sort: 0, created_at: T, updated_at: T } });

/** Wraps D1 so that `during` runs (against the real D1) just before the `nth` db.batch call executes. */
function interleaveBeforeBatch(db: D1Database, nth: number, during: () => Promise<void>): D1Database {
  let calls = 0;
  return new Proxy(db, {
    get(target, prop) {
      if (prop === 'batch') {
        return async (stmts: D1PreparedStatement[]) => {
          calls++;
          if (calls === nth) await during();
          return target.batch(stmts);
        };
      }
      const v = Reflect.get(target, prop);
      return typeof v === 'function' ? v.bind(target) : v;
    },
  });
}

async function pullAll(userId: string, cursor: number) {
  const tables: string[] = [];
  for (;;) {
    const page = await pullChanges(env.DB, userId, cursor);
    tables.push(...page.changes.map((c) => c.table));
    cursor = page.cursor;
    if (!page.has_more) return { cursor, tables };
  }
}

describe('server_seq ordering under concurrent writers', () => {
  it('never lets a pull cursor skip rows a concurrent push has not committed yet', async () => {
    const u = await createTestUser();
    let midCursor = 0;
    const slow = interleaveBeforeBatch(env.DB, 1, async () => {
      await applyChanges(env.DB, u.userId, [folder('fast')]);
      midCursor = (await pullAll(u.userId, 0)).cursor;
    });
    await applyChanges(slow, u.userId, [folder('slow')]);
    const after = await pullAll(u.userId, midCursor);
    expect(after.tables).toContain('routine_folders');
  });

  it('never lets a pull cursor skip Hevy rows committed in a later batch', async () => {
    const u = await createTestUser();
    const header = kgCsv.split('\n')[0]!;
    const lines = [header];
    for (let d = 0; d < 30; d++) {
      const when = `${1 + d} Jan 2023, 07:00`;
      for (let s = 0; s < 20; s++) lines.push(`"S${d}","${when}","${when}","","Bench Press (Barbell)",,"",${s},"normal",100,5,,,8`);
    }
    const p = await previewHevyImport(env.DB, u.userId, lines.join('\n'));
    let midCursor = 0;
    let seenBefore = 0;
    const slow = interleaveBeforeBatch(env.DB, 2, async () => {
      await applyChanges(env.DB, u.userId, [folder('pushed during import')]);
      const r = await pullAll(u.userId, 0);
      midCursor = r.cursor;
      seenBefore = r.tables.filter((t) => t === 'workouts').length;
    });
    expect(await commitHevyImport(slow, u.userId, p.import_id, {})).toEqual({ imported_workouts: 30, skipped_duplicates: 0, updated_workouts: 0, remapped_exercises: 0 });
    const after = await pullAll(u.userId, midCursor);
    expect(seenBefore + after.tables.filter((t) => t === 'workouts').length).toBe(30);
  });
});
