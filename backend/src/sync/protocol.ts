import { z } from 'zod';

export const MAX_PUSH = 500;
/**
 * Rows per pull page; clients page while `has_more`. Kept small because Workers Free allows 10 ms of CPU per request
 * (docs/cloudflare-free-tier.md) and a reinstalled app pulls the whole account from cursor 0.
 */
export const MAX_PULL = 250;

export const SyncChange = z.object({ table: z.string().min(1), row: z.record(z.string(), z.unknown()) });
export const SyncRequest = z.object({
  cursor: z.number().int().min(0),
  changes: z.array(SyncChange).max(MAX_PUSH),
  /**
   * The client's sync contract version (iOS SyncEngine.contractVersion). Absent = 3, the last version before clients
   * sent it. From 4 the pull includes run and rest plans (rest days and planned runs §3.1). 5 changes nothing on the
   * server: the app bumps it to re-pull once, for `gtg_programs.max_test_interval_days` (open-issues batch §6).
   */
  contract: z.number().int().min(0).optional(),
});
export const Rejection = z.object({ table: z.string(), id: z.string(), reason: z.string() });
export const SyncResponse = z.object({
  cursor: z.number().int().min(0),
  has_more: z.boolean(),
  changes: z.array(SyncChange),
  rejected: z.array(Rejection),
});

export type SyncChange = z.infer<typeof SyncChange>;
export type SyncRequest = z.infer<typeof SyncRequest>;
export type Rejection = z.infer<typeof Rejection>;
export type SyncResponse = z.infer<typeof SyncResponse>;
