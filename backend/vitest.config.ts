import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { defineWorkersConfig, readD1Migrations } from '@cloudflare/vitest-pool-workers/config';

export default defineWorkersConfig(async () => {
  const migrations = await readD1Migrations(path.join(__dirname, 'migrations'));
  const seedPath = path.join(__dirname, 'seed', 'reference.sql');
  // The seed builder emits exactly one SQL statement per line.
  const seed = existsSync(seedPath)
    ? readFileSync(seedPath, 'utf8').split('\n').filter((line) => line.trim().length > 0)
    : [];
  return {
    test: {
      setupFiles: ['./test/setup.ts'],
      poolOptions: {
        workers: {
          singleWorker: true,
          wrangler: { configPath: './wrangler.jsonc' },
          miniflare: {
            bindings: {
              TEST_MIGRATIONS: migrations,
              TEST_SEED: seed,
              DEV_AUTH: '1',
              SESSION_SECRET: 'test-session-secret-at-least-32-bytes-long',
            },
          },
        },
      },
    },
  };
});
