import { createMcpHandler } from 'agents/mcp/server';
import { isUserLive } from '../auth/live-cache';
import type { Env } from '../env';
import type { EddyAuthProps, ToolContext } from './context';
import { createEddyMcpServer } from './server';

export const MCP_ROUTE = '/mcp';

/** Serves one MCP request for an authenticated user (stateless streamable HTTP; legacy 2025 clients supported). */
export function serveMcp(request: Request, env: Env, ctx: ExecutionContext, props: EddyAuthProps): Promise<Response> {
  const toolCtx: ToolContext = {
    env, db: env.DB, userId: props.userId, now: () => Date.now(), waitUntil: (promise) => ctx.waitUntil(promise),
    via: props.via, userAgent: request.headers.get('User-Agent') ?? undefined,
  };
  return createMcpHandler(() => createEddyMcpServer(toolCtx), { route: MCP_ROUTE })(request, env, ctx);
}

/**
 * The OAuthProvider apiHandler. The provider has already verified the token and set ctx.props. An OAuth token lives in
 * KV, apart from D1, so its user is checked here, the same way requireUser checks an app session (auth/live-cache.ts:
 * a confirmed user is remembered per isolate for up to a minute, and no write lands for a deleted user meanwhile). So
 * a token left over from a deleted account is refused even while its grant is still in KV (account deletion revokes
 * the grants, and the cron retries that when KV fails). API keys are looked up in D1 on every request and are deleted
 * with the account.
 */
export const mcpApiHandler = {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const props = (ctx as ExecutionContext & { props?: Partial<EddyAuthProps> }).props;
    if (!props?.userId || (props.via !== 'oauth' && props.via !== 'api_key')) {
      return new Response('Unauthorized', { status: 401 });
    }
    if (props.via === 'oauth' && !(await isUserLive(env.DB, props.userId))) {
      return new Response('Unauthorized', { status: 401 });
    }
    return serveMcp(request, env, ctx, { userId: props.userId, via: props.via });
  },
};
