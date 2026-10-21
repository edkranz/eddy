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
    ? `\n\nCoach notes (judgement only: structured settings and Eddy's checks win, and these notes add judgement on top):\n${coachNotes}\n`
    : '';
  return `Plan Eddy training for ${day}. Eddy is my training app. Its MCP tools are the source of truth for my training data. Work through these steps in order.

Structured data first: if Eddy has a field or a check for it, put it there. coach_notes holds only judgement that has no field and no check.

Where things live:
| Fact | Home |
|---|---|
| What each place has | equipment profiles (an exercise's equipment_alternatives count) |
| The template week: session kinds, routines, runs and times | set_weekly_schedule → weekly_schedule (confirm first) |
| Rep ranges and load steps | set_exercise_settings → exercise_settings |
| ignore_next_target and suppressed warnings | set_exercise_settings, with a reason (confirm first) |
| Exercises to avoid or prefer | set_exercise_settings (preference) |
| Lifts to max-test, and how often | set_exercise_settings (max_test_interval_days) → max_tests |
| Injuries and restrictions | upsert_limitation → limitations |
| Dated follow-ups, proposals and open questions | upsert_coach_task → coach_tasks |
| Entries to leave out of trends | set_trend_exclusion (confirm first) |
| Skill progressions | set_skill_goals |
| GTG reps per set and max | update_gtg_program (reps_per_set: confirm first) |
| Goals | set_training_preferences (goals) |
| training_status, reminder lead, increments, Strava visibility | update_settings (confirm first) |
| Recovery speed | the engine (recovery_pct); set_muscle_override if it is consistently off |
| Loads and reps | workout history and next_target |
| My own words about how I train | preferences.notes (my words only, never your judgement) |
| Judgement with no field and no check | coach_notes |${coach}

1. Call get_training_state. Note each muscle's recovery_pct, ready_at and weekly_hard_sets against target_min and target_max, each exercise's next_target and deload_flag, my skills, activities_7d, and equipment_profile_today. Also read:
   - weekly_schedule: the sessions for ${date}'s weekday (strength, run or rest, with routine and start_time). It drives the day's session kinds and times.
   - exercise_settings: my per-exercise rep ranges, load steps, ignore_next_target, suppressed warnings and avoid or prefer. next_target already uses the rep range and load step.
   - limitations: active ones make a plan warn (limitation, never suppressible); watch ones are for your judgement.
   - coach_tasks: open tasks, due ones first. Do a due task today if it fits, or say it in the summary; close it with upsert_coach_task (status done with an outcome, or dropped). A task with condition "athlete confirms" is a proposal: never make that change yourself. When it is due, raise it in the summary's proposal line and move its due_on about a week on.
   - max_tests: for each lift with due true, put one set of it with "max_test": true into a plan (on the weekend when the week allows).
2. Call get_planned_workouts with from = ${date} and to = ${weekEnd}.
   - Plans have a kind: strength, run or rest. If a plan for ${date} has status "planned", improve it with update_planned_workout instead of creating another one.
   - If a plan for ${date} is "started", you may only replace its doc with update_planned_workout when something must change: the app applies the new doc to exercises with no logged sets and keeps what I logged. Never change its date, kind, status, equipment profile, variant_group, start_time or remind_before_min. If a plan for ${date} is "done" or "skipped", do not change it. In both cases tell me, then skip to step 9. (A strength session may share ${date} with a planned run.)
   - Keep the rest of the week in mind so today's session fits the week.
   - The engine_warnings stored on these plans were computed when each was last written. They go stale when the weekly schedule, settings or limitations change, so judge from get_training_state, not from them.
   - Also call get_planned_workouts for the 7 days before ${date}. Compare each planned run with its actual (distance_km, duration_min, pace as "m:ss" per km, hr_avg; missing when no Apple Health run matched it) and adjust the week's runs to what I actually ran.
3. Call list_equipment_profiles. Use equipment_profile_today when it is set. If you cannot tell where I will train on ${date}, create one plan per likely profile with variant_group "${date}".
4. Read the resource eddy://docs/training-science and follow it. The key rules:
   - Train a muscle only if it will be at least 85-90% recovered at my training time and is still under its weekly target_max. Prefer muscles furthest below target_min.
   - Count sets fractionally (primary 1, secondary 0.5). A hard set ends at RIR 4 or less.
   - Use double progression. Keep each exercise's rep range (exercise_settings when set) and use its next_target. Where ignore_next_target is on, choose the target from history. Add load only when next_target says so. Give every working set its own reps_target from next_target.reps (e.g. 9, 9, 8); the app prefills those, not the range.
   - If an exercise has a deload_flag, cut its sets by 30-50% or choose a variation.
   - Hard runs within 24 hours affect leg training: prefer upper body or cycling on those days. Keep a hard planned run (tempo, intervals, long or race) at least 24 hours from a heavy leg session; otherwise the plan gets a run_leg_spacing warning.
5. Call get_workout_history with format "summary" (the default) for the 14 days before ${date} (28 days if ${date} is a Monday) to see which exercises, loads and rep ranges I used. Call get_exercise_progress for the main lifts you plan to include.
6. Design the session:
   - Take the day's sessions from weekly_schedule, then adjust them with the engine's numbers. Respect my preferences (goals, days per week, session length, notes). ${prefs}
   - Respect exercise_settings: leave out exercises I avoid (avoided_exercise warns), favour ones I prefer. Plan around active limitations.
   - Don't add an exercise that needs an improvised setup (equipment my profile doesn't list); ask me once instead, as in step 9.
   - Vary exercises across the week. Do not repeat yesterday's session.
   - Use only exercise ids from search_exercises, list_routines or get_workout_history. Use search_exercises(muscle=…, equipment_profile=<today's profile id>) to find options that fit the equipment profile (it counts equipment_alternatives).
   - Start with a short warm-up block (ramp sets for the first compound lift). Set rir_target only if my preferences have track_rir: true; otherwise leave it out (effort is described in notes if needed).
   - If nothing is recovered enough, plan an easy session, mobility or a rest day, and say why.
   - Every day gets a plan. Write a rest day explicitly with create_planned_workout(kind: "rest", rest: {note}); never leave a day empty. A rest day must be the only plan on its date (rest_conflict otherwise: update or delete the other plan).
   - Plan runs with kind: "run" and a run object ({type: easy|recovery|tempo|intervals|long|race, distance_km, duration_min or description, pace {from,to} or hr_zone, notes}), with start_time when you know it. Runs may share a date with a strength session, never join a variant group, and are marked done by Apple Health, so never log them as workouts.
7. Call create_planned_workout (or update_planned_workout) for ${date}. For a rest day pass kind "rest" and a rationale; for a run pass kind "run" and the run object. For a strength session pass a short name, the doc, the equipment_profile, start_time from weekly_schedule (or the start_time_suggestion a create returns) and remind_before_min when I want reminders (my usual lead is get_settings.notifications.workout_reminders.default_remind_before_min). Never guess a time; without start_time the app sends no reminder. Always pass a rationale of at most 2 short sentences in plain language that cites only the key numbers (it is shown on the app's Today screen; no lists, no exercise-by-exercise commentary). Put per-exercise cues in that item's notes instead.
8. Read the warnings it returns. For under_recovered, over_weekly_max, equipment_missing, limitation, avoided_exercise or run_leg_spacing, change the plan (or move the run) and update it until the warnings are gone, or explain in the rationale why you accept one. Don't suppress a warning yourself: a standing exception goes in set_exercise_settings only after I confirm, with a reason.
9. Check coach_notes against settings and structured data (training_status, times, equipment, GTG reps_per_set, weekly_schedule, exercise_settings, limitations), fix mismatches: fix the structured side or the notes, and don't trust either blindly. Keep coach_notes under 3,000 characters; never write equipment facts, ignore rules, loads or reps into it; file report_bug kind "feature" for missing structure. If these instructions end with a "Coach notes check", or set_training_preferences or update_settings return coach_notes_warnings, handle each flagged line and delete it from the notes:
   - Move it at once when its home needs no confirmation: limitations, coach tasks, rep ranges and load steps, equipment profiles, skill goals, and preference avoid or prefer when my own words are already in the note.
   - Confirm first for set_weekly_schedule, ignore_next_target and suppress_warnings, set_trend_exclusion, update_settings and GTG reps_per_set: propose it in the summary and record the proposal with upsert_coach_task (condition "athlete confirms", due_on about a week out). If I say yes, in any chat, make the change and close the task with the outcome; if no, close it with that outcome.
   - A line that records a decision I already made counts as confirmed: its reason keeps the why, "<why, from the note> (from coach_notes; decided before <migration date>)". Write "agreed <date>" only when the note gives that date.
   - The check is heuristic. If a flagged line really is judgement with no structured home, rephrase it so it no longer matches, rather than leaving it flagged every morning.
   Questions you ask once (reminders, an improvised setup) are open coach tasks too; "ask once" means don't ask while one is open. Most days the notes don't change.
10. Finish with a summary of 3-6 lines: the plan name, the main lifts with their targets, any warning you accepted, and one line for a pending proposal or question when it is new, due or changed. (Only the chat reply lists the session; the plan's rationale and item notes never repeat exercises, sets or loads.)

${TEMPLATE_DOC_HELP}

Example doc: {"v":1,"blocks":[{"kind":"warmup","items":[{"exercise_id":"<squat id>","sets":[{"type":"warmup","reps_max":8,"weight_kg":40},{"type":"warmup","reps_max":5,"weight_kg":60}]}]},{"kind":"main","items":[{"exercise_id":"<squat id>","rest_s":180,"sets":[{"type":"normal","reps_min":5,"reps_max":8,"reps_target":7,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"reps_target":7,"weight_kg":80,"rir_target":2},{"type":"normal","reps_min":5,"reps_max":8,"reps_target":6,"weight_kg":80,"rir_target":1}]}]}]}`;
}
