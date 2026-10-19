import { CRON_FOLLOWUP_QUERY_BUDGET, runFollowupsCron } from './account/followups';
import { runAccountPurges } from './account/purges';
import { BUG_REPORT_CRON_QUERY_BUDGET, runBugReportCron } from './bug-reports/service';
import type { Env } from './env';
import { enqueueRecoverySnapshots } from './cron/snapshots';
import { countQueries } from './lib/query-count';
import { runStravaCron } from './strava/uploads';

/**
 * wrangler.jsonc `triggers`: every 15 minutes, Strava uploads (src/strava/uploads.ts: retries, and GTG days that have
 * ended, src/strava/gtg-days.ts), unfinished account
 * deletion steps (src/account/purges.ts), bug reports waiting for GitHub (src/bug-reports/service.ts) and import
 * followups (src/account/followups.ts).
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
 * The 15-minute run, one job after another so they share one invocation's D1 budget: Strava uploads first (the GTG
 * days that have ended are queued, then workouts and GTG days are sent from one sweep; users
 * are waiting for them), then deletion steps, then bug reports and import followups, each only when its whole budget
 * is left. Subrequests: Strava's sweep makes at most CRON_BATCH × EXTERNAL_CALLS_PER_ROW, the purges one gateway call
 * each, the bug reports GITHUB_CALLS_PER_REPORT each (test/bug-reports.test.ts checks the sum against the 50 of Free).
 */
export async function runQuarterHour(env: Env, now: number): Promise<void> {
  const counted = countQueries(env.DB);
  const counting: Env = { ...env, DB: counted.db };
  await job('strava', () => runStravaCron(counting, now));
  await job('purges', () => runAccountPurges(counting, now));
  if (QUARTER_HOUR_QUERY_BUDGET - counted.queries >= BUG_REPORT_CRON_QUERY_BUDGET) await job('bug_reports', () => runBugReportCron(counting, now));
  if (QUARTER_HOUR_QUERY_BUDGET - counted.queries >= CRON_FOLLOWUP_QUERY_BUDGET) await job('followups', () => runFollowupsCron(env.DB));
}

/** Crons (wrangler.jsonc `triggers`): the nightly M3 recovery snapshot (queued per user), and the 15-minute run. */
export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  if (controller.cron === STRAVA_CRON) {
    ctx.waitUntil(runQuarterHour(env, controller.scheduledTime));
    return;
  }
  ctx.waitUntil(enqueueRecoverySnapshots(env, controller.scheduledTime));
}
