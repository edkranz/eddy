/**
 * ExerciseDB v1 (oss.exercisedb.dev) GIF enrichment. Media is free for non-commercial use with attribution
 * (spec §4); it must be replaced or licensed before any commercial release (spec §15).
 */

export interface ExerciseDbItem {
  exerciseId: string;
  name: string;
  gifUrl: string;
  bodyParts: string[];
  equipments: string[];
  targetMuscles: string[];
  secondaryMuscles: string[];
}

export interface OurExercise { id: string; name: string; aliases: string[] }

export interface MediaEntry { kind: 'image' | 'gif' | 'video'; url: string; credit?: string; license?: string }

export interface ExerciseDbMatch { exercisedb_id: string; name: string; gif_url: string; score: number }
export type ExerciseDbMatches = Record<string, ExerciseDbMatch>;

export const EXERCISEDB_CREDIT = 'ExerciseDB';
export const EXERCISEDB_LICENSE = 'non-commercial';
export const MATCH_THRESHOLD = 0.8;

const STOPWORDS = new Set(['the', 'a', 'an', 'with', 'on', 'of', 'and', 'to', 'medium', 'grip', 'version']);
const SYNONYMS: Record<string, string> = { db: 'dumbbell', bb: 'barbell', kb: 'kettlebell', ez: 'ezbar' };

export function nameTokens(name: string): string[] {
  const text = name
    .toLowerCase()
    .replace(/\b(pull|push|chin|sit|step)[\s-]?ups?\b/g, '$1 up')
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

export function dice(a: readonly string[], b: readonly string[]): number {
  if (a.length === 0 || b.length === 0) return 0;
  const setB = new Set(b);
  let inter = 0;
  for (const t of new Set(a)) if (setB.has(t)) inter++;
  return (2 * inter) / (new Set(a).size + setB.size);
}

export function matchExerciseDb(
  ours: readonly OurExercise[],
  theirs: readonly ExerciseDbItem[],
  threshold = MATCH_THRESHOLD,
): ExerciseDbMatches {
  const theirTokens = theirs.map((t) => ({ item: t, tokens: nameTokens(t.name) }));
  const result: ExerciseDbMatches = {};
  for (const ex of ours) {
    const names = [ex.name, ...ex.aliases].map(nameTokens);
    let best: { item: ExerciseDbItem; score: number } | null = null;
    for (const t of theirTokens) {
      const score = Math.max(...names.map((n) => dice(n, t.tokens)));
      if (
        !best ||
        score > best.score ||
        (score === best.score && t.item.exerciseId < best.item.exerciseId)
      ) {
        best = { item: t.item, score };
      }
    }
    if (best && best.score >= threshold) {
      result[ex.id] = {
        exercisedb_id: best.item.exerciseId,
        name: best.item.name,
        gif_url: best.item.gifUrl,
        score: Math.round(best.score * 100) / 100,
      };
    }
  }
  return result;
}

export function applyExerciseDbMedia<T extends { id: string; media: MediaEntry[] }>(
  exercises: readonly T[],
  matches: ExerciseDbMatches,
): T[] {
  return exercises.map((e) => {
    const m = matches[e.id];
    if (!m || e.media.some((x) => x.url === m.gif_url)) return e;
    return {
      ...e,
      media: [...e.media, { kind: 'gif', url: m.gif_url, credit: EXERCISEDB_CREDIT, license: EXERCISEDB_LICENSE }],
    };
  });
}
