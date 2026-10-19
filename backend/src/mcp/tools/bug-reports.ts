import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { BUG_REPORT_KINDS } from '../../bug-reports/issue';
import { submitBugReport } from '../../bug-reports/service';
import { loadPlanSettings } from '../../plans/settings';
import type { ToolContext } from '../context';
import { SERVER_INFO } from '../info';
import { run } from '../result';

export const ReportBugInput = z.object({
  title: z.string().trim().min(1).max(120).describe('One line: what is wrong.'),
  description: z.string().trim().min(1).max(8000).describe('What happened, with the actual values or error text.'),
  expected: z.string().trim().max(2000).optional().describe('What should have happened.'),
  steps: z.string().trim().max(4000).optional().describe('How to make it happen again.'),
  tool_name: z.string().trim().max(100).optional().describe('The Eddy tool involved, e.g. get_training_state.'),
  tool_input: z.record(z.string(), z.unknown()).optional().describe('The arguments you passed to that tool.'),
  severity: z.enum(['low', 'medium', 'high']).optional().describe('high: wrong data saved or the user is blocked.'),
  kind: z.enum(BUG_REPORT_KINDS).optional().describe('"feature" for a suggestion: something Eddy could do but doesn\'t. Default "bug".'),
});
export type ReportBugInput = z.infer<typeof ReportBugInput>;

/** Tool input past this is cut, so the report stays under the telemetry limit. */
const MAX_TOOL_INPUT_CHARS = 16_000;

/** The issue's description: Claude's words, then what it expected and the steps. */
export function reportDescription(input: ReportBugInput): string {
  return [
    input.description,
    input.expected ? `**Expected:** ${input.expected}` : '',
    input.steps ? `**Steps to reproduce**\n\n${input.steps}` : '',
  ].filter(Boolean).join('\n\n');
}

export function registerBugReportTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'report_bug',
    {
      title: 'Report a bug',
      description:
        "Reports a bug in Eddy to its developer; it becomes a GitHub issue. Use it when an Eddy tool errors in a way retrying or changing the input does not fix, returns wrong or implausible data, or lacks something the user needs. " +
        'Report each problem once. Name the tool and the input you passed; the server adds the client, server version and time. ' +
        'Leave out personal details the bug does not need, and ask the user first only if the report would hold sensitive information. ' +
        'Also takes feature suggestions: set kind to "feature". ' +
        'Returns the issue URL, or status "queued" when it will be posted later. Tell the user you reported it.',
      inputSchema: ReportBugInput,
      annotations: { openWorldHint: true },
    },
    async (args) => run(async () => {
      const { timezone } = await loadPlanSettings(ctx.db, ctx.userId);
      const client = server.server.getClientVersion();
      let toolInput: unknown = args.tool_input;
      if (toolInput !== undefined && JSON.stringify(toolInput).length > MAX_TOOL_INPUT_CHARS) {
        toolInput = `${JSON.stringify(toolInput).slice(0, MAX_TOOL_INPUT_CHARS)}… (truncated)`;
      }
      const result = await submitBugReport(ctx.env, ctx.userId, {
        source: 'mcp',
        kind: args.kind,
        title: args.title,
        description: reportDescription(args),
        telemetry: {
          source: 'mcp',
          reported_at: new Date(ctx.now()).toISOString(),
          timezone,
          mcp: {
            client: client ? { name: client.name, version: client.version } : undefined,
            via: ctx.via,
            user_agent: ctx.userAgent,
            tool_name: args.tool_name,
            tool_input: toolInput,
            severity: args.severity,
          },
          server: { name: SERVER_INFO.name, version: SERVER_INFO.version },
        },
      }, ctx.now());
      return {
        ...result,
        message: result.status === 'posted'
          ? `Reported as issue #${result.issue_number}.`
          : 'Saved. Eddy posts it to GitHub as soon as it can; nothing to retry.',
      };
    }),
  );
}
