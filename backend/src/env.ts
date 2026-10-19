import type { OAuthHelpers } from '@cloudflare/workers-oauth-provider';

export interface Env {
  DB: D1Database;
  /** R2 `eddy-media`. Optional: R2 is not enabled on the account yet, and photo routes answer 503 without it. */
  MEDIA?: R2Bucket;
  SESSION_SECRET: string;
  APPLE_BUNDLE_ID: string;
  /** Public origin of this Worker, no trailing slash: https://api.eddy.au (prod) or http://localhost:8787 (dev). */
  PUBLIC_BASE_URL: string;
  OAUTH_KV: KVNamespace;
  /** Nightly recovery snapshots, one message per user (src/cron/snapshots.ts; #1 - Cloudflare free tier). */
  SNAPSHOT_QUEUE: Queue<import('./cron/snapshots').SnapshotMessage>;
  /** Injected by OAuthProvider before our handlers run; not a wrangler binding. */
  OAUTH_PROVIDER: OAuthHelpers;
  APPLE_SERVICES_ID: string;
  /** Web Sign in with Apple client-secret material (secrets). Absent locally and until the owner sets them. */
  APPLE_TEAM_ID?: string;
  APPLE_KEY_ID?: string;
  APPLE_PRIVATE_KEY?: string;
  /** api.data.gov key for USDA FoodData Central (M9, secret). Unset → DEMO_KEY (very low rate limit). */
  USDA_API_KEY?: string;
  /** Strava gateway origin (wrangler var): https://strava.eddy.au. */
  STRAVA_GATEWAY_URL?: string;
  /** The gateway's `sgw_…` client key for Eddy (secret). Unset → Strava is "unavailable" and nothing is uploaded. */
  STRAVA_GATEWAY_KEY?: string;
  /** The repo bug reports become issues in (wrangler var), "owner/name": edkranz/eddy. */
  GITHUB_ISSUES_REPO?: string;
  /**
   * Fine-grained GitHub token with Issues read and write on GITHUB_ISSUES_REPO only (secret). Unset → bug reports are
   * stored as "queued" and the cron posts them once it is set.
   */
  GITHUB_ISSUES_TOKEN?: string;
  /** "1" only in .dev.vars and tests. Never set in production. */
  DEV_AUTH?: string;
}

export type AppEnv = { Bindings: Env; Variables: { userId: string } };
