import { OAuthProvider } from '@cloudflare/workers-oauth-provider';
import { buildApp } from './app';
import { scheduled } from './cron';
import { consumeSnapshotBatch } from './cron/snapshots';
import type { Env } from './env';
import { mcpApiHandler } from './mcp/handler';
import { buildOAuthOptions } from './oauth/provider';

const app = buildApp();
const defaultHandler: ExportedHandler<Env> = {
  fetch: (request, env, ctx) => app.fetch(request, env, ctx),
};

/** One provider per public origin: the OAuth resource must equal the origin clients call (prod or wrangler dev). */
const providers = new Map<string, OAuthProvider<Env>>();

function providerFor(env: Env): OAuthProvider<Env> {
  const base = env.PUBLIC_BASE_URL.replace(/\/+$/, '');
  let provider = providers.get(base);
  if (!provider) {
    provider = new OAuthProvider<Env>(buildOAuthOptions(base, { api: mcpApiHandler, default: defaultHandler }));
    providers.set(base, provider);
  }
  return provider;
}

export default {
  fetch(request, env, ctx) {
    return providerFor(env).fetch(request, env, ctx);
  },
  scheduled,
  /** The nightly snapshot queue: one user per invocation (src/cron/snapshots.ts). */
  async queue(batch, env, _ctx) {
    await consumeSnapshotBatch(batch, env);
  },
} satisfies ExportedHandler<Env>;
