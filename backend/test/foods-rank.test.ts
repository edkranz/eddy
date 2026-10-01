import { describe, it, expect } from 'vitest';
import { normalizeBarcode, barcodeVariants, barcodeKey } from '../src/foods/barcode';
import { tokenize, rankFoods } from '../src/foods/rank';
import type { Food } from '../src/foods/types';

const f = (id: string, name: string, source: Food['source'] = 'afcd', brand: string | null = null): Food => ({
  id, source, name, brand, barcode: null, protein_per_100g: 10, kcal_per_100g: null, servings: [],
});

describe('barcode', () => {
  it('accepts 8–14 digits only', () => {
    expect(normalizeBarcode(' 9300633603628 ')).toBe('9300633603628');
    expect(normalizeBarcode('12345678')).toBe('12345678');
    expect(normalizeBarcode('1234567')).toBeNull();
    expect(normalizeBarcode('123456789012345')).toBeNull();
    expect(normalizeBarcode('93006336O3628')).toBeNull();
    expect(normalizeBarcode('')).toBeNull();
  });

  it('expands UPC-A ⇄ EAN-13 ⇄ GTIN-14 forms (Review Focus #3)', () => {
    expect(barcodeVariants('888849000029')).toEqual(['888849000029', '0888849000029', '00888849000029']);
    expect(barcodeVariants('0888849000029')).toEqual(['0888849000029', '888849000029', '00888849000029']);
    expect(barcodeVariants('00888849000029')).toEqual(['00888849000029', '0888849000029', '888849000029']);
    expect(barcodeVariants('9300633603628')).toEqual(['9300633603628', '09300633603628']);
    expect(barcodeVariants('12345670')).toEqual(['12345670']);
  });

  it('compares codes without leading zeros', () => {
    expect(barcodeKey('0888849000029')).toBe(barcodeKey('888849000029'));
  });
});

describe('tokenize (Review Focus #5)', () => {
  it('lower-cases, strips accents and metacharacters, drops 1-char tokens', () => {
    expect(tokenize('Crème  Brûlée')).toEqual(['creme', 'brulee']);
    expect(tokenize('50%_"bar:(x)')).toEqual(['50', 'bar']);
    expect(tokenize('%')).toEqual([]);
    expect(tokenize('a')).toEqual([]);
  });

  it('reduces plurals to a stem that prefix-matches the singular (eggs → egg)', () => {
    expect(tokenize('eggs')).toEqual(['egg']);
    expect(tokenize('Tomatoes berries apples')).toEqual(['tomato', 'berr', 'appl']);
    expect(tokenize('grass oats')).toEqual(['grass', 'oat']);
    expect(tokenize('es')).toEqual(['es']);
  });

  it('ranks the singular AFCD entry for a plural query', () => {
    const foods = [
      { id: 'a', name: 'Egg, chicken, whole, raw', brand: null, source: 'afcd' as const },
      { id: 'b', name: 'Blueberry, raw', brand: null, source: 'afcd' as const },
    ];
    expect(rankFoods('eggs', foods).map((f) => f.id)).toEqual(['a']);
    expect(rankFoods('blueberries', foods).map((f) => f.id)).toEqual(['b']);
  });

  it('caps at 6 tokens', () => {
    expect(tokenize('aa bb cc dd ee ff gg hh')).toHaveLength(6);
  });
});

describe('rankFoods', () => {
  const foods = [
    f('afcd-soup', 'Soup, chicken & corn, commercial, prepared'),
    f('afcd-raw', 'Chicken, breast, lean flesh, raw'),
    f('afcd-bake', 'Chicken, breast, lean flesh, baked, no added fat'),
    f('afcd-thigh', 'Chicken, thigh, lean flesh, raw'),
    f('off-1', 'Chicken breast strips', 'off', 'Ingham'),
  ];

  it('requires every token and prefers leading, whole-word, shorter names', () => {
    const ids = rankFoods('chicken breast', foods).map((x) => x.id);
    expect(ids).not.toContain('afcd-soup');
    expect(ids).not.toContain('afcd-thigh');
    expect(ids[0]).toBe('afcd-raw');
  });

  it('matches brands and prefixes', () => {
    expect(rankFoods('ingham chick', foods).map((x) => x.id)).toEqual(['off-1']);
  });

  it('ranks custom above afcd for identical names', () => {
    const ids = rankFoods('greek yoghurt', [f('afcd-y', 'Greek yoghurt'), f('c-1', 'Greek yoghurt', 'custom')]).map((x) => x.id);
    expect(ids).toEqual(['c-1', 'afcd-y']);
  });

  it('dedupes by id, honours limit and returns [] for empty queries', () => {
    expect(rankFoods('chicken', [...foods, ...foods], 2)).toHaveLength(2);
    expect(rankFoods('  ', foods)).toEqual([]);
  });
});
