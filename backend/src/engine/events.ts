import { activityEvents } from './cardio';
import { setEvents } from './set-events';
import type { EngineInput, FatigueEvent } from './types';

/** Every fatigue source in time order. This is the one place that combines sources (M6 activities; M8 appends gtgEvents). */
export function allEvents(input: EngineInput): FatigueEvent[] {
  return [...setEvents(input), ...activityEvents(input)].sort((a, b) => a.at - b.at);
}
