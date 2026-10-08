// Writes GET /v1/agent-setup's body for production (https://api.eddy.au) to ios/EddyTests/Fixtures/agent-setup.json,
// which the iOS AgentSetup tests decode and the UI tests serve to the app. test/agent-setup.test.ts fails when the
// committed file is stale. Run from backend/: pnpm agent-setup:export
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { agentSetupResponse } from '../src/agent-setup/content.ts';

const out = fileURLToPath(new URL('../../ios/EddyTests/Fixtures/agent-setup.json', import.meta.url));
const body = agentSetupResponse('https://api.eddy.au/mcp', 'https://api.eddy.au/docs/mcp');
writeFileSync(out, `${JSON.stringify(body, null, 2)}\n`);
console.log(`wrote ${body.clients.length} clients to ${out}`);
