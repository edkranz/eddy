import type { Env } from './env';
import { writeRecoverySnapshots } from './cron/snapshots';

/** Nightly cron (wrangler.jsonc `triggers`): the M3 recovery snapshot. */
export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  ctx.waitUntil(writeRecoverySnapshots(env, controller.scheduledTime));
}
