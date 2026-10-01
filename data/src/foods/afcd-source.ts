import { AFCD_LICENCE_URL } from './attribution';

export const AFCD_DIR = 'sources/afcd';
export const AFCD_NUTRIENT_PROFILES_URL =
  'https://www.foodstandards.gov.au/sites/default/files/2025-12/AFCD%20Release%203%20-%20Nutrient%20profiles.xlsx';
export const AFCD_DOWNLOAD_FILENAME = 'AFCD Release 3 - Nutrient profiles.xlsx';
/** Sent to FSANZ when the user has accepted the licence and the script downloads the workbook. */
export const EDDY_USER_AGENT = 'Eddy/1.0 (+https://api.eddy.au)';

/** xlsx is a zip: the file starts with "PK\x03\x04". Guards against saving an HTML error page. */
export function isXlsx(bytes: Uint8Array): boolean {
  return bytes.length > 4 && bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 0x03 && bytes[3] === 0x04;
}

export function findNutrientProfilesFile(names: readonly string[]): string | null {
  const hits = names
    .filter((n) => !n.startsWith('~$') && /\.xlsx$/i.test(n) && /nutrient[ _-]?profiles/i.test(n))
    .sort();
  return hits[0] ?? null;
}

/** The download counts as accepting the FSANZ licence, so it needs an explicit flag or env var. */
export function licenceAccepted(argv: readonly string[], env: Record<string, string | undefined>): boolean {
  return argv.includes('--accept-afcd-licence') || env.AFCD_ACCEPT_LICENCE === '1';
}

export function manualInstructions(absDir: string): string {
  return [
    'AFCD Release 3 nutrient profiles are not downloaded yet.',
    `1. Read the FSANZ Data User Licence Agreement: ${AFCD_LICENCE_URL}`,
    '2. If you accept it, either re-run:  pnpm -C data fetch:afcd --accept-afcd-licence',
    `   or download ${AFCD_NUTRIENT_PROFILES_URL}`,
    `   and save it (any name containing "Nutrient profiles", .xlsx) into: ${absDir}`,
    '3. Then rebuild the reference data:  pnpm seed:build',
    'Without the file, the build reuses data/derived/afcd-foods.json, or ships no AFCD foods.',
  ].join('\n');
}
