import { buildApp } from './app';
import type { Env } from './env';

const app = buildApp();

export default {
  fetch: app.fetch,
  // The nightly recovery snapshot (M3) replaces this no-op.
  async scheduled(_controller: ScheduledController, _env: Env, _ctx: ExecutionContext): Promise<void> {},
} satisfies ExportedHandler<Env>;
