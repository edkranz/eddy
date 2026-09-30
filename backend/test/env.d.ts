import type { Env } from '../src/env';

declare module 'cloudflare:test' {
  interface ProvidedEnv extends Env {
    DEV_AUTH: string;
    TEST_MIGRATIONS: import('cloudflare:test').D1Migration[];
    TEST_SEED: string[];
  }
}
