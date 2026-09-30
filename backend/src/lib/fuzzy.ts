/**
 * Name normalisation + pg_trgm-style trigram similarity, used for Hevy name matching and
 * "did you mean" suggestions.
 */
export function normalizeName(input: string): string {
  let s = input.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '');
  // Hevy puts equipment in parentheses: "Bench Press (Barbell)" → "barbell bench press".
  const qualifiers: string[] = [];
  s = s.replace(/\(([^)]*)\)/g, (_m, q: string) => {
    qualifiers.push(q);
    return ' ';
  });
  s = [...qualifiers, s].join(' ');
  s = s.replace(/[^a-z0-9]+/g, ' ').trim();
  s = s
    .replace(/\b(pull|push|chin|sit) ?ups?\b/g, '$1 up')
    .replace(/\bdb\b/g, 'dumbbell')
    .replace(/\bbb\b/g, 'barbell')
    .replace(/\bez\b/g, 'ez');
  // Crude singular: drop a trailing "s" on longer words ("curls" → "curl", "triceps" → "tricep").
  return s
    .split(/\s+/)
    .map((w) => (w.length > 3 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w))
    .join(' ');
}

export function trigrams(normalized: string): Set<string> {
  const out = new Set<string>();
  for (const word of normalized.split(' ').filter(Boolean)) {
    const padded = `  ${word} `;
    for (let i = 0; i + 3 <= padded.length; i++) out.add(padded.slice(i, i + 3));
  }
  return out;
}

/** Jaccard similarity of the two names' trigram sets, 0..1. Inputs are raw names. */
export function similarity(a: string, b: string): number {
  const ta = trigrams(normalizeName(a));
  const tb = trigrams(normalizeName(b));
  if (ta.size === 0 && tb.size === 0) return 1;
  let inter = 0;
  for (const t of ta) if (tb.has(t)) inter++;
  return inter / (ta.size + tb.size - inter);
}

export interface Ranked<T> {
  item: T;
  score: number;
}

/** Best `limit` items by the highest similarity of any of their names, score desc then first name asc. */
export function rankByName<T>(query: string, items: readonly T[], names: (t: T) => string[], limit: number): Ranked<T>[] {
  const q = trigrams(normalizeName(query));
  const scored = items.map((item) => {
    let best = 0;
    for (const n of names(item)) {
      const t = trigrams(normalizeName(n));
      let inter = 0;
      for (const g of q) if (t.has(g)) inter++;
      const s = q.size + t.size - inter === 0 ? 0 : inter / (q.size + t.size - inter);
      if (s > best) best = s;
    }
    return { item, score: best, first: names(item)[0] ?? '' };
  });
  scored.sort((a, b) => b.score - a.score || a.first.localeCompare(b.first));
  return scored.slice(0, limit).map(({ item, score }) => ({ item, score: Math.round(score * 1000) / 1000 }));
}
