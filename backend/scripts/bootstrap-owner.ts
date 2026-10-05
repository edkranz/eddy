// Creates the first Eddy account without Sign in with Apple, plus an access key for POST /v1/auth/key.
//
// Usage (from the repo root): pnpm --filter backend bootstrap-owner [--local|--remote] --out <file> [--user <id>]
//   --local / --remote   which D1 database (default --local, the `wrangler dev` database)
//   --out <file>         where the key is written (mode 0600). The key is never printed.
//   --user <id>          mint a key for this existing user instead of creating one
//
// Creating a user is refused when the database already has any user. The user's apple_sub is `unlinked:<id>`
// until Sign in with Apple is linked from Settings (POST /v1/auth/apple/link).
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { bootstrapStatements, parseBootstrapArgs, planBootstrap, type BootstrapArgs } from '../src/auth/bootstrap';

const backendDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function wrangler(args: BootstrapArgs, extra: string[]): string {
  try {
    return execFileSync('pnpm', ['exec', 'wrangler', 'd1', 'execute', 'eddy', `--${args.target}`, ...extra], {
      cwd: backendDir,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch (err) {
    const e = err as { stdout?: string; stderr?: string };
    process.stderr.write(`${e.stdout ?? ''}${e.stderr ?? ''}`);
    throw new Error(`wrangler d1 execute failed (${args.target})`);
  }
}

function existingUserIds(args: BootstrapArgs): string[] {
  const out = wrangler(args, ['--json', '--command', 'SELECT id FROM users']);
  const parsed = JSON.parse(out.slice(out.indexOf('['))) as { results: { id: string }[] }[];
  return parsed.flatMap((r) => r.results.map((row) => row.id));
}

async function main(): Promise<void> {
  const args = parseBootstrapArgs(process.argv.slice(2));
  const out = path.resolve(process.env.INIT_CWD ?? process.cwd(), args.out);
  const mode = planBootstrap(existingUserIds(args), args.userId);
  const plan = await bootstrapStatements(mode);

  // Write the key first so an unwritable path fails before anything reaches the database.
  writeFileSync(out, `${plan.key}\n`, { mode: 0o600 });
  chmodSync(out, 0o600);
  const dir = mkdtempSync(path.join(tmpdir(), 'eddy-bootstrap-'));
  const sqlFile = path.join(dir, 'bootstrap.sql');
  try {
    writeFileSync(sqlFile, `${plan.statements.join('\n')}\n`, { mode: 0o600 });
    wrangler(args, ['--yes', '--file', sqlFile]);
  } catch (err) {
    rmSync(out, { force: true });
    throw err;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  console.log(out);
}

main().catch((err: unknown) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
