// Pure parts of scripts/bootstrap-owner.ts: argument parsing, the refuse/create/mint decision and the SQL.
// The SQL reuses the statements the Worker runs (first sign-in, API key creation) with the values inlined,
// because `wrangler d1 execute --file` takes plain SQL.
import { INSERT_API_KEY_SQL, newApiKeyRecord } from '../apikeys/service';
import { uuidv7 } from '../lib/ids';
import { nowIso } from '../lib/time';
import {
  defaultSettingsBindings,
  INSERT_DEFAULT_SETTINGS_SQL,
  INSERT_USER_SQL,
  insertUserBindings,
  unlinkedAppleSub,
} from './users';

export const BOOTSTRAP_KEY_NAME = 'iPhone (bootstrap)';

export interface BootstrapArgs {
  target: 'local' | 'remote';
  out: string;
  userId?: string;
}

export function parseBootstrapArgs(argv: string[]): BootstrapArgs {
  let local = false;
  let remote = false;
  let out: string | undefined;
  let userId: string | undefined;
  const value = (flag: string, i: number): string => {
    const v = argv[i + 1];
    if (v === undefined || v.startsWith('--')) throw new Error(`${flag} needs a value`);
    return v;
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    const [flag, inline] = arg.includes('=') ? [arg.slice(0, arg.indexOf('=')), arg.slice(arg.indexOf('=') + 1)] : [arg, undefined];
    if (flag === '--local') local = true;
    else if (flag === '--remote') remote = true;
    else if (flag === '--out') out = inline ?? value('--out', i++);
    else if (flag === '--user') userId = inline ?? value('--user', i++);
    else if (flag === '--') continue;
    else throw new Error(`Unknown argument ${flag}`);
  }
  if (local && remote) throw new Error('Pass either --local or --remote, not both');
  if (!out) throw new Error('--out <file> is required: the key is written there, never printed');
  return { target: remote ? 'remote' : 'local', out, ...(userId ? { userId } : {}) };
}

export type BootstrapMode = { mode: 'create' } | { mode: 'mint'; userId: string };

/** Creating an owner is only allowed on an empty database; `--user` mints a key for an existing account. */
export function planBootstrap(existingUserIds: string[], requestedUserId: string | undefined): BootstrapMode {
  if (requestedUserId !== undefined) {
    if (!existingUserIds.includes(requestedUserId)) throw new Error(`No user ${requestedUserId} in this database`);
    return { mode: 'mint', userId: requestedUserId };
  }
  if (existingUserIds.length > 0) {
    const n = existingUserIds.length;
    throw new Error(`The database already has ${n} user${n === 1 ? '' : 's'}; pass --user <id> to mint a key for one of them`);
  }
  return { mode: 'create' };
}

export function sqlLiteral(v: string | number | null): string {
  if (v === null) return 'NULL';
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) throw new Error(`Cannot inline ${v} into SQL`);
    return String(v);
  }
  return `'${v.replace(/'/g, "''")}'`;
}

/** Replaces each `?` placeholder in order. The statements used here contain no `?` inside string literals. */
function inline(sql: string, bindings: (string | number | null)[]): string {
  let i = 0;
  const out = sql.replace(/\?/g, () => {
    if (i >= bindings.length) throw new Error('Too few bindings for statement');
    return sqlLiteral(bindings[i++]!);
  });
  if (i !== bindings.length) throw new Error('Too many bindings for statement');
  return `${out.replace(/\s*\n\s*/g, ' ')};`;
}

export interface BootstrapPlan {
  userId: string;
  /** Plaintext key. The caller writes it to a private file; it is not part of `statements`. */
  key: string;
  statements: string[];
}

export async function bootstrapStatements(mode: BootstrapMode, now = nowIso()): Promise<BootstrapPlan> {
  const userId = mode.mode === 'mint' ? mode.userId : uuidv7();
  const apiKey = await newApiKeyRecord(userId, BOOTSTRAP_KEY_NAME, now);
  const keyStatement = inline(INSERT_API_KEY_SQL, apiKey.bindings);
  if (mode.mode === 'mint') return { userId, key: apiKey.key, statements: [keyStatement] };
  // A brand-new user has no sync counter yet, so its settings row takes server_seq 1 (what allocateSeq returns).
  const seq = 1;
  return {
    userId,
    key: apiKey.key,
    statements: [
      inline('INSERT INTO sync_counters (user_id, value) VALUES (?, ?)', [userId, seq]),
      inline(INSERT_USER_SQL, insertUserBindings(userId, unlinkedAppleSub(userId), null, now)),
      inline(INSERT_DEFAULT_SETTINGS_SQL, defaultSettingsBindings(userId, now, seq)),
      keyStatement,
    ],
  };
}
