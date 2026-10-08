import type { Env } from './env';
import { writeRecoverySnapshots } from './cron/snapshots';
import { runStravaCron } from './strava/uploads';

/** wrangler.jsonc `triggers`: every 15 minutes, Strava upload retries (src/strava/uploads.ts). */
export const STRAVA_CRON = '*/15 * * * *';

/** Crons (wrangler.jsonc `triggers`): the nightly M3 recovery snapshot, and Strava upload retries every 15 minutes. */
export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  if (controller.cron === STRAVA_CRON) {
    ctx.waitUntil(runStravaCron(env, controller.scheduledTime));
    return;
  }
  ctx.waitUntil(writeRecoverySnapshots(env, controller.scheduledTime));
}
