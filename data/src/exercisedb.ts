/**
 * ExerciseDB v1 (oss.exercisedb.dev) GIF enrichment. Media is free for non-commercial use with attribution
 * (spec §4); it must be replaced or licensed before any commercial release (spec §15).
 */

import type { Media } from './media';

export interface ExerciseDbItem {
  exerciseId: string;
  name: string;
  gifUrl: string;
  bodyParts: string[];
  equipments: string[];
  targetMuscles: string[];
  secondaryMuscles: string[];
}

export interface OurExercise { id: string; name: string; aliases: string[]; equipment: string[] }

export interface ExerciseDbMatch {
  exercisedb_id: string;
  name: string;
  gif_url: string;
  /** Dice overlap of the core name tokens (equipment words removed). */
  score: number;
  /** Set when the pairing came from the review file rather than the automatic rule. */
  manual?: true;
}
export type ExerciseDbMatches = Record<string, ExerciseDbMatch>;

/** data/curated/exercisedb-review.json: hand decisions layered over the automatic rule. */
export interface ExerciseDbReview {
  /** Our exercise id → ExerciseDB ids that were reviewed and found wrong. */
  rejected?: Record<string, string[]>;
  /** Our exercise id → the ExerciseDB id to use, when the rule misses a correct pairing. */
  manual?: Record<string, string>;
}

export const EXERCISEDB_CREDIT = 'ExerciseDB';
export const EXERCISEDB_LICENSE = 'non-commercial';

const STOPWORDS = new Set(['the', 'a', 'an', 'with', 'on', 'of', 'and', 'to', 'medium', 'grip', 'version']);
const SYNONYMS: Record<string, string> = {
  db: 'dumbbell', bb: 'barbell', kb: 'kettlebell', ez: 'ezbar', single: 'one', alternating: 'alternate',
};
/** Words that only name the equipment; equipment is compared separately (ourLoad / theirLoad). */
const EQUIPMENT_WORDS = new Set(['barbell', 'dumbbell', 'kettlebell', 'cable', 'band', 'resistance', 'ezbar', 'machine']);
/** Words whose presence on one side only does not change the movement ("barbell full squat" is the back squat). */
const NEUTRAL_WORDS = new Set(['full', 'flat', 'basic', 'standard', 'regular', 'classic', 'normal', 'exercise', 'movement', 'v', '1', '2', '3', 'male', 'female']);

export function nameTokens(name: string): string[] {
  const text = name
    .toLowerCase()
    .replace(/\b(pull|push|chin|sit|step)[\s-]?ups?\b/g, '$1 up')
    .replace(/\bez[\s-]?bar(bell)?\b/g, 'ezbar')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
  const out = new Set<string>();
  for (const raw of text.split(' ')) {
    if (!raw) continue;
    let token = SYNONYMS[raw] ?? raw;
    if (token.length > 3 && token.endsWith('s') && !token.endsWith('ss')) token = token.slice(0, -1);
    if (!STOPWORDS.has(token)) out.add(token);
  }
  return [...out].sort();
}

/** The name tokens that describe the movement, without equipment words. */
export function coreTokens(name: string): string[] {
  return nameTokens(name).filter((t) => !EQUIPMENT_WORDS.has(t));
}

export function dice(a: readonly string[], b: readonly string[]): number {
  if (a.length === 0 || b.length === 0) return 0;
  const setB = new Set(b);
  let inter = 0;
  for (const t of new Set(a)) if (setB.has(t)) inter++;
  return (2 * inter) / (new Set(a).size + setB.size);
}

/**
 * Our equipment that loads the movement. Benches, bars, parallettes, boxes, straps and the like are props: they hold
 * the body or a bar, and the load is whatever else is listed (a landmine post holds a barbell, so the barbell is the load).
 * A trap bar, sled, band or weight is the load itself.
 */
const PROPS = new Set([
  'bench', 'pull_up_bar', 'dip_bars', 'parallettes', 'other',
  'box', 'suspension_trainer', 'squat_rack', 'back_extension_bench', 'ghd', 'landmine',
]);
export function ourLoad(equipment: readonly string[]): Set<string> {
  return new Set(equipment.filter((q) => !PROPS.has(q)));
}

/** ExerciseDB equipment → our vocabulary. Unlisted values (assisted, weighted, suspension trainer…) stay as-is. */
const THEIR_EQUIPMENT: Record<string, string | null> = {
  bodyweight: null,
  barbell: 'barbell', 'olympic barbell': 'barbell', 'trap bar': 'trap_bar',
  'EZ bar': 'ez_bar',
  dumbbell: 'dumbbell',
  kettlebell: 'kettlebell',
  cable: 'cable', rope: 'cable',
  'resistance band': 'bands',
  'leverage machine': 'machine', 'smith machine': 'machine', 'sled machine': 'machine',
  'stability ball': 'exercise_ball', 'bosu ball': 'exercise_ball',
  'medicine ball': 'medicine_ball',
  roller: 'foam_roller',
};
export function theirLoad(equipments: readonly string[]): Set<string> {
  const out = new Set<string>();
  for (const q of equipments) {
    const mapped = q in THEIR_EQUIPMENT ? THEIR_EQUIPMENT[q] : q;
    if (mapped) out.add(mapped);
  }
  return out;
}

const sameSet = (a: Set<string>, b: Set<string>) => a.size === b.size && [...a].every((x) => b.has(x));

/** Same movement: the core names share a word and differ only by neutral words. */
function sameMovement(a: readonly string[], b: readonly string[]): boolean {
  const setA = new Set(a), setB = new Set(b);
  if (![...setA].some((t) => setB.has(t))) return false;
  return [...setA].every((t) => setB.has(t) || NEUTRAL_WORDS.has(t)) && [...setB].every((t) => setA.has(t) || NEUTRAL_WORDS.has(t));
}

const round2 = (n: number) => Math.round(n * 100) / 100;

/**
 * Precision over recall: an ExerciseDB item matches one of our exercises only when, for our name or an alias, the
 * core names are the same movement (no differing word except neutral ones) and the loading equipment is identical.
 * Ties go to the highest core overlap, then the highest full-name overlap, then the lowest ExerciseDB id. The review file can reject or force pairings.
 */
export function matchExerciseDb(
  ours: readonly OurExercise[],
  theirs: readonly ExerciseDbItem[],
  review: ExerciseDbReview = {},
): ExerciseDbMatches {
  const byId = new Map(theirs.map((t) => [t.exerciseId, t]));
  const prepared = theirs.map((t) => ({ item: t, core: coreTokens(t.name), full: nameTokens(t.name), load: theirLoad(t.equipments) }));
  const result: ExerciseDbMatches = {};
  for (const ex of ours) {
    const names = [ex.name, ...ex.aliases].map(coreTokens);
    const scoreOf = (core: readonly string[]) => Math.max(...names.map((n) => dice(n, core)));
    const forced = review.manual?.[ex.id];
    if (forced !== undefined) {
      const item = byId.get(forced);
      if (!item) throw new Error(`exercisedb-review.json: manual pairing ${ex.id} → ${forced} names an unknown ExerciseDB id`);
      result[ex.id] = { exercisedb_id: item.exerciseId, name: item.name, gif_url: item.gifUrl, score: round2(scoreOf(coreTokens(item.name))), manual: true };
      continue;
    }
    const rejected = new Set(review.rejected?.[ex.id] ?? []);
    const load = ourLoad(ex.equipment);
    const fullNames = [ex.name, ...ex.aliases].map(nameTokens);
    let best: { item: ExerciseDbItem; score: number; full: number } | null = null;
    for (const t of prepared) {
      if (rejected.has(t.item.exerciseId) || !sameSet(load, t.load)) continue;
      if (!names.some((n) => sameMovement(n, t.core))) continue;
      const score = scoreOf(t.core);
      // Tie-break on the full names, so "barbell bent over row" beats ExerciseDB's oddly named "Machine Bent Over Row".
      const full = Math.max(...fullNames.map((n) => dice(n, t.full)));
      const better = !best || score > best.score || (score === best.score && (full > best.full || (full === best.full && t.item.exerciseId < best.item.exerciseId)));
      if (better) best = { item: t.item, score, full };
    }
    if (best) result[ex.id] = { exercisedb_id: best.item.exerciseId, name: best.item.name, gif_url: best.item.gifUrl, score: round2(best.score) };
  }
  return result;
}

export function applyExerciseDbMedia<T extends { id: string; media: Media[] }>(
  exercises: readonly T[],
  matches: ExerciseDbMatches,
): T[] {
  return exercises.map((e) => {
    const m = matches[e.id];
    if (!m || e.media.some((x) => x.url === m.gif_url)) return e;
    return {
      ...e,
      media: [...e.media, { kind: 'gif', source: 'edb_gif', url: m.gif_url, credit: EXERCISEDB_CREDIT, license: EXERCISEDB_LICENSE }],
    };
  });
}
