import { Hono } from 'hono';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { rankByName } from '../lib/fuzzy';
import { parseJsonColumn } from '../lib/json';
import { notFoundError } from '../lib/errors';
import { getExerciseProgress } from './progress-service';
import { loadExercises } from './repo';
import { loadExerciseSettingsMap } from './settings';
import { findSubstitutes } from './substitutes';

export const exerciseRoutes = new Hono<AppEnv>();
exerciseRoutes.use('*', requireUser);

/** GET /v1/exercises/:id/substitutes?profile=<equipment profile id> */
exerciseRoutes.get('/:id/substitutes', async (c) => {
  const userId = c.var.userId;
  const id = c.req.param('id');
  const all = await loadExercises(c.env.DB, userId);
  const target = all.find((e) => e.id === id);
  if (!target) {
    const suggestions = rankByName(id.replace(/[-_]+/g, ' '), all, (e) => [e.name, ...e.aliases], 3).map((r) => ({
      exercise_id: r.item.id,
      name: r.item.name,
      score: r.score,
    }));
    throw notFoundError(`Exercise '${id}' not found`, { suggestions });
  }
  let available: string[] | null = null;
  const profileId = c.req.query('profile');
  if (profileId) {
    const p = await c.env.DB.prepare(
      `SELECT equipment FROM equipment_profiles WHERE id = ? AND user_id = ? AND deleted_at IS NULL`,
    )
      .bind(profileId, userId)
      .first<{ equipment: string }>();
    if (!p) throw notFoundError(`Equipment profile '${profileId}' not found`);
    available = parseJsonColumn<string[]>(p.equipment) ?? [];
  }
  const avoided = new Set([...(await loadExerciseSettingsMap(c.env.DB, userId))].filter(([, s]) => s.preference === 'avoid').map(([k]) => k));
  return c.json({ substitutes: findSubstitutes(target, all, available, 10, avoided) });
});

/** GET /v1/exercises/:id/progress */
exerciseRoutes.get('/:id/progress', async (c) =>
  c.json(await getExerciseProgress(c.env.DB, c.var.userId, c.req.param('id'))),
);
