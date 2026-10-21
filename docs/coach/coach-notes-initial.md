# Coach notes: Ed

> An example of lean coach notes. Structured data first: if Eddy has a field or a check for it, put it there. coach_notes holds only judgement that has no field and no check.
> Where the rest now lives:
> - the template week and session times: the weekly schedule (set_weekly_schedule);
> - what the gym and the park have: the equipment profiles;
> - rep ranges, load steps and the pull-up next_target exception, with its reason: exercise settings (set_exercise_settings);
> - when to retest the lat pulldown: a coach task (upsert_coach_task);
> - the one session logged per dumbbell: excluded from trends (set_trend_exclusion);
> - loads and reps: workout history and next_target.

## Athlete
- Beginner at strength training. Recovers noticeably slower than a trained lifter.
- Goal since 2026-09-04: hypertrophy and physique, not just maintenance.
- Consistency is the limiting factor, not program design. Bias every call toward keeping him training.

## Policies
- The park session is protected on purpose: adherence is the constraint, so never quietly turn it into a third gym day.
- After missed days, restart at the park session. It is the one he is most likely to do.
- Prefers free weights to machines. Lateral raises are optional; he likes them.
- Effort: stop 1-2 reps short of failure on every set except the last of each exercise. Never programme to failure across the board.
- Park progressions, in order: push-ups, then feet-elevated push-ups; inverted rows, then feet elevated; split squats, then rear-foot-elevated, then weighted.

## Pull-ups
- Max singles are retired: at 1-3 reps they cost days of recovery for little gain.
- Submaximal volume only, never to failure. Progress by adding a set before adding reps.
- He also does them at work. On days he did, they are his pulling volume, so don't chase the lat pulldown.
- Pulling recovers in 48 h. Don't bring back the old 72 h pull spacing or the adjacent-day bar-work rule.

## Logging quirks
- Dumbbell weights are the total of both dumbbells, as Hevy suggests, and he wants to keep it that way. Prescribe the total.
- Cable, machine and barbell entries were always logged correctly.

## Style
- He wants honest tracking aimed at real signal, not bookkeeping.
- Acknowledge only real progress: a load increase, a topped rep range, a genuine run PR, a skill step.
