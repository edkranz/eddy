import { loadsForExercise } from '../shared/available-loads';
import { athleteNoteIsNew, SUPPRESSIBLE_CODES } from '../shared/exercise-settings';
import { type DeloadReason, type ExerciseNext, type MuscleState, type TrainingState } from '../shared/training-state';
import {
  e1rmStalled, e1rmTrend, noDeloadIn8Weeks, recoveryNotRebounding, rirDrift, sessionBestE1rm, sessionPerformance,
} from './deload';
import { activitiesSummary7d } from './cardio';
import { allEvents } from './events';
import { gtgState } from './gtg';
import { maxTestsState } from './max-tests';
import { ENGINE_PARAMS_VERSION } from './params';
import { nextTarget } from './progression';
import { readyAt, recoveryAt } from './recovery';
import { exerciseSessions } from './sessions';
import { setEvents } from './set-events';
import { evaluateSkills, toSkillSummary } from './skills';
import { withStretchMinutes } from './stretch';
import type { EngineInput } from './types';
import { weeklyHardSets } from './volume';
import { proteinSummary } from './protein';
import { isoWeekday, localDateOf } from '../lib/zoned';

const round1 = (v: number) => Math.round(v * 10) / 10;
const round2 = (v: number) => Math.round(v * 100) / 100;
const iso = (ms: number) => new Date(ms).toISOString();
const PROGRESSION_CATEGORIES = new Set(['strength', 'calisthenics']);

export function computeTrainingState(input: EngineInput): TrainingState {
  const { now, trainingStatus: status } = input;
  const events = allEvents(input);
  const volume = weeklyHardSets(events, now);

  const muscles: MuscleState[] = input.muscles.map((m) => {
    const ready = readyAt(events, m, now, status);
    return {
      id: m.id,
      recovery_pct: round1(recoveryAt(events, m, now, status)),
      ready_at: ready === null ? null : iso(ready),
      weekly_hard_sets: round2(volume.get(m.id) ?? 0),
      target_min: m.weeklyMin,
      target_max: m.weeklyMax,
    };
  });

  const notRebounding = new Set(
    input.muscles
      .filter((m) => recoveryNotRebounding(events, input.sets, input.exercises, m, status, now))
      .map((m) => m.id),
  );
  // Rule 4 reads workout volume only: hard GTG sets count toward weekly volume, but GTG sets are loaded for 22 days,
  // not the 8 weeks this rule compares, so they would inflate only the recent blocks. Activities add no hard sets.
  const noDeload = noDeloadIn8Weeks(setEvents(input), now);

  // #41 - Exclude from trends: an excluded entry still counted for volume and recovery above, and the athlete did
  // it, so it lists the exercise and moves last_performed_at; it must not move e1RM, the deload checks or
  // next_target, so those read the sessions built without it.
  const trendSets = input.sets.filter((s) => !s.excludeFromTrends);
  const exerciseIds = [...new Set(input.sets.map((s) => s.exerciseId))];
  const exercisesNext: ExerciseNext[] = [];
  // #42 - Available loads: next_target rounds to the loads of the profile the athlete trains with today.
  const todayProfileId = equipmentProfileToday(input)?.id;
  const todayLoads = input.equipmentProfiles?.find((p) => p.id === todayProfileId)?.availableLoads;
  for (const id of exerciseIds) {
    const ex = input.exercises.get(id);
    if (!ex || !PROGRESSION_CATEGORIES.has(ex.category)) continue;
    const latest = exerciseSessions(input.sets, id, now).at(-1);
    if (!latest) continue;
    const sessions = exerciseSessions(trendSets, id, now);
    const bests = sessions.map((s) => sessionBestE1rm(s, ex, input.bodyweightKg));
    const settings = input.exerciseSettings?.get(id);
    const reasons: DeloadReason[] = [];
    // With every session excluded there is nothing to judge a deload by.
    if (sessions.length > 0) {
      if (e1rmStalled(sessions.map((s) => sessionPerformance(s, ex, input.bodyweightKg)))) reasons.push('e1rm_stall');
      if (rirDrift(sessions)) reasons.push('rir_drift');
      if (ex.muscles.some((m) => m.role === 'primary' && notRebounding.has(m.muscleId))) {
        reasons.push('recovery_not_rebounding');
      }
      if (noDeload) reasons.push('no_deload_8w');
    }
    // #38 - Per-exercise rules: reasons the athlete switched off drop out, and are listed with the reason they gave.
    const off = new Set<string>(settings?.suppressWarnings.filter((c) => (SUPPRESSIBLE_CODES as readonly string[]).includes(c)) ?? []);
    const shown = reasons.filter((r) => !off.has(r));
    // The write path always requires a reason, so '' only appears for rows written before that rule.
    const suppressed = reasons.filter((r) => off.has(r)).map((code) => ({ code, reason: settings?.reason ?? '' }));
    const entry: ExerciseNext = {
      exercise_id: id,
      last_performed_at: iso(latest.lastAt),
      e1rm_trend: e1rmTrend(bests),
      next_target: nextTarget(
        ex, sessions, input.templateTargets.get(id), input.plateInventory, settings,
        loadsForExercise(todayLoads, id, ex.equipment),
      ),
    };
    if (settings?.ignoreNextTarget && settings.reason) entry.next_target_note = settings.reason;
    if (settings?.athleteNote) entry.athlete_note = { text: settings.athleteNote, at: settings.athleteNoteAt ?? null, new: athleteNoteIsNew(settings) };
    if (shown.length > 0) entry.deload_flag = { reasons: shown };
    if (suppressed.length > 0) entry.suppressed = suppressed;
    exercisesNext.push(entry);
  }
  exercisesNext.sort((a, b) =>
    b.last_performed_at.localeCompare(a.last_performed_at) || a.exercise_id.localeCompare(b.exercise_id));

  return {
    as_of: iso(now),
    params_version: ENGINE_PARAMS_VERSION,
    muscles: withStretchMinutes(muscles, input),
    exercises_next: exercisesNext,
    skills: evaluateSkills(input).map(toSkillSummary),
    activities_7d: activitiesSummary7d(input),
    protein: proteinSummary(input),
    gtg: gtgState(input, events),
    equipment_profile_today: profileToday(input),
    max_tests: maxTestsState(input.exerciseSettings ?? new Map(), input.sets, now, {
      timezone: input.timezone, exercises: input.exercises, bodyweightKg: input.bodyweightKg,
    }),
  };
}

/**
 * The profile picked for today (user_settings.today_profile) when its date is today in the user's zone and the profile
 * still exists; otherwise the first profile (in display order) whose default_weekdays include today's ISO weekday.
 */
export function equipmentProfileToday(
  input: Pick<EngineInput, 'now' | 'timezone' | 'equipmentProfiles' | 'todayProfile'>,
): { id: string; source: 'picked' | 'weekday' } | null {
  const today = localDateOf(input.now, input.timezone);
  const picked = input.todayProfile;
  if (picked && picked.date === today && input.equipmentProfiles?.some((p) => p.id === picked.profileId)) {
    return { id: picked.profileId, source: 'picked' };
  }
  const weekday = isoWeekday(today);
  const byWeekday = input.equipmentProfiles?.find((p) => p.defaultWeekdays.includes(weekday));
  return byWeekday ? { id: byWeekday.id, source: 'weekday' } : null;
}

function profileToday(input: EngineInput): string | null {
  return equipmentProfileToday(input)?.id ?? null;
}
