import { rankByName } from '../lib/fuzzy';

/** "Did you mean" skill ids: M1's trigram ranking over the id (dashes as spaces) and the name. */
export function suggestIds(query: string, items: { id: string; name: string }[], limit = 3): string[] {
  return rankByName(query, items, (i) => [i.id.replace(/-/g, ' '), i.name], limit).map((r) => r.item.id);
}
