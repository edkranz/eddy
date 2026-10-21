# Coach notes: Ed (a lean sample)

> **Not part of the notes.** This header explains the sample. A migration run copies only the text below the line.
>
> Structured data first: if Eddy has a field or a check for it, put it there. coach_notes holds only judgement that has no field and no check. Where the rest of the old notes now lives:
> - beginner, recovers slower: `training_status` in settings; recovery itself is the engine's (`recovery_pct`, with `set_muscle_override` if it is consistently off);
> - the hypertrophy goal: `preferences.goals` (`set_training_preferences`);
> - the template week and session times: the weekly schedule (`set_weekly_schedule`);
> - what the gym and the park have: the equipment profiles;
> - rep ranges, load steps, and the pull-up `next_target` exception (reason "submaximal volume replaces max singles (from coach_notes; decided before <migration date>)"): exercise settings (`set_exercise_settings`); lateral raises: preference "prefer";
> - push-up and split-squat progressions: skill goals (`set_skill_goals`, the push-up and pistol-shrimp ladders);
> - when to retest the lat pulldown: a coach task (`upsert_coach_task`);
> - the one session logged per dumbbell: excluded from trends (`set_trend_exclusion`); logging dumbbells as the total of both is already how Eddy works;
> - loads and reps: workout history and `next_target`.

---

## Athlete
- Consistency is the limiting factor, not program design. Bias every call toward keeping him training.
- Prefers free weights to machines.

## Policies
- The park session is protected on purpose: adherence is the constraint, so never quietly turn it into a third gym day.
- After missed days, restart at the park session. It is the one he is most likely to do.
- Effort: stop 1-2 reps short of failure on every set except the last of each exercise. Never programme to failure across the board.
- Inverted rows: once the top of the range comes easily, raise the feet.

## Pull-ups
- Max singles are retired: at 1-3 reps they cost days of recovery for little gain.
- Submaximal volume only, never to failure. Progress by adding a set before adding reps.
- He also does them at work. On days he did, they are his pulling volume, so don't chase the lat pulldown.

## Style
- He wants honest tracking aimed at real signal, not bookkeeping.
- Acknowledge only real progress: a load increase, a topped rep range, a genuine run PR, a skill step.
