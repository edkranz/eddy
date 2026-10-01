// Writes SYNC_TABLES (the sync contract) for the iOS SyncContractTests: ios/EddyTests/Fixtures/sync-tables.json.
// test/sync-contract.test.ts fails when the committed file is stale. Run from backend/: pnpm sync-tables:export
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { SYNC_TABLES } from '../src/db/sync-tables.ts';

const out = fileURLToPath(new URL('../../ios/EddyTests/Fixtures/sync-tables.json', import.meta.url));
const tables = Object.fromEntries(
  Object.entries(SYNC_TABLES).map(([name, def]) => [name, { columns: def.columns, json: def.json, bool: def.bool }]),
);
writeFileSync(out, `${JSON.stringify(tables, null, 2)}\n`);
console.log(`wrote ${Object.keys(tables).length} tables to ${out}`);
