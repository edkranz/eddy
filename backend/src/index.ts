import { buildApp } from './app';
import { writeRecoverySnapshots } from './cron/snapshots';
import type { Env } from './env';

const app = buildApp();

export async function scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
  ctx.waitUntil(writeRecoverySnapshots(env, controller.scheduledTime));
}

export default { fetch: app.fetch, scheduled } satisfies ExportedHandler<Env>;
