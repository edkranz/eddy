import { describe, it, expect } from 'vitest';
import {
  isXlsx, findNutrientProfilesFile, licenceAccepted, manualInstructions,
  AFCD_NUTRIENT_PROFILES_URL, AFCD_DOWNLOAD_FILENAME,
} from '../src/foods/afcd-source';
import { AFCD_LICENCE_URL } from '../src/foods/attribution';

describe('afcd-source', () => {
  it('points at the Release 3 nutrient profiles workbook', () => {
    expect(AFCD_NUTRIENT_PROFILES_URL).toBe(
      'https://www.foodstandards.gov.au/sites/default/files/2025-12/AFCD%20Release%203%20-%20Nutrient%20profiles.xlsx',
    );
    expect(AFCD_DOWNLOAD_FILENAME).toBe('AFCD Release 3 - Nutrient profiles.xlsx');
  });

  it('sniffs the xlsx (zip) magic bytes', () => {
    expect(isXlsx(new Uint8Array([0x50, 0x4b, 0x03, 0x04, 0x14]))).toBe(true);
    expect(isXlsx(new TextEncoder().encode('<!DOCTYPE html>'))).toBe(false);
    expect(isXlsx(new Uint8Array([0x50, 0x4b]))).toBe(false);
  });

  it('finds a manually placed file by name, ignoring Excel lock files', () => {
    expect(findNutrientProfilesFile(['README.txt', '~$AFCD Release 3 - Nutrient profiles.xlsx', 'AFCD Release 3 - Nutrient profiles.xlsx']))
      .toBe('AFCD Release 3 - Nutrient profiles.xlsx');
    expect(findNutrientProfilesFile(['nutrient_profiles.XLSX'])).toBe('nutrient_profiles.XLSX');
    expect(findNutrientProfilesFile(['AFCD Release 3 - Food Details.xlsx'])).toBeNull();
    expect(findNutrientProfilesFile([])).toBeNull();
  });

  it('requires an explicit licence acceptance', () => {
    expect(licenceAccepted([], {})).toBe(false);
    expect(licenceAccepted(['--accept-afcd-licence'], {})).toBe(true);
    expect(licenceAccepted([], { AFCD_ACCEPT_LICENCE: '1' })).toBe(true);
    expect(licenceAccepted([], { AFCD_ACCEPT_LICENCE: 'yes' })).toBe(false);
  });

  it('explains how to place the file manually', () => {
    const text = manualInstructions('/repo/data/sources/afcd');
    expect(text).toContain(AFCD_LICENCE_URL);
    expect(text).toContain(AFCD_NUTRIENT_PROFILES_URL);
    expect(text).toContain('/repo/data/sources/afcd');
    expect(text).toContain('--accept-afcd-licence');
  });
});
