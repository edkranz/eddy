import type { McpServer } from '@modelcontextprotocol/server';
import type { Env } from '../env';

/** Stored in OAuth grants and returned by the API-key resolver; arrives as ctx.props on /mcp. */
export interface EddyAuthProps { userId: string; via: 'oauth' | 'api_key' }

export interface ToolContext {
  env: Env;
  db: D1Database;
  userId: string;
  now: () => number;
  /** Work to finish after the response (the request's ExecutionContext). Absent in tests that build a context by hand. */
  waitUntil?: (promise: Promise<unknown>) => void;
  /** How the caller signed in, and its User-Agent header: telemetry for report_bug only. */
  via?: EddyAuthProps['via'];
  userAgent?: string;
}

/** Registers a group of tools, resources or prompts. One file per group under mcp/tools/. */
export type McpRegistrar = (server: McpServer, ctx: ToolContext) => void;
