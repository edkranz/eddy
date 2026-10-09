// Writes the iOS contract fixtures from the backend's own definitions; test/sync-contract.test.ts fails when a
// committed file is stale. Run from backend/: pnpm sync-tables:export
// - ios/EddyTests/Fixtures/sync-tables.json: SYNC_TABLES (the sync contract), for the iOS SyncContractTests.
// - ios/EddyTests/Fixtures/account-export.json: the export format and the import part limits, for AccountDataTests.
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { accountExportContract } from '../src/account/format.ts';
import { iosSyncContract } from '../src/db/sync-tables.ts';

const fixture = (name) => fileURLToPath(new URL(`../../ios/EddyTests/Fixtures/${name}`, import.meta.url));
// Columns in IOS_PENDING_COLUMNS are left out until the iOS models add them.
const tables = iosSyncContract();
writeFileSync(fixture('sync-tables.json'), `${JSON.stringify(tables, null, 2)}\n`);
console.log(`wrote ${Object.keys(tables).length} tables to ${fixture('sync-tables.json')}`);
const account = accountExportContract();
writeFileSync(fixture('account-export.json'), `${JSON.stringify(account, null, 2)}\n`);
console.log(`wrote the ${account.format} v${account.version} contract to ${fixture('account-export.json')}`);
