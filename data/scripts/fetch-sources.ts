import { mkdir, writeFile } from 'node:fs/promises';

/** Pinned free-exercise-db commit (2026-09-27). Bump deliberately, then rebuild and review the diff. */
const FEDB_COMMIT = 'f00c92c7dcf1216a928a52c3706c7ce8e2f71ed5';
const FEDB_URL = `https://raw.githubusercontent.com/yuhonas/free-exercise-db/${FEDB_COMMIT}/dist/exercises.json`;

const outDir = new URL('../sources/', import.meta.url);
await mkdir(outDir, { recursive: true });
const res = await fetch(FEDB_URL);
if (!res.ok) throw new Error(`GET ${FEDB_URL} → ${res.status}`);
const data = (await res.json()) as unknown[];
if (!Array.isArray(data) || data.length < 800) throw new Error(`unexpected free-exercise-db payload (${Array.isArray(data) ? data.length : typeof data})`);
await writeFile(new URL('free-exercise-db.json', outDir), JSON.stringify(data));
console.log(`free-exercise-db@${FEDB_COMMIT.slice(0, 7)}: ${data.length} exercises → data/sources/free-exercise-db.json`);
