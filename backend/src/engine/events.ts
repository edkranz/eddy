import { setEvents } from './set-events';
import type { EngineInput, FatigueEvent } from './types';

/** Every fatigue source. M6 appends activityEvents(input); M8 appends gtgEvents(input). */
export function allEvents(input: EngineInput): FatigueEvent[] {
  return [...setEvents(input)];
}
