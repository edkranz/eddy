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

describe('rankFoods match quality', () => {
  const g = (id: string, name: string, source: Food['source'], protein: number, kcal: number | null): Food => ({
    id, source, name, brand: null, barcode: null, protein_per_100g: protein, kcal_per_100g: kcal, servings: [],
  });

  it('reads AFCD cooking methods as "cooked", preferring boiled, but never "uncooked" or "raw"', () => {
    const foods = [
      g('boiled', 'Rice, white, boiled or rice cooker, no added salt', 'afcd', 3.1, 157.5),
      g('instant', "Rice, white, purchased as 'instant', microwaved", 'afcd', 3.4, 153.7),
      g('dry', 'Rice, white, uncooked', 'afcd', 7, 339.9),
      g('egg', 'Egg, chicken, whole, raw', 'afcd', 12.6, 127.4),
    ];
    expect(rankFoods('white rice, cooked', foods).map((x) => [x.id, x.confidence])).toEqual([['boiled', 'high'], ['instant', 'high']]);
    expect(rankFoods('rice, raw', foods).map((x) => x.id)).toEqual(['dry']);
    expect(rankFoods('egg, whole, cooked', foods)).toEqual([]);
  });

  it('allows one missing word in 3+ word queries, ranked below full matches and marked low', () => {
    const foods = [
      g('wild', 'Rice, wild, boiled, no added salt', 'afcd', 4, 101.8),
      g('white', 'Rice, white, boiled or rice cooker, no added salt', 'afcd', 3.1, 157.5),
      g('cabbage', 'Cabbage, white, boiled, drained', 'afcd', 1.2, 25.1),
    ];
    const ranked = rankFoods('basmati rice, boiled', foods);
    expect(ranked.map((x) => x.id)).toEqual(['white', 'wild']); // cabbage matches only through synonyms
    expect(ranked[0]).toMatchObject({ confidence: 'high' });
    expect(ranked[1]).toMatchObject({ confidence: 'low', warning: 'name lacks "basmati"' });
    expect(rankFoods('chicken breast', [g('t', 'Chicken, thigh, lean flesh, raw', 'afcd', 20, 120)])).toEqual([]);
  });

  it('puts confident AFCD foods above confident upstream products', () => {
    const ranked = rankFoods('chicken sausage', [
      g('off-s', 'Chicken sausage', 'off', 12, 230),
      g('afcd-s', 'Sausage, chicken, flavoured, fried, no added fat', 'afcd', 18.2, 201),
    ]);
    expect(ranked.map((x) => x.id)).toEqual(['afcd-s', 'off-s']);
  });

  it('drops upstream products that share too few words with the query', () => {
    expect(rankFoods('egg whole cooked', [g('off-q', 'Quenelles cèpes - façon persillade', 'off', 7.1, 193)])).toEqual([]);
  });

  it('marks meal kits and mixed dishes low for a single-food query', () => {
    const kit = g('off-kit', 'Pre-cooked pad see ew sauce, tofu and vegetables with rice noodles and sesame seeds real meal kit', 'off', 3.33, 211);
    const plain = g('off-plain', 'Rice noodles, cooked', 'off', 2.6, 120);
    const ranked = rankFoods('rice noodles cooked', [kit, plain]);
    expect(ranked.map((x) => [x.id, x.confidence])).toEqual([['off-plain', 'high'], ['off-kit', 'low']]);
    expect(rankFoods('chicken and rice meal', [g('off-m', 'Chicken and rice meal', 'off', 9, 150)])[0]?.confidence).toBe('high');
  });

  it('flags upstream values implausible for the food asked for, but trusts AFCD and custom foods', () => {
    const ranked = rankFoods('jasmine rice cooked', [g('off-j', 'Jasmine cooked rice', 'off', 3.75, 225), g('c-j', 'Jasmine rice, cooked', 'custom', 3.75, 225)]);
    expect(ranked.map((x) => [x.id, x.confidence])).toEqual([['c-j', 'high'], ['off-j', 'low']]);
    expect(ranked[1]!.warning).toMatch(/225 kcal per 100 g/);
    expect(rankFoods('egg cooked', [g('off-e', 'Egg cooked', 'off', 4, 140)])[0]).toMatchObject({ confidence: 'low', warning: expect.stringMatching(/4 g protein .* whole egg/) });
  });
});
