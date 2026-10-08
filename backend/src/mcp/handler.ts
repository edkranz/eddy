import { createMcpHandler } from 'agents/mcp/server';
import type { Env } from '../env';
import type { EddyAuthProps, ToolContext } from './context';
import { createEddyMcpServer } from './server';

export const MCP_ROUTE = '/mcp';

/** Serves one MCP request for an authenticated user (stateless streamable HTTP; legacy 2025 clients supported). */
export function serveMcp(request: Request, env: Env, ctx: ExecutionContext, props: EddyAuthProps): Promise<Response> {
  const toolCtx: ToolContext = {
    env, db: env.DB, userId: props.userId, now: () => Date.now(), waitUntil: (promise) => ctx.waitUntil(promise),
  };
  return createMcpHandler(() => createEddyMcpServer(toolCtx), { route: MCP_ROUTE })(request, env, ctx);
}

/** The OAuthProvider apiHandler. The provider has already verified the token and set ctx.props. */
export const mcpApiHandler = {
  fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const props = (ctx as ExecutionContext & { props?: Partial<EddyAuthProps> }).props;
    if (!props?.userId || (props.via !== 'oauth' && props.via !== 'api_key')) {
      return Promise.resolve(new Response('Unauthorized', { status: 401 }));
    }
    return serveMcp(request, env, ctx, { userId: props.userId, via: props.via });
  },
};
