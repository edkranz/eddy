import { COACH_LIMITS } from '../shared/coach';

/** coach_notes on write; stored notes already over it still read, sync and plan. */
export const COACH_NOTES_MAX = COACH_LIMITS.coachNotes;

/** One line of the coach notes that looks like data a structured field already holds. */
export interface CoachNotesWarning {
  /** 1-based line number in the notes. */
  line: number;
  text: string;
  /** Where that kind of thing belongs instead. */
  home: string;
}

/** get_planning_instructions adds a "Coach notes check" from this length, so the coach trims before a write is refused. */
export const COACH_NOTES_CHECK_AT = 2400;
/** The check lists at most this many flagged lines, then "and N more". */
export const COACH_NOTES_CHECK_LINES = 10;

const count = (n: number) => n.toLocaleString('en-US');

/** The error for a write over the cap. It says where each kind of content goes, so the coach can move it out. */
export const coachNotesTooLong = (length: number) =>
  `coach_notes is limited to ${COACH_NOTES_MAX} characters (yours is ${count(length)}). Keep only judgement that has no structured field and no deterministic check. ` +
  `Move the rest out: per-exercise rules (avoid, ignore_next_target, suppress_warnings with a reason, max-test interval, load steps) to set_exercise_settings; ' +
  'the weekly template and session times to set_weekly_schedule; injuries and restrictions to upsert_limitation; dated follow-ups to upsert_coach_task; ' +
  'what each location has to equipment profiles (list_equipment_profiles, update_equipment_profile). Loads and rep history are already in workout history and next_target.`;

const HOME_LOAD = 'workout history and next_target';
const HOME_EXERCISE_SETTINGS = 'set_exercise_settings (with a reason)';
const HOME_SCHEDULE = 'set_weekly_schedule';
const HOME_EQUIPMENT = 'equipment profiles';
const HOME_LIMITATION = 'upsert_limitation';
const HOME_TASK = 'upsert_coach_task';

const LOAD_WITH_REPS = /\d+(\.\d+)?\s?kg\b.*\b\d+\s?[x×]\s?\d+/i;
const SETS_X_REPS = /\d+\s?[x×]\s?\d+/;
const KG = /kg/i;

const RULES: { home: string; test: (line: string) => boolean }[] = [
  { home: HOME_LOAD, test: (l) => LOAD_WITH_REPS.test(l) || (SETS_X_REPS.test(l) && KG.test(l)) },
  { home: HOME_EXERCISE_SETTINGS, test: (l) => /ignore\b.*\b(warning|next_target|equipment_missing|e1rm_stall)/i.test(l) },
  { home: HOME_SCHEDULE, test: (l) => /^\s*[-*]?\s*\**(Mon|Tue|Tues|Wed|Wednes|Thu|Thur|Thurs|Fri|Sat|Satur|Sun)(day)?s?\b[^:]{0,20}:/.test(l) },
  { home: HOME_EQUIPMENT, test: (l) => /\b(gym|park|home)\b.*\b(has no|has a|no )\b/i.test(l) },
  { home: HOME_LIMITATION, test: (l) => /\b(injur|sore|tweak|strain|pain)\w*/i.test(l) },
  { home: HOME_TASK, test: (l) => /\b(retest|re-test|check again|revisit)\b.*\b(\d{1,2} \w{3}|\d{4}-\d{2}-\d{2}|next week)/i.test(l) },
];

const MAX_ECHO = 200;

/**
 * Points at lines of the coach notes that belong in a structured field. It only warns: the notes are free text, so
 * a hit is a hint to move the line, never a reason to reject the write. One entry per line per matching home.
 */
export function lintCoachNotes(text: string): CoachNotesWarning[] {
  const warnings: CoachNotesWarning[] = [];
  text.split(/\r?\n/).forEach((raw, i) => {
    const line = raw.trim();
    if (!line) return;
    const echo = line.length > MAX_ECHO ? `${line.slice(0, MAX_ECHO - 1)}…` : line;
    for (const rule of RULES) if (rule.test(raw)) warnings.push({ line: i + 1, text: echo, home: rule.home });
  });
  return warnings;
}

/**
 * The "Coach notes check" that get_planning_instructions appends to the plan text, or null when there is nothing to
 * say: no flagged line and the notes are under COACH_NOTES_CHECK_AT characters.
 */
export function coachNotesCheck(text: string): string | null {
  const warnings = lintCoachNotes(text);
  if (warnings.length === 0 && text.length < COACH_NOTES_CHECK_AT) return null;
  const over = text.length > COACH_NOTES_MAX ? ' (over the limit: a write is refused until it is shorter)' : '';
  const out = [`## Coach notes check`, `coach_notes is ${count(text.length)} of ${count(COACH_NOTES_MAX)} characters${over}.`];
  if (warnings.length > 0) {
    out.push('These lines look like data Eddy keeps in a structured field. Move each to the tool named, then delete it from coach_notes:');
    for (const w of warnings.slice(0, COACH_NOTES_CHECK_LINES)) {
      const start = w.text.length > 50 ? `${w.text.slice(0, 49)}…` : w.text;
      out.push(`- line ${w.line} → ${w.home}: "${start}"`);
    }
    if (warnings.length > COACH_NOTES_CHECK_LINES) out.push(`and ${warnings.length - COACH_NOTES_CHECK_LINES} more`);
  } else {
    out.push('Shorten it: keep only judgement that has no structured field and no deterministic check.');
  }
  return out.join('\n');
}
