import { describe, expect, it } from 'vitest';
import { iosSyncContract, IOS_PENDING_COLUMNS, SYNC_TABLES } from '../src/db/sync-tables';
import fixture from '../../ios/EddyTests/Fixtures/sync-tables.json';

// The iOS SyncContractTests check every synced model's toRow() against this file. Regenerate it with
// `pnpm sync-tables:export` whenever SYNC_TABLES changes.
describe('iOS sync contract fixture', () => {
  it('matches SYNC_TABLES minus the columns iOS does not model yet', () => {
    expect(fixture).toEqual(iosSyncContract());
  });

  it('lists only real columns as pending', () => {
    for (const [table, cols] of Object.entries(IOS_PENDING_COLUMNS)) {
      for (const c of cols) expect(SYNC_TABLES[table]?.columns).toContain(c);
    }
  });
});
