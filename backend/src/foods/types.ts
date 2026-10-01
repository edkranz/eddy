import { z } from 'zod';

export const FoodSource = z.enum(['afcd', 'off', 'usda', 'custom']);
export type FoodSource = z.infer<typeof FoodSource>;

export const FoodServing = z.object({ label: z.string().min(1), grams: z.number().positive() });
export type FoodServing = z.infer<typeof FoodServing>;

/** Wire shape for /v1/foods/*, /v1/reference.foods and reference.json.foods (contracts §0.4, §4). */
export const Food = z.object({
  id: z.string(),
  source: FoodSource,
  name: z.string(),
  brand: z.string().nullable(),
  barcode: z.string().nullable(),
  protein_per_100g: z.number(),
  kcal_per_100g: z.number().nullable(),
  servings: z.array(FoodServing),
});
export type Food = z.infer<typeof Food>;

export type Fetcher = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;

export class UpstreamError extends Error {
  constructor(readonly upstream: 'off' | 'usda', message: string) {
    super(message);
    this.name = 'UpstreamError';
  }
}
