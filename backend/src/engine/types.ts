// Engine contracts (00-contracts.md §7). Pure types: no I/O, no runtime code.
// SetType and TrackingType are M2's (engine/e1rm.ts), re-exported so the engine has one vocabulary.
import type { AvailableLoads } from '../shared/available-loads';
import type { ExerciseSettings } from '../shared/exercise-settings';
import type { Criterion } from '../shared/skills';
import type { SetType, TrackingType } from './e1rm';

export type { SetType, TrackingType };
export type TrainingStatus = 'trained' | 'untrained';
export type MuscleRole = 'primary' | 'secondary';
export type ExerciseCategory = 'strength' | 'calisthenics' | 'stretch' | 'mobility' | 'cardio';

/** One canonical muscle's parameters after user overrides. `tauH` is the BASE τ; the
 *  training-status multiplier is applied inside recoveryAt via effectiveTauH. */
export interface MuscleParams { id: string; tauH: number; capacityC: number; weeklyMin: number; weeklyMax: number }

/** A user_muscle_overrides row. null = "use the reference value". */
export interface MuscleOverride {
  muscleId: string; tauH: number | null; capacityC: number | null; weeklyMin: number | null; weeklyMax: number | null;
}

export interface FatigueEvent {
  at: number;        // epoch ms
  muscleId: string;
  poolA: number;     // decays with the muscle's τ
  poolB: number;     // damage pool, decays with τ = 60h
  hardSets: number;  // fractional hard sets, for weekly volume
}

export interface EngineExercise {
  id: string;
  name: string;
  category: ExerciseCategory;
  mechanic: 'compound' | 'isolation' | null;
  equipment: string[];
  /** Other equipment sets that also work; `[]` inside means bodyweight. */
  equipmentAlternatives: string[][];
  trackingType: TrackingType;
  bwFactor: number | null;
  eccentricHeavy: boolean;
  straightArm: boolean;
  muscles: { muscleId: string; role: MuscleRole }[];
}

export interface EngineSet {
  id: string;
  workoutId: string;
  workoutStartedAt: number; // epoch ms
  exerciseId: string;
  at: number;               // completed_at, or the workout's started_at when completed_at is null
  sort: number;             // order inside the workout (exercise sort * 1000 + set sort)
  type: SetType;
  side: 'left' | 'right' | null;
  weightKg: number | null;
  addedKg: number | null;
  assistKg: number | null;
  reps: number | null;
  holdS: number | null;
  durationS: number | null;
  distanceM: number | null;
  rir: number | null;
  rirEstimated: boolean;
  isMaxTest: boolean;
  /** The entry is left out of e1RM, deload checks and next targets (workout_exercises.exclude_from_trends). Recovery and volume still count it. */
  excludeFromTrends?: boolean;
}

/** Targets read from the most recent routine (M3) or plan (M4) that contained the exercise. */
/** holdSMax: the plan's hold_s_max, the time a loaded hold builds to before its load steps up (absent = the default cap). */
export interface TemplateTarget {
  repsMin: number | null; repsMax: number | null; holdS: number | null; holdSMax?: number; rirTarget: number | null;
}

/** user_settings.bar_kg, user_settings.plates (per-side counts) and user_settings.dumbbell_increment_kg (the step
 *  between the user's dumbbells, per dumbbell; default DEFAULT_DUMBBELL_INCREMENT_KG). cableIncrementKg and
 *  machineIncrementKg are the steps of the user's cable and machine stacks (absent = 2.5). */
export interface PlateInventory {
  barKg: number; plates: { kg: number; count: number }[]; dumbbellIncrementKg?: number;
  cableIncrementKg?: number; machineIncrementKg?: number;
}

// ---- M8 grease the groove ----
export interface EngineGtgSet {
  id: string;
  at: number;               // epoch ms
  programId: string;
  exerciseId: string;
  reps: number;
  status: 'done' | 'skipped';
}

export interface EngineGtgProgram {
  id: string;
  exerciseId: string;
  repsPerSet: number;
  windowStart: string;      // 'HH:MM' local
  windowEnd: string;        // 'HH:MM' local
  intervalMin: number;
  weekdays: number[];       // ISO 1 = Monday … 7 = Sunday
  active: boolean;
  /** Notifications §9.4: epoch ms a manual pause ends (prompts before it are skipped); null or absent = not paused. */
  pausedUntil?: number | null;
  /** Notifications §9.8: 'rest' (default when absent) or 'fit_window'; see engine/gtg-schedule.ts. */
  scheduleMode?: 'rest' | 'fit_window';
  /** fit_window's minimum spacing in minutes (default 30 when absent). */
  minSpacingMin?: number;
  /** gtg_programs.current_max: the latest max test in reps (absent or null = none). Feeds the GTG RIR estimate. */
  currentMax?: number | null;
  /** gtg_programs.max_tested_at as epoch ms; null with a current_max reads as the oldest possible test. */
  maxTestedAt?: number | null;
  /** gtg_programs.max_test_interval_days: days between max tests (default 14 when absent). */
  maxTestIntervalDays?: number | null;
}

export interface EnginePlannedSession {
  id: string;
  at: number;               // epoch ms of the planned start (date + start_time, else preferred_training_time)
  mainExerciseIds: string[];
  /** Plan validation: the time and where it came from ("18:00 (weekly schedule)"), named in the warning ("at the session at 18:00 (weekly schedule)"). */
  when?: string;
}

// ---- Placeholders filled by later milestones (M9). ----
export type ActivityType = 'run' | 'walk' | 'cycle' | 'swim' | 'yoga' | 'flexibility' | 'other';
export type ActivityIntensity = 'light' | 'moderate' | 'hard';

/** One HealthKit workout (table `activities`, M6). Times are epoch ms; null means "not recorded". */
export interface EngineActivity {
  id: string;
  type: ActivityType;
  startedAt: number;
  endedAt: number;
  distanceM: number | null;
  hrAvg: number | null;
  hrMax: number | null;
  ascentM: number | null;
  descentM: number | null;
  intensityOverride: ActivityIntensity | null;
}

// ---- M5 skill trees ----
export interface EngineSkillStep {
  id: string;
  skillId: string;
  sort: number;
  exerciseId: string | null;
  name: string;
  criterion: Criterion;
  /** Step ids this step requires; may include steps of other skills. */
  requires: string[];
}

export interface EngineSkill {
  id: string;
  name: string;
  kind: 'strength' | 'flexibility';
  straightArm: boolean;
  description: string;
  steps: EngineSkillStep[];
}

export interface EngineSkillGoal {
  id: string;
  skill: EngineSkill;
  currentStepId: string | null;
  active: boolean;
  startedAt: number;
  updatedAt: number;
  stepHistory: { stepId: string; at: number }[];
}

export interface EngineSkillMeasurement {
  id: string;
  skillId: string;
  stepId: string | null;
  metric: string;
  value: number;
  unit: string;
  at: number;
}

/** The fields of a logged set that skill scoring reads. */
export type SkillSet = Pick<
  EngineSet,
  'workoutId' | 'exerciseId' | 'at' | 'type' | 'side' | 'reps' | 'holdS' | 'durationS' | 'weightKg' | 'addedKg' | 'rir'
>;

export interface EngineInput {
  now: number;
  timezone: string;
  trainingStatus: TrainingStatus;
  muscles: MuscleParams[];
  exercises: Map<string, EngineExercise>;
  sets: EngineSet[];
  gtgSets: EngineGtgSet[];
  activities: EngineActivity[];
  bodyweightKg: number | null;
  hrRest: number | null;
  hrMax: number | null;
  sex: 'male' | 'female' | null;
  proteinGPerKg: number;
  foodLogs: { at: number; proteinG: number }[];
  skillGoals: EngineSkillGoal[];
  skillMeasurements: EngineSkillMeasurement[];
  // M3 additions to the §7 contract (documented deviation):
  templateTargets: Map<string, TemplateTarget>;
  plateInventory: PlateInventory;
  /** The athlete's per-exercise settings by exercise id (rep range, load step, ignore_next_target). Absent = none. */
  exerciseSettings?: Map<string, ExerciseSettings>;
  /** M7: muscles targeted by the user's active flexibility skill goals (filled by engine/load.ts). */
  flexibilityGoalMuscles?: string[];
  // M8 (optional so earlier milestones' fixtures still compile)
  gtgPrograms?: EngineGtgProgram[];
  plannedSessions?: EnginePlannedSession[];
  /** Live equipment profiles in display order (sort, name); `equipment_profile_today` is the first one defaulting to today. */
  equipmentProfiles?: { id: string; defaultWeekdays: number[]; availableLoads?: AvailableLoads }[];
  /** v1.1: user_settings.today_profile, the profile the user (or Claude) picked for a local date. */
  todayProfile?: { date: string; profileId: string } | null;
}
