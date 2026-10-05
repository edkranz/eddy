/**
 * Optional: download the ExerciseDB v1 catalogue to data/sources/exercisedb.json (gitignored).
 *
 * Polite by design: the API returns at most 25 items a page and rate-limits fast crawlers (Cloudflare 1015), so pages
 * are fetched one at a time with a pause between them, retried with backoff on 429/5xx, and cached in
 * data/sources/exercisedb-pages/. Re-running reads the cache; delete that folder to refresh.
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import type { ExerciseDbItem } from '../src/exercisedb';
import { crawlPages, fetchJsonWithBackoff } from '../src/polite-fetch';

const BASE = 'https://oss.exercisedb.dev/api/v1/exercises';
const USER_AGENT = 'Eddy-data-build/1.1 (+https://eddy.au; one-off catalogue fetch)';
const DELAY_MS = Number(process.env.EXERCISEDB_DELAY_MS ?? 3000);

interface Page {
  success: boolean;
  meta: { total: number; hasNextPage: boolean; nextCursor?: string };
  data: ExerciseDbItem[];
}

const sources = new URL('../sources/', import.meta.url);
const pagesDir = new URL('exercisedb-pages/', sources);
mkdirSync(pagesDir, { recursive: true });
const pageFile = (key: string) => new URL(`${encodeURIComponent(key)}.json`, pagesDir);

const items = await crawlPages<Page, ExerciseDbItem>({
  fetchPage: (cursor) => {
    const url = new URL(BASE);
    url.searchParams.set('limit', '25');
    if (cursor) url.searchParams.set('after', cursor);
    console.log(`GET ${url}`);
    return fetchJsonWithBackoff<Page>(url.toString(), { userAgent: USER_AGENT, log: console.warn });
  },
  items: (p) => p.data,
  next: (p) => (p.meta.hasNextPage ? p.meta.nextCursor : undefined),
  cache: {
    get: (key) => (existsSync(pageFile(key)) ? (JSON.parse(readFileSync(pageFile(key), 'utf8')) as Page) : undefined),
    set: (key, page) => writeFileSync(pageFile(key), JSON.stringify(page)),
  },
  delayMs: DELAY_MS,
});

const unique = [...new Map(items.map((i) => [i.exerciseId, i])).values()];
writeFileSync(new URL('exercisedb.json', sources), JSON.stringify(unique, null, 2));
console.log(`fetched ${unique.length} ExerciseDB exercises → data/sources/exercisedb.json`);
