import { VOLUME_WINDOW_MS } from './params';
import type { FatigueEvent } from './types';

/** Spec §7.2: fractional hard sets per muscle for events in (now − 7d, now]. */
export function weeklyHardSets(events: FatigueEvent[], now: number): Map<string, number> {
  const out = new Map<string, number>();
  for (const e of events) {
    if (e.hardSets === 0 || e.at > now || e.at <= now - VOLUME_WINDOW_MS) continue;
    out.set(e.muscleId, (out.get(e.muscleId) ?? 0) + e.hardSets);
  }
  return out;
}
