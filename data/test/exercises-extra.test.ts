import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { EQUIPMENT } from '../src/vocab';

interface Extra {
  id: string;
  name: string;
  category: string;
  equipment: string[];
  tracking_type: string;
  bw_factor: number | null;
  eccentric_heavy: boolean;
  straight_arm: boolean;
  muscles: { muscle_id: string; role: string }[];
  instructions: string[];
  aliases: string[];
  media: unknown[];
}

const CANONICAL = new Set([
  'chest', 'front_delts', 'side_delts', 'rear_delts', 'serratus', 'lats', 'upper_back', 'traps', 'lower_back', 'neck',
  'biceps', 'triceps', 'forearms', 'abs', 'obliques', 'hip_flexors', 'glutes', 'quads', 'hamstrings', 'adductors',
  'abductors', 'calves',
]);
const TRACKING = new Set(['weight_reps', 'bodyweight_reps', 'hold', 'reps_per_side', 'hold_per_side', 'duration', 'distance_duration']);
const CATEGORIES = new Set(['strength', 'calisthenics', 'stretch', 'mobility', 'cardio']);

const extra = JSON.parse(readFileSync(new URL('../curated/exercises-extra.json', import.meta.url), 'utf8')) as Extra[];

describe('curated/exercises-extra.json', () => {
  it('has unique slug ids', () => {
    const ids = extra.map((e) => e.id);
    expect(new Set(ids).size).toBe(ids.length);
    for (const id of ids) expect(id).toMatch(/^[a-z0-9]+(?:-[a-z0-9]+)*$/);
  });

  it('has well-formed entries', () => {
    for (const e of extra) {
      expect(CATEGORIES.has(e.category), e.id).toBe(true);
      expect(TRACKING.has(e.tracking_type), e.id).toBe(true);
      // Reconciliation R2: [] means body weight; every entry is in the shared vocabulary.
      expect(Array.isArray(e.equipment), e.id).toBe(true);
      for (const q of e.equipment) expect((EQUIPMENT as readonly string[]).includes(q), `${e.id} ${q}`).toBe(true);
      expect(e.muscles.some((m) => m.role === 'primary'), e.id).toBe(true);
      for (const m of e.muscles) {
        expect(CANONICAL.has(m.muscle_id), `${e.id} ${m.muscle_id}`).toBe(true);
        expect(['primary', 'secondary']).toContain(m.role);
      }
      expect(new Set(e.muscles.map((m) => m.muscle_id)).size, e.id).toBe(e.muscles.length);
      expect(e.instructions.length, e.id).toBeGreaterThan(0);
      expect(typeof e.straight_arm, e.id).toBe('boolean');
      if (e.bw_factor !== null) expect(e.bw_factor > 0 && e.bw_factor <= 1.5, e.id).toBe(true);
    }
  });

  it('contains the M5 skill-step exercises', () => {
    const ids = new Set(extra.map((e) => e.id));
    for (const id of [
      'tuck-planche', 'full-front-lever', 'german-hang', 'l-sit', 'v-sit-170', 'manna', 'freestanding-handstand',
      'wall-hspu-negative', 'strict-bar-muscle-up', 'strict-ring-muscle-up', 'one-arm-pull-up', 'one-arm-push-up',
      'pistol-squat', 'advanced-shrimp-squat', 'dragon-flag', 'nordic-curl', 'human-flag', 'rto-dip',
      'standing-pike-fold', 'front-split-stretch', 'knee-to-wall-ankle-mobilization', 'supine-hamstring-stretch',
    ]) {
      expect(ids.has(id), id).toBe(true);
    }
  });

  it('marks straight-arm only on calisthenics exercises and negatives as eccentric-heavy', () => {
    for (const e of extra) if (e.straight_arm) expect(e.category, e.id).toBe('calisthenics');
    const byId = new Map(extra.map((e) => [e.id, e]));
    for (const id of ['pull-up-negative', 'dip-negative', 'nordic-curl-negative', 'dragon-flag-negative', 'wall-hspu-negative']) {
      expect(byId.get(id)?.eccentric_heavy, id).toBe(true);
    }
    expect(byId.get('tuck-planche')?.straight_arm).toBe(true);
    expect(byId.get('frog-stand')?.straight_arm).toBe(false);
    expect(byId.get('standing-pike-fold')?.bw_factor).toBeNull();
  });
});
