import { describe, expect, it } from 'vitest';
import { SYNC_TABLES } from '../src/db/sync-tables';
import fixture from '../../ios/EddyTests/Fixtures/sync-tables.json';

// The iOS SyncContractTests check every synced model's toRow() against this file. Regenerate it with
// `pnpm sync-tables:export` whenever SYNC_TABLES changes.
describe('iOS sync contract fixture', () => {
  it('matches SYNC_TABLES', () => {
    const expected = Object.fromEntries(
      Object.entries(SYNC_TABLES).map(([name, def]) => [name, { columns: def.columns, json: def.json, bool: def.bool }]),
    );
    expect(fixture).toEqual(expected);
  });
});
