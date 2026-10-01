import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import { loadEngineInput } from '../engine/load';
import { computeTrainingState } from '../engine/state';
import type { AppEnv } from '../env';
import { TrainingState } from '../shared/training-state';

export const trainingStateRoutes = new Hono<AppEnv>();

trainingStateRoutes.use('*', requireUser);

/** GET /v1/training-state → TrainingState (spec §7.6). Computed per request; never cached. */
trainingStateRoutes.get('/', async (c) => {
  const input = await loadEngineInput(c.env.DB, c.get('userId'), Date.now());
  const state = TrainingState.parse(computeTrainingState(input));
  c.header('Cache-Control', 'no-store');
  return c.json(state);
});
