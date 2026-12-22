import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import { loadEngineInput } from '../engine/load';
import { computeTrainingState } from '../engine/state';
import type { AppEnv } from '../env';
import { z } from 'zod';
import { MuscleState, TrainingState } from '../shared/training-state';

export const trainingStateRoutes = new Hono<AppEnv>();

trainingStateRoutes.use('*', requireUser);

/** GET /v1/training-state → TrainingState (spec §7.6). Computed per request; never cached. */
trainingStateRoutes.get('/', async (c) => {
  const input = await loadEngineInput(c.env.DB, c.get('userId'), Date.now());
  const state = TrainingState.parse(computeTrainingState(input));
  c.header('Cache-Control', 'no-store');
  return c.json(state);
});

const HISTORY_DEFAULT = 30;
const HISTORY_MAX = 90;

/**
 * GET /v1/training-state/history?limit=N → { snapshots: [{ at, muscles }] }, newest first: the nightly recovery
 * snapshots (cron/snapshots.ts) so the app can show the body as it was on an earlier night. Only the muscle states
 * are returned; a stored row whose muscles no longer parse is skipped.
 */
trainingStateRoutes.get('/history', async (c) => {
  const raw = Number(c.req.query('limit') ?? HISTORY_DEFAULT);
  const limit = Number.isInteger(raw) && raw >= 1 ? Math.min(raw, HISTORY_MAX) : HISTORY_DEFAULT;
  const { results } = await c.env.DB
    .prepare('SELECT at, state FROM recovery_snapshots WHERE user_id = ? ORDER BY at DESC LIMIT ?')
    .bind(c.get('userId'), limit)
    .all<{ at: string; state: string }>();
  const snapshots: { at: string; muscles: MuscleState[] }[] = [];
  for (const row of results) {
    let parsed: unknown;
    try {
      parsed = (JSON.parse(row.state) as { muscles?: unknown }).muscles;
    } catch {
      continue;
    }
    const muscles = z.array(MuscleState).safeParse(parsed);
    if (muscles.success) snapshots.push({ at: row.at, muscles: muscles.data });
  }
  c.header('Cache-Control', 'no-store');
  return c.json({ snapshots });
});
