import type { EngineSkillStep } from './types';

const bySort = (a: EngineSkillStep, b: EngineSkillStep) => a.sort - b.sort;

export function firstStepId(steps: EngineSkillStep[]): string | null {
  return [...steps].sort(bySort)[0]?.id ?? null;
}

/** Steps of this skill that directly require `stepId`, lowest sort first. */
export function successors(steps: EngineSkillStep[], stepId: string): EngineSkillStep[] {
  return steps.filter((s) => s.requires.includes(stepId)).sort(bySort);
}

/** In-skill prerequisites of `stepId`, lowest sort first. */
export function predecessors(steps: EngineSkillStep[], stepId: string): EngineSkillStep[] {
  const byId = new Map(steps.map((s) => [s.id, s]));
  const step = byId.get(stepId);
  if (!step) return [];
  return step.requires
    .map((id) => byId.get(id))
    .filter((s): s is EngineSkillStep => s !== undefined)
    .sort(bySort);
}

export function nextStepId(steps: EngineSkillStep[], currentId: string | null): string | null {
  if (currentId === null || !steps.some((s) => s.id === currentId)) return firstStepId(steps);
  return successors(steps, currentId)[0]?.id ?? null;
}

export function previousStepId(steps: EngineSkillStep[], currentId: string | null): string | null {
  if (currentId === null) return null;
  return predecessors(steps, currentId).at(-1)?.id ?? null;
}

/** Forward edges from `fromId` to `toId`; 0 when equal, null when unreachable. */
export function stepDistance(steps: EngineSkillStep[], fromId: string, toId: string): number | null {
  if (fromId === toId) return 0;
  const seen = new Set([fromId]);
  let frontier = [fromId];
  for (let d = 1; frontier.length > 0; d++) {
    const next: string[] = [];
    for (const id of frontier) {
      for (const s of successors(steps, id)) {
        if (s.id === toId) return d;
        if (!seen.has(s.id)) {
          seen.add(s.id);
          next.push(s.id);
        }
      }
    }
    frontier = next;
  }
  return null;
}

export function ancestorIds(steps: EngineSkillStep[], stepId: string): Set<string> {
  const byId = new Map(steps.map((s) => [s.id, s]));
  const out = new Set<string>();
  const stack = [...(byId.get(stepId)?.requires ?? [])];
  while (stack.length > 0) {
    const id = stack.pop() as string;
    const step = byId.get(id);
    if (!step || out.has(id)) continue;
    out.add(id);
    stack.push(...step.requires);
  }
  return out;
}

/** Forward step changes whose later entry falls in (from, to]. Unknown step ids are skipped. */
export function advancesBetween(
  history: { stepId: string; at: number }[],
  steps: EngineSkillStep[],
  from: number,
  to: number,
): number {
  const sortOf = new Map(steps.map((s) => [s.id, s.sort]));
  const ordered = [...history].sort((a, b) => a.at - b.at);
  let count = 0;
  for (let i = 1; i < ordered.length; i++) {
    const before = ordered[i - 1]!;
    const entry = ordered[i]!;
    const prev = sortOf.get(before.stepId);
    const cur = sortOf.get(entry.stepId);
    if (prev === undefined || cur === undefined) continue;
    if (cur > prev && entry.at > from && entry.at <= to) count++;
  }
  return count;
}
