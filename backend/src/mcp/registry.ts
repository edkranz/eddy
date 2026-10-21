import type { McpRegistrar } from './context';
import { registerDocsAndPrompts } from './docs';
import { registerBodyTools } from './tools/body';
import { registerBugReportTools } from './tools/bug-reports';
import { registerCoachTools } from './tools/coach';
import { registerCustomExerciseTools } from './tools/custom-exercises';
import { registerActivityEditTools } from './tools/activity-edits';
import { registerActivityTools } from './tools/activities';
import { registerEquipmentTools } from './tools/equipment';
import { registerExerciseSettingsTools } from './tools/exercise-settings';
import { registerExerciseTools } from './tools/exercises';
import { registerFoodTools } from './tools/food';
import { registerGtgTools } from './tools/gtg';
import { registerHistoryTools } from './tools/history';
import { registerMuscleTools } from './tools/muscles';
import { registerPlanTools } from './tools/plans';
import { registerPreferenceTools } from './tools/preferences';
import { registerProfileTools } from './tools/profiles';
import { registerProteinTools } from './tools/protein';
import { registerRoutineTools } from './tools/routines';
import { registerSettingsTools } from './tools/settings';
import { registerSkillLoggingTools } from './tools/skill-logging';
import { registerSkillsTools } from './tools/skills';
import { registerTrainingTools } from './tools/training';
import { registerWorkoutTools } from './tools/workouts';

/**
 * Every tool, resource and prompt group on the Eddy MCP server.
 * Later milestones add a file under mcp/tools/ and append its registrar here.
 */
export const MCP_REGISTRARS: McpRegistrar[] = [
  registerTrainingTools,
  registerExerciseTools,
  registerHistoryTools,
  registerProfileTools,
  registerPreferenceTools,
  registerRoutineTools,
  registerPlanTools,
  registerSkillsTools,
  registerActivityTools,
  registerGtgTools,
  registerProteinTools,
  registerWorkoutTools,
  registerSettingsTools,
  registerEquipmentTools,
  registerBodyTools,
  registerFoodTools,
  registerSkillLoggingTools,
  registerMuscleTools,
  registerExerciseSettingsTools,
  registerCoachTools,
  registerCustomExerciseTools,
  registerActivityEditTools,
  registerBugReportTools,
  registerDocsAndPrompts,
];
