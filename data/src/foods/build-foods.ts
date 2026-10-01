import { mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { AFCD_SHEET, afcdRowsToFoods } from './afcd';
import { AFCD_DIR, findNutrientProfilesFile } from './afcd-source';
import { afcdNotice } from './attribution';
import type { FoodSeed, ReferenceFood } from './types';

export type SheetReader = (path: string) => Promise<{ sheet: string; data: unknown[][] }[]>;

const defaultReader: SheetReader = async (path) => {
  const { default: readExcelFile } = await import('read-excel-file/node');
  return (await readExcelFile(path)).map((s) => ({ sheet: s.sheet, data: s.data as unknown[][] }));
};

async function listDir(dir: string): Promise<string[]> {
  try {
    return await readdir(dir);
  } catch {
    return [];
  }
}

async function readDerived(path: string): Promise<ReferenceFood[]> {
  try {
    return JSON.parse(await readFile(path, 'utf8')) as ReferenceFood[];
  } catch {
    return [];
  }
}

const toSeed = ({ ref_version: _v, ...f }: ReferenceFood): FoodSeed => f;

/**
 * The AFCD food seeds for this build:
 * - from `data/sources/afcd/*Nutrient profiles*.xlsx` when present (the user downloaded it after accepting the licence);
 * - else from the committed `data/derived/afcd-foods.json`;
 * - else none (the app works with online search, custom foods and quick add).
 */
export async function buildFoods(opts: {
  dataRoot: string;
  readSheets?: SheetReader;
  log?: (m: string) => void;
}): Promise<FoodSeed[]> {
  const log = opts.log ?? console.log;
  const sourceDir = join(opts.dataRoot, AFCD_DIR);
  const file = findNutrientProfilesFile(await listDir(sourceDir));
  if (!file) {
    const previous = await readDerived(join(opts.dataRoot, 'derived', 'afcd-foods.json'));
    if (previous.length > 0) {
      log(`AFCD source not found in ${sourceDir}; reusing ${previous.length} foods from derived/afcd-foods.json`);
      return previous.map(toSeed);
    }
    log(`AFCD source not found in ${sourceDir}; skipping foods (see: pnpm -C data fetch:afcd). Reference output will contain no foods.`);
    return [];
  }

  const sheets = await (opts.readSheets ?? defaultReader)(join(sourceDir, file));
  const sheet = sheets.find((s) => s.sheet === AFCD_SHEET);
  if (!sheet) throw new Error(`AFCD: sheet "${AFCD_SHEET}" not found in ${file} (sheets: ${sheets.map((s) => s.sheet).join(', ')})`);
  const foods = afcdRowsToFoods(sheet.data);
  log(`AFCD: ${foods.length} foods from ${file}`);
  return foods;
}

/** Commits the versioned rows and the FSANZ notice next to them. Writes nothing when there are no foods. */
export async function writeDerivedFoods(dataRoot: string, foods: readonly ReferenceFood[]): Promise<void> {
  if (foods.length === 0) return;
  const dir = join(dataRoot, 'derived');
  await mkdir(dir, { recursive: true });
  await writeFile(join(dir, 'afcd-foods.json'), `${JSON.stringify(foods, null, 1)}\n`);
  await writeFile(join(dir, 'AFCD-NOTICE.txt'), `${afcdNotice()}\n`);
}
