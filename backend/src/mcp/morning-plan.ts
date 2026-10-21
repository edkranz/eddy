import { TEMPLATE_DOC_HELP } from './doc-help';

/** The planning logic, kept in one place on the server. Used by the morning_plan prompt and get_planning_instructions. */
export function buildMorningPlanPrompt(
  date: string, weekEnd: string, isToday: boolean, preferences: Record<string, unknown> = {},
): string {
  const day = isToday ? `today, ${date}` : date;
  const { coach_notes: coachNotes, ...rest } = preferences;
  const prefs = Object.keys(rest).length > 0
    ? `My saved preferences: ${JSON.stringify(rest)}`
    : 'I have not saved any preferences yet. If I tell you some, store them with set_training_preferences.';
  const coach = typeof coachNotes === 'string' && coachNotes.trim()
    ? `\n\nCoach notes (my standing decisions; they override the generic rules below):\n${coachNotes}\n`
    : '';
  return `Plan Eddy training for ${day}. Eddy is my training app. Its MCP tools are the source of truth for my training data. Work through these steps in order.${coach}

1. Call get_training_state. Note each muscle's recovery_pct, ready_at and weekly_hard_sets against target_min and target_max, each exercise's next_target and deload_flag, my skills, activities_7d, and equipment_profile_today.
2. Call get_planned_workouts with from = ${date} and to = ${weekEnd}.
   - Plans have a kind: strength, run or rest. If a plan for ${date} has status "planned", improve it with update_planned_workout instead of creating another one.
   - If a plan for ${date} is "started", "done" or "skipped", do not change it. Tell me, then stop. (A strength session may share ${date} with a planned run.)
   - Keep the rest of the week in mind so today's session fits the week.
   - Also call get_planned_workouts for the 7 days before ${date}. Compare each planned run with its actual (distance_km, duration_min, pace as "m:ss" per km, hr_avg; missing when no Apple Health run matched it) and adjust the week's runs to what I actually ran.
3. Call list_equipment_profiles. Use equipment_profile_today when it is set. If you cannot tell where I will train on ${date}, create one plan per likely profile with variant_group "${date}".
4. Read the resource eddy://docs/training-science and follow it. The key rules:
   - Train a muscle only if it will be at least 85-90% recovered at my training time and is still under its weekly target_max. Prefer muscles furthest below target_min.
   - Count sets fractionally (primary 1, secondary 0.5). A hard set ends at RIR 4 or less.
   - Use double progression. Keep each exercise's rep range and use its next_target. Add load only when next_target says so. Give every working set its own reps_target from next_target.reps (e.g. 9, 9, 8); the app prefills those, not the range.
   - If an exercise has a deload_flag, cut its sets by 30-50% or choose a variation.
   - Hard runs within 24 hours affect leg training: prefer upper body or cycling on those days. Keep a hard planned run (tempo, intervals, long or race) at least 24 hours from a heavy leg session; otherwise the plan gets a run_leg_spacing warning.
5. Call get_workout_history for the 14 days before ${date} (28 days if ${date} is a Monday) to see which exercises, loads and rep ranges I used. Call get_exercise_progress for the main lifts you plan to include.
6. Design the session:
   - Respect my preferences (goals, days per week, session length, notes). ${prefs}
   - Vary exercises across the week. Do not repeat yesterday's session.
   - Use only exercise ids from search_exercises, list_routines or get_workout_history. Use search_exercises(muscle=…, equipment=…) to find options that fit the equipment profile.
   - Start with a short warm-up block (ramp sets for the first compound lift). Set rir_target only if my preferences have track_rir: true; otherwise leave it out (effort is described in notes if needed).
   - If nothing is recovered enough, plan an easy session, mobility or a rest day, and say why.
   - Every day gets a plan. Write a rest day explicitly with create_planned_workout(kind: "rest", rest: {note}); never leave a day empty. A rest day must be the only plan on its date (rest_conflict otherwise: update or delete the other plan).
   - Plan runs with kind: "run" and a run object ({type: easy|recovery|tempo|intervals|long|race, distance_km, duration_min or description, pace {from,to} or hr_zone, notes}), with start_time when you know it. Runs may share a date with a strength session, never join a variant group, and are marked done by Apple Health, so never log them as workouts.
7. Call create_planned_workout (or update_planned_workout) for ${date}. For a rest day pass kind "rest" and a rationale; for a run pass kind "run" and the run object. For a strength session pass a short name, the doc, the equipment_profile, start_time and remind_before_min when the coach notes or preferences give them (never guess a time; without start_time the app sends no reminder), and a rationale of at most 2 short sentences in plain language that cites only the key numbers (it is shown on the app's Today screen; no lists, no exercise-by-exercise commentary). Put per-exercise cues in that item's notes instead.
8. Read the warnings it returns. For under_recovered, over_weekly_max, equipment_missing or run_leg_spacing, change the plan (or move the run) and update it until the warnings are gone, or explain in the rationale why you accept one.
9. Finish with a summary of 3-6 lines: the plan name, the main lifts with their targets, and any warning you accepted. (Only the chat reply lists the session; the plan's rationale and item notes never repeat exercises, sets or loads.)

${TEMPLATE_DOC_HELP}

Example doc: {"v":1,"blocks":[{"kind":"warmup","items":[{"exercise_id":"<squat id>","sets":[{"type":"warmup","reps_max":8,"weight_kg":40},{"type":"warmup","reps_max":5,"weight_kg":60}]}]},{"kind":"main","items":[{"exercise_id":"<squat id>","rest_s":180,"sets":[{"type":"normal","reps_min":5,"reps_max":8,"reps_target":7,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"reps_target":7,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"reps_target":6,"weight_kg":80,"rir_target":1}]}]}]}`;
}
