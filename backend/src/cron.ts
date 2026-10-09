import { CRON_FOLLOWUP_QUERY_BUDGET, runFollowupsCron } from './account/followups';
import { runAccountPurges } from './account/purges';
import type { Env } from './env';
import { writeRecoverySnapshots } from './cron/snapshots';
import { countQueries } from './lib/query-count';
import { runStravaCron } from './strava/uploads';

/**
 * wrangler.jsonc `triggers`: every 15 minutes, Strava upload retries (src/strava/uploads.ts), unfinished account
 * deletion steps (src/account/purges.ts) and import followups (src/account/followups.ts).
 */
export const STRAVA_CRON = '*/15 * * * *';
/** D1 queries the 15-minute run may make in all (Workers Free: 50 per invocation). */
export const QUARTER_HOUR_QUERY_BUDGET = 48;

/** One job of the 15-minute run; a failure is logged and the next job still runs. */
async function job(name: string, run: () => Promise<unknown>): Promise<void> {
  try {
    await run();
  } catch (err) {
    console.error(JSON.stringify({ msg: 'cron job failed', job: name, error: err instanceof Error ? err.name : 'error' }));
  }
}

/**
 * The 15-minute run, one job after another so they share one invocation's D1 budget: Strava uploads first (users
 * are waiting for them), then deletion steps, then import followups, which run only when their whole budget is left.
 */
export async function runQuarterHour(env: Env, now: number): Promise<void> {
  const counted = countQueries(env.DB);
  const counting: Env = { ...env, DB: counted.db };
  await job('strava', () => runStravaCron(counting, now));
  await job('purges', () => runAccountPurges(counting, now));
  if (QUARTER_HOUR_QUERY_BUDGET - counted.queries >= CRON_FOLLOWUP_QUERY_BUDGET) await job('followups', () => runFollowupsCron(env.DB));
}

/** Crons (wrangler.jsonc `triggers`): the nightly M3 recovery snapshot, and the 15-minute run. */
export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  if (controller.cron === STRAVA_CRON) {
    ctx.waitUntil(runQuarterHour(env, controller.scheduledTime));
    return;
  }
  ctx.waitUntil(writeRecoverySnapshots(env, controller.scheduledTime));
}
