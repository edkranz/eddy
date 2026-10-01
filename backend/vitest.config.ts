import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { defineWorkersConfig, readD1Migrations } from '@cloudflare/vitest-pool-workers/config';

export default defineWorkersConfig(async () => {
  const migrations = await readD1Migrations(path.join(__dirname, 'migrations'));
  const seedPath = path.join(__dirname, 'seed', 'reference.sql');
  // The seed builder emits exactly one SQL statement per line (plus `--` comment lines, e.g. the FSANZ notice).
  const seed = existsSync(seedPath)
    ? readFileSync(seedPath, 'utf8').split('\n').filter((line) => line.trim().length > 0 && !line.startsWith('--'))
    : [];
  return {
    test: {
      setupFiles: ['./test/setup.ts'],
      poolOptions: {
        workers: {
          singleWorker: true,
          wrangler: { configPath: './wrangler.jsonc' },
          miniflare: {
            // wrangler.jsonc leaves MEDIA out until R2 is enabled in production; tests keep a local bucket.
            r2Buckets: ['MEDIA'],
            bindings: {
              TEST_MIGRATIONS: migrations,
              TEST_SEED: seed,
              DEV_AUTH: '1',
              // Pinned so tests do not depend on a local .dev.vars (CI has none). Also the OAuth resource origin.
              PUBLIC_BASE_URL: 'https://api.eddy.au',
              SESSION_SECRET: 'test-session-secret-at-least-32-bytes-long',
            },
          },
        },
      },
    },
  };
});
