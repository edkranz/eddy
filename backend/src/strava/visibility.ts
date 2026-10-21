/**
 * Strava visibility per kind (#27 - Strava visibility per type). Settings › Strava syncs
 * `user_settings.preferences.strava_visibility`, an object from kind to visibility; a kind left out (or an unknown
 * value) shows in the feed, as before the setting existed.
 *
 *   - 'feed':   uploaded as is (Strava's own privacy default decides who sees it);
 *   - 'hidden': uploaded, then hidden from followers' home feeds (hide_from_home, Strava's "mute");
 *   - 'off':    not uploaded (the row is skipped, as with auto-upload off).
 *
 * Strava's API cannot make an activity "Only Me": that is the athlete's default privacy in Strava, which Eddy's
 * uploads follow.
 */
export const VISIBILITY_PREF = 'strava_visibility';

/**
 * What goes to Strava: a strength workout, an all-mobility workout (sport type "Workout"), a max test (a workout whose
 * every working set is a max test), or a GTG day.
 */
export type StravaKind = 'strength' | 'mobility' | 'max_test' | 'gtg';
export type StravaVisibility = 'feed' | 'hidden' | 'off';
/** The kinds a workout can be: which one is known once its sets are read (activity.ts). */
export const WORKOUT_KINDS: readonly StravaKind[] = ['strength', 'mobility', 'max_test'];

const VISIBILITIES: readonly string[] = ['feed', 'hidden', 'off'];

/** The visibility the preferences give `kind`: 'feed' unless set to one of the others. */
export function visibilityFor(prefs: Record<string, unknown>, kind: StravaKind): StravaVisibility {
  const map = prefs[VISIBILITY_PREF];
  if (!map || typeof map !== 'object' || Array.isArray(map)) return 'feed';
  const v = (map as Record<string, unknown>)[kind];
  return typeof v === 'string' && VISIBILITIES.includes(v) ? (v as StravaVisibility) : 'feed';
}
