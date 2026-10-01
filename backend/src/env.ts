export interface Env {
  DB: D1Database;
  MEDIA: R2Bucket;
  SESSION_SECRET: string;
  APPLE_BUNDLE_ID: string;
  /** "1" only in .dev.vars and tests. Never set in production. */
  DEV_AUTH?: string;
}

export type AppEnv = { Bindings: Env; Variables: { userId: string } };
