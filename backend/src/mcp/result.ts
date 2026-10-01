import type { CallToolResult } from '@modelcontextprotocol/server';
import { ZodError } from 'zod';
import { ApiError } from '../lib/errors';

export function json(data: unknown): CallToolResult {
  return { content: [{ type: 'text', text: JSON.stringify(data) }] };
}

export function toolError(message: string): CallToolResult {
  return { content: [{ type: 'text', text: message }], isError: true };
}

/** Runs a tool body. Expected failures become actionable tool errors; unexpected ones are logged and hidden. */
export async function run(fn: () => Promise<unknown>): Promise<CallToolResult> {
  try {
    return json(await fn());
  } catch (e) {
    if (e instanceof ApiError) return toolError(e.message);
    if (e instanceof ZodError) {
      return toolError(`invalid arguments: ${e.issues.map((i) => `${i.path.join('.') || '(root)'}: ${i.message}`).join('; ')}`);
    }
    console.error('mcp tool failed', e);
    return toolError('internal error while running this tool; retry once, then tell the user the Eddy server failed');
  }
}
