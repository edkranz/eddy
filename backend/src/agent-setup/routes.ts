import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { mcpResource } from '../oauth/provider';
import { agentSetupResponse } from './content';

/** The public path of the setup page rendered from the same content. */
export const AGENT_SETUP_PAGE_PATH = '/docs/mcp';

export const agentSetupRoutes = new Hono<AppEnv>();

/**
 * GET /v1/agent-setup: how to connect an agent, as data for the app's "Connect an agent" screen. Public like the page
 * at `/docs/mcp` (nothing in it is per user), and cached as briefly.
 */
agentSetupRoutes.get('/', (c) => {
  const base = c.env.PUBLIC_BASE_URL.replace(/\/+$/, '');
  c.header('Cache-Control', 'public, max-age=300');
  return c.json(agentSetupResponse(mcpResource(base), `${base}${AGENT_SETUP_PAGE_PATH}`));
});
