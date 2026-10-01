import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv, Env } from '../env';
import { lookupBarcode, searchFoods, type FoodsDeps } from './service';

export function foodsDepsFrom(env: Env, userId: string): FoodsDeps {
  return {
    db: env.DB,
    userId,
    // Resolve the global fetch at call time (keeps tests able to spy on it).
    fetcher: (input, init) => fetch(input, init),
    usdaApiKey: env.USDA_API_KEY || 'DEMO_KEY',
  };
}

export const foodsRoutes = new Hono<AppEnv>();
foodsRoutes.use('*', requireUser);

foodsRoutes.get('/search', async (c) => {
  const foods = await searchFoods(foodsDepsFrom(c.env, c.get('userId')), c.req.query('q') ?? '');
  return c.json({ foods });
});

foodsRoutes.get('/barcode/:code', async (c) => {
  const food = await lookupBarcode(foodsDepsFrom(c.env, c.get('userId')), c.req.param('code'));
  return c.json({ food });
});
