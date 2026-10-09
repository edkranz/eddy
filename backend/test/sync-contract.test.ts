import { describe, expect, it } from 'vitest';
import { accountExportContract, ROW_SECTIONS } from '../src/account/format';
import { iosSyncContract, IOS_PENDING_COLUMNS, SYNC_TABLES } from '../src/db/sync-tables';
import accountFixture from '../../ios/EddyTests/Fixtures/account-export.json';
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

// The iOS AccountDataTests check the app's export assembly and import splitting against this file. Regenerate it with
// `pnpm sync-tables:export` whenever the format or the part limits change.
describe('iOS account export contract fixture', () => {
  it('matches the format, section order and part limits', () => {
    expect(accountFixture).toEqual(accountExportContract());
  });

  it('has a section for every synced table (settings is its own object)', () => {
    expect([...ROW_SECTIONS, 'user_settings'].sort()).toEqual(Object.keys(SYNC_TABLES).sort());
  });
});
