import { mkdir, readdir, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  AFCD_DIR, AFCD_DOWNLOAD_FILENAME, AFCD_NUTRIENT_PROFILES_URL, EDDY_USER_AGENT,
  findNutrientProfilesFile, isXlsx, licenceAccepted, manualInstructions,
} from '../src/foods/afcd-source';

const dataRoot = join(dirname(fileURLToPath(import.meta.url)), '..');
const dir = join(dataRoot, AFCD_DIR);

async function main(): Promise<void> {
  await mkdir(dir, { recursive: true });
  const existing = findNutrientProfilesFile(await readdir(dir));
  if (existing) {
    console.log(`AFCD: using existing ${join(dir, existing)}`);
    return;
  }
  if (!licenceAccepted(process.argv.slice(2), process.env)) {
    console.log(manualInstructions(dir));
    return;
  }
  try {
    const res = await fetch(AFCD_NUTRIENT_PROFILES_URL, {
      headers: { 'user-agent': EDDY_USER_AGENT },
      signal: AbortSignal.timeout(60_000),
    });
    const bytes = new Uint8Array(await res.arrayBuffer());
    if (!res.ok || !isXlsx(bytes)) throw new Error(`HTTP ${res.status}, ${bytes.length} bytes, not an xlsx`);
    const target = join(dir, AFCD_DOWNLOAD_FILENAME);
    await writeFile(target, bytes);
    console.log(`AFCD: saved ${bytes.length} bytes to ${target}`);
  } catch (err) {
    console.warn(`AFCD: download failed (${(err as Error).message}).`);
    console.log(manualInstructions(dir));
  }
}

await main();
