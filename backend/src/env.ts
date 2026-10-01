export interface Env {
  DB: D1Database;
  MEDIA: R2Bucket;
  SESSION_SECRET: string;
  APPLE_BUNDLE_ID: string;
  /** Public origin of this Worker, no trailing slash: https://api.eddy.au (prod) or http://localhost:8787 (dev). */
  PUBLIC_BASE_URL: string;
  /** "1" only in .dev.vars and tests. Never set in production. */
  DEV_AUTH?: string;
}

export type AppEnv = { Bindings: Env; Variables: { userId: string } };
