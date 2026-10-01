import type { Env } from '../src/env';

declare module 'cloudflare:test' {
  interface ProvidedEnv extends Env {
    DEV_AUTH: string;
    /** vitest.config.ts always binds a local bucket (production may not have R2 yet). */
    MEDIA: R2Bucket;
    TEST_MIGRATIONS: import('cloudflare:test').D1Migration[];
    TEST_SEED: string[];
  }
}
