import { Client, StreamableHTTPClientTransport, type CallToolResult } from '@modelcontextprotocol/client';
import { createExecutionContext, env } from 'cloudflare:test';
import type { Env } from '../src/env';
import { serveMcp } from '../src/mcp/handler';
import { BASE, workerFetch } from './m4-fixtures';

/**
 * A Request built in the test Worker (SELF.fetch included) has no Host header, and the MCP handler's DNS-rebinding
 * check requires one. The abort signal is dropped: `client.close()` aborts it, which workerd reports as an unhandled
 * rejection even after the response has completed.
 */
function toRequest(url: string | URL, init?: RequestInit): Request {
  const headers = new Headers(init?.headers);
  headers.set('host', new URL(url).host);
  return new Request(url, { ...init, headers, signal: undefined });
}

type Send = (req: Request) => Promise<Response>;

/**
 * Builds a client whose requests go through `send`. After initialize the client opens a standalone GET stream (the
 * stateless server answers 405). `close()` waits for every in-flight request first, so none outlives the test's
 * isolated storage.
 */
async function connect(send: Send, token?: string): Promise<Client> {
  const client = new Client({ name: 'eddy-test', version: '1.0.0' });
  const pending = new Set<Promise<unknown>>();
  const transport = new StreamableHTTPClientTransport(new URL(`${BASE()}/mcp`), {
    fetch: (url, init) => {
      const p = send(toRequest(url, init));
      pending.add(p);
      void p.finally(() => pending.delete(p)).catch(() => undefined);
      return p;
    },
    ...(token === undefined ? {} : { authProvider: { token: async () => token } }),
  });
  await client.connect(transport);
  const close = client.close.bind(client);
  client.close = async () => {
    await Promise.allSettled([...pending]);
    await close();
  };
  return client;
}

/** Connects an MCP client straight to the MCP handler as `userId`, bypassing OAuth. */
export function connectDirect(userId: string): Promise<Client> {
  return connect((req) => serveMcp(req, env, createExecutionContext(), { userId, via: 'api_key' }));
}

/** Like connectDirect, with a chosen Env and ExecutionContext (to wait for the tools' waitUntil work). */
export function connectDirectWith(userId: string, e: Env, ctx: ExecutionContext): Promise<Client> {
  return connect((req) => serveMcp(req, e, ctx, { userId, via: 'api_key' }));
}

/** Connects through the whole Worker (OAuth provider included) with a bearer token. */
export function connectWithToken(token: string): Promise<Client> {
  return connect((req) => workerFetch(req), token);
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
