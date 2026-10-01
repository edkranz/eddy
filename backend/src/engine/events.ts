import { activityEvents } from './cardio';
import { gtgEvents } from './gtg';
import { setEvents } from './set-events';
import type { EngineInput, FatigueEvent } from './types';

/** Every fatigue source in time order. This is the one place that combines sources (M6 activities, M8 GTG sets). */
export function allEvents(input: EngineInput): FatigueEvent[] {
  return [...setEvents(input), ...gtgEvents(input), ...activityEvents(input)].sort((a, b) => a.at - b.at);
}
