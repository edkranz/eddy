/**
 * Exercise search: one normalisation + ranking algorithm shared by `search_exercises` and the iOS library/swap search
 * (Swift port: ios/Eddy/Features/Library/ExerciseSearch.swift). Both are checked against the same fixture,
 * data/test-fixtures/exercise-search.json. Change them together.
 *
 * Lexical only, on purpose: names are short and the vocabulary is small, so normalisation, a synonym table and typo
 * tolerance find what people type. Semantic (embedding) search would add a model and latency for no gain here.
 */

/** "pushups" / "chin-ups" → two tokens before singularising. */
const COMPOUND = /^(push|pull|chin|sit|step)(ups?)$/;

const IRREGULAR: Record<string, string> = { calves: 'calf' };

/** Abbreviations → canonical tokens (applied after singularising; outputs are already canonical). */
const SYNONYMS: Record<string, string[]> = {
  db: ['dumbbell'],
  bb: ['barbell'],
  kb: ['kettlebell'],
  bw: ['bodyweight'],
  rdl: ['romanian', 'deadlift'],
  sldl: ['stiff', 'legged', 'deadlift'],
  ohp: ['overhead', 'press'],
  hspu: ['handstand', 'push', 'up'],
  bss: ['bulgarian', 'split', 'squat'],
  ghr: ['glute', 'ham', 'raise'],
  '1': ['one'],
  single: ['one'],
};

/** Two-token spellings → one canonical form, so "lat pull down" == "lat pulldown". */
const PHRASES: [string, string, string[]][] = [
  ['pull', 'down', ['pulldown']],
  ['push', 'down', ['pushdown']],
  ['pull', 'over', ['pullover']],
  ['skull', 'crusher', ['skullcrusher']],
  ['t', 'bar', ['tbar']],
  ['dead', 'lift', ['deadlift']],
  ['kettle', 'bell', ['kettlebell']],
  ['dumb', 'bell', ['dumbbell']],
  ['bar', 'bell', ['barbell']],
  ['hyper', 'extension', ['hyperextension']],
  ['lat', 'raise', ['lateral', 'raise']],
];

/** Simple English plurals: presses → press, flyes/flies → fly, lunges → lunge, ups → up. */
export function singularize(w: string): string {
  const irregular = IRREGULAR[w];
  if (irregular) return irregular;
  if (w.length < 3) return w;
  if (w.length > 4 && w.endsWith('ies')) return `${w.slice(0, -3)}y`;
  if (/(ss|sh|ch|x|z|y)es$/.test(w)) return w.slice(0, -2);
  if (/(ss|us|is)$/.test(w)) return w;
  if (w.endsWith('s')) return w.slice(0, -1);
  return w;
}

/** Canonical tokens: lowercase, no diacritics or punctuation, compounds split, singular, synonyms expanded. */
export function searchTokens(input: string): string[] {
  const folded = input.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/['’`]/g, '');
  const raw = folded.split(/[^a-z0-9]+/).filter(Boolean);
  const split = raw.flatMap((t) => {
    const m = COMPOUND.exec(t);
    return m ? [m[1]!, m[2]!] : [t];
  });
  const words = split.map(singularize).flatMap((w) => SYNONYMS[w] ?? [w]);
  const out: string[] = [];
  for (let i = 0; i < words.length; i++) {
    const phrase = PHRASES.find(([a, b]) => words[i] === a && words[i + 1] === b);
    if (phrase) {
      out.push(...phrase[2]);
      i++;
    } else out.push(words[i]!);
  }
  return out;
}

export function normalizeSearchText(input: string): string {
  return searchTokens(input).join(' ');
}

/** Optimal string alignment distance (Levenshtein plus adjacent transpositions). */
export function editDistance(a: string, b: string): number {
  const d: number[][] = Array.from({ length: a.length + 1 }, (_, i) => Array.from({ length: b.length + 1 }, (_, j) => (i === 0 ? j : j === 0 ? i : 0)));
  for (let i = 1; i <= a.length; i++) {
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      let v = Math.min(d[i - 1]![j]! + 1, d[i]![j - 1]! + 1, d[i - 1]![j - 1]! + cost);
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) v = Math.min(v, d[i - 2]![j - 2]! + 1);
      d[i]![j] = v;
    }
  }
  return d[a.length]![b.length]!;
}

/** Typos allowed for a query of this length: none up to 3 characters, 1 up to 6, then 2. */
function tolerance(length: number): number {
  return length <= 3 ? 0 : length <= 6 ? 1 : 2;
}

function fuzzyToken(q: string, w: string): boolean {
  if (w.startsWith(q)) return true;
  const tol = tolerance(q.length);
  if (tol === 0) return false;
  if (Math.abs(w.length - q.length) <= tol && editDistance(q, w) <= tol) return true;
  // A typo in a word that is still being typed: "romai" → "romanian".
  return q.length >= 4 && w.length > q.length && editDistance(q, w.slice(0, q.length)) <= 1;
}

interface Text { tokens: string[]; text: string; compact: string }

function prepare(label: string): Text {
  const tokens = searchTokens(label);
  const text = tokens.join(' ');
  return { tokens, text, compact: tokens.join('') };
}

/** 0 exact, 1 starts with the query, 2 every query word is a word, 3 every query word starts a word, 4 fuzzy. */
function labelTier(q: Text, n: Text): number | null {
  if (n.text === q.text || n.compact === q.compact) return 0;
  if (n.text.startsWith(q.text) || n.compact.startsWith(q.compact)) return 1;
  if (q.tokens.every((t) => n.tokens.includes(t))) return 2;
  if (q.tokens.every((t) => n.tokens.some((w) => w.startsWith(t)))) return 3;
  if (q.tokens.every((t) => n.tokens.some((w) => fuzzyToken(t, w)))) return 4;
  const tol = tolerance(q.compact.length);
  if (Math.abs(n.compact.length - q.compact.length) <= tol && editDistance(q.compact, n.compact) <= tol) return 4;
  return null;
}

export interface Rankable {
  id: string;
  name: string;
  aliases: readonly string[];
  level?: string | null;
}

export interface RankOptions {
  /** exercise_id → times the user logged it. Logged exercises move up one tier (never to exact) and lead their tier. */
  history?: ReadonlyMap<string, number>;
  /** Exercise ids the athlete prefers (#39 - Exercise preferences): they lead their tier, ahead of the history count. */
  preferred?: ReadonlySet<string>;
}

export interface RankedExercise<T> {
  item: T;
  /** 0 exact name, id or alias · 1 name starts with the query · 2 whole words · 3 word prefixes · 4 fuzzy · 5 alias only. */
  tier: number;
}

const LEVEL_RANK: Record<string, number> = { beginner: 0, intermediate: 1, expert: 2 };

/**
 * Matching exercises, best first. Order: tier; within an exact match the name before an alias; then preferred
 * exercises (#39 - Exercise preferences); then times logged,
 * fewer name words, easier level (free-exercise-db beginner ≈ common), shorter name, name, id.
 */
export function rankExercises<T extends Rankable>(query: string, items: Iterable<T>, options: RankOptions = {}): RankedExercise<T>[] {
  const q = prepare(query);
  if (q.tokens.length === 0) return [];
  const history = options.history;
  const preferred = options.preferred;
  const scored: { item: T; tier: number; sub: number; pref: number; used: number; words: number; level: number; length: number; text: string }[] = [];
  for (const item of items) {
    const name = prepare(item.name);
    let tier: number | null = null;
    let sub = 0;
    const nameTier = labelTier(q, name);
    if (nameTier !== null) tier = nameTier;
    if (tier !== 0 && prepare(item.id.replace(/-/g, ' ')).text === q.text) tier = 0;
    if (tier !== 0) {
      let aliasTier: number | null = null;
      for (const alias of item.aliases) {
        const t = labelTier(q, prepare(alias));
        if (t !== null && (aliasTier === null || t < aliasTier)) aliasTier = t;
      }
      if (aliasTier === 0) {
        tier = 0;
        sub = 1;
      } else if (aliasTier !== null && tier === null) {
        tier = 5;
        sub = aliasTier;
      }
    }
    if (tier === null) continue;
    const used = history?.get(item.id) ?? 0;
    if (used > 0 && tier > 1) tier -= 1;
    scored.push({
      item, tier, sub, pref: preferred?.has(item.id) ? 0 : 1, used, words: name.tokens.length, level: LEVEL_RANK[item.level ?? ''] ?? 1, length: name.text.length, text: name.text,
    });
  }
  const cmp = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);
  scored.sort(
    (a, b) =>
      a.tier - b.tier || a.sub - b.sub || a.pref - b.pref || b.used - a.used || a.words - b.words || a.level - b.level || a.length - b.length ||
      cmp(a.text, b.text) || cmp(a.item.id, b.item.id),
  );
  return scored.map(({ item, tier }) => ({ item, tier }));
}
