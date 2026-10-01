import type { McpRegistrar } from './context';
import { registerExerciseTools } from './tools/exercises';
import { registerTrainingTools } from './tools/training';

/**
 * Every tool, resource and prompt group on the Eddy MCP server.
 * Later milestones add a file under mcp/tools/ and append its registrar here.
 */
export const MCP_REGISTRARS: McpRegistrar[] = [registerTrainingTools, registerExerciseTools];
