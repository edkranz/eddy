export interface FoodServing {
  label: string;
  grams: number;
}

export interface FoodSeed {
  id: string;
  source: 'afcd';
  name: string;
  brand: null;
  barcode: null;
  protein_per_100g: number;
  kcal_per_100g: number | null;
  servings: FoodServing[];
}

export interface ReferenceFood extends FoodSeed {
  ref_version: number;
}
