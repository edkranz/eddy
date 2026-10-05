import { readFile, writeFile } from 'node:fs/promises';
import { toSql } from '../src/emit';
import type { Reference } from '../src/types';

// `pnpm emit-sql`: rewrites backend/seed/reference.sql from the committed ios/Eddy/Resources/reference.json, for changes
// to the SQL emitter when data/sources/ is not fetched. `pnpm build` remains the way to change the reference data.
const root = new URL('../../', import.meta.url);
const ref = JSON.parse(await readFile(new URL('ios/Eddy/Resources/reference.json', root), 'utf8')) as Reference;
await writeFile(new URL('backend/seed/reference.sql', root), toSql(ref));
console.log(`backend/seed/reference.sql rewritten from reference.json (v${ref.version})`);
