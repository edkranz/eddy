/** Optional: download the ExerciseDB v1 catalogue to data/sources/exercisedb.json (gitignored). */
import { mkdirSync, writeFileSync } from 'node:fs';
import type { ExerciseDbItem } from '../src/exercisedb';

const BASE = 'https://oss.exercisedb.dev/api/v1/exercises';

interface Page {
  success: boolean;
  meta: { total: number; hasNextPage: boolean; nextCursor?: string };
  data: ExerciseDbItem[];
}

async function main(): Promise<void> {
  const all: ExerciseDbItem[] = [];
  let after: string | undefined;
  for (;;) {
    const url = new URL(BASE);
    url.searchParams.set('limit', '25');
    if (after) url.searchParams.set('after', after);
    const res = await fetch(url, { headers: { 'user-agent': 'Eddy/1.0 (+https://eddy.au)' } });
    if (!res.ok) throw new Error(`ExerciseDB returned ${res.status} at cursor ${after ?? '(start)'}`);
    const page = (await res.json()) as Page;
    all.push(...page.data);
    if (!page.meta.hasNextPage || !page.meta.nextCursor) break;
    after = page.meta.nextCursor;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  mkdirSync(new URL('../sources/', import.meta.url), { recursive: true });
  writeFileSync(new URL('../sources/exercisedb.json', import.meta.url), JSON.stringify(all, null, 2));
  console.log(`fetched ${all.length} ExerciseDB exercises`);
}

main().catch((err: unknown) => {
  console.error(err);
  process.exit(1);
});
