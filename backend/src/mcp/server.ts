import { McpServer } from '@modelcontextprotocol/server';
import type { ToolContext } from './context';
import { SERVER_INSTRUCTIONS } from './instructions';
import { MCP_REGISTRARS } from './registry';

export const SERVER_INFO = { name: 'eddy', title: 'Eddy', version: '1.0.0' };

/** Builds a fresh server for one request. The stateless handler requires a new instance per request. */
export function createEddyMcpServer(ctx: ToolContext): McpServer {
  const server = new McpServer({ ...SERVER_INFO }, { instructions: SERVER_INSTRUCTIONS });
  for (const register of MCP_REGISTRARS) register(server, ctx);
  return server;
}
