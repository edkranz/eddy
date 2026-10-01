export const AFCD_TITLE = 'Australian Food Composition Database – Release 3 (December 2025)';
export const AFCD_LICENCE_NAME =
  'FSANZ Data User Licence Agreement, based on Creative Commons Attribution-ShareAlike 3.0 Australia';
export const AFCD_LICENCE_URL =
  'https://www.foodstandards.gov.au/science-data/monitoringnutrients/afcd/datauserlicenceagreement';
export const AFCD_ATTRIBUTION = `Food composition data: Food Standards Australia New Zealand (FSANZ), ${AFCD_TITLE}.`;
export const AFCD_CHANGES =
  'Changes: Eddy uses only the public food key, food name, protein (g per 100 g) and energy with dietary fibre ' +
  '(kJ per 100 g) from the "All solids & liquids per 100 g" sheet. Energy is converted to kcal by dividing by 4.184 ' +
  'and rounded to 0.1. FSANZ does not endorse Eddy or its use of the data.';
export const AFCD_AUSTRALIAN_DATA =
  'This data is based on Australian foods and may not be appropriate for use in other countries.';
// Verbatim from clause 1 (Definitions) of the licence page, fetched 2026-10-01. Do not paraphrase.
export const AFCD_LIMITATION_STATEMENT =
  'There are limitations associated with food composition databases. Food composition data used in the database or databases may represent an average of the nutrient content of a particular sample of foods and ingredients, determined at a particular time. The nutrient composition of foods and ingredients can vary substantially between batches and brands because of a number of factors, including changes in season, processing practices and ingredient source, and methods of calculation.';

export function afcdNotice(): string {
  return [
    AFCD_ATTRIBUTION,
    `Licence: ${AFCD_LICENCE_NAME} – ${AFCD_LICENCE_URL}`,
    `Limitation of Data Statement: ${AFCD_LIMITATION_STATEMENT}`,
    AFCD_AUSTRALIAN_DATA,
    AFCD_CHANGES,
    'The derived food rows are distributed under the same licence.',
  ].join('\n');
}
