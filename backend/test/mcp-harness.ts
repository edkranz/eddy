import { Client, StreamableHTTPClientTransport, type CallToolResult } from '@modelcontextprotocol/client';
import { createExecutionContext, env } from 'cloudflare:test';
import { serveMcp } from '../src/mcp/handler';
import { BASE, workerFetch } from './m4-fixtures';

/** A Request built in the Worker has no Host header; the MCP handler's DNS-rebinding check requires one. */
function withHost(req: Request): Request {
  const headers = new Headers(req.headers);
  headers.set('host', new URL(req.url).host);
  return new Request(req, { headers });
}

/** Connects an MCP client straight to the MCP handler as `userId`, bypassing OAuth. */
export async function connectDirect(userId: string): Promise<Client> {
  const client = new Client({ name: 'eddy-test', version: '1.0.0' });
  const transport = new StreamableHTTPClientTransport(new URL(`${BASE()}/mcp`), {
    fetch: (url, init) => serveMcp(withHost(new Request(url, init)), env, createExecutionContext(), { userId, via: 'api_key' }),
  });
  await client.connect(transport);
  return client;
}

/** Connects through the whole Worker (OAuth provider included) with a bearer token. */
export async function connectWithToken(token: string): Promise<Client> {
  const client = new Client({ name: 'eddy-test', version: '1.0.0' });
  const transport = new StreamableHTTPClientTransport(new URL(`${BASE()}/mcp`), {
    fetch: (url, init) => workerFetch(url, init),
    authProvider: { token: async () => token },
  });
  await client.connect(transport);
  return client;
}

export function textOf(result: CallToolResult): string {
  return result.content
    .filter((c): c is { type: 'text'; text: string } => c.type === 'text')
    .map((c) => c.text)
    .join('\n');
}

export async function callJson<T = Record<string, unknown>>(client: Client, name: string, args: Record<string, unknown> = {}): Promise<T> {
  const result = (await client.callTool({ name, arguments: args })) as CallToolResult;
  if (result.isError) throw new Error(`tool ${name} failed: ${textOf(result)}`);
  return JSON.parse(textOf(result)) as T;
}

export async function callError(client: Client, name: string, args: Record<string, unknown> = {}): Promise<string> {
  const result = (await client.callTool({ name, arguments: args })) as CallToolResult;
  if (!result.isError) throw new Error(`expected ${name} to fail but it returned: ${textOf(result)}`);
  return textOf(result);
}
