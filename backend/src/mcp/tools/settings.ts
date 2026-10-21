import type { McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';
import { getSettings, UpdateSettingsInput, updateSettings } from '../../settings/service';
import type { ToolContext } from '../context';
import { run } from '../result';

export function registerSettingsTools(server: McpServer, ctx: ToolContext): void {
  server.registerTool(
    'get_settings',
    {
      title: 'Get settings',
      description:
        "The user's Eddy settings: units, timezone, sex, birth_year, training_status, preferred_training_time, hr_rest, hr_max, protein_g_per_kg, " +
        'bar_kg, dumbbell_increment_kg (per dumbbell; dumbbell weights are logged as the total of both), cable_increment_kg and machine_increment_kg (the stack steps next loads round to; null = 2.5), plates (per side), bands, default_rest_s, preferences (strava_auto_upload, and strava_visibility per kind: strength, mobility, max_test, gtg, each feed, hidden or off, a missing kind is feed), today_profile (the profile picked for a date), equipment_profile_today ' +
        '({ id, name, source: picked|weekday } or null), and notifications (the app\'s notification settings with defaults applied: master switch, workout_reminders, plan_ready, live_workout, gtg including the GTG hold before timed sessions and its timings, max_tests.weekend_reminder: the Saturday 09:00 reminder when a max test is due, default on) with notifications_note. ' +
        'weekly_schedule is the coach\'s template week (set it with set_weekly_schedule). ' +
        'preferred_training_time is only the last fallback time for recovery checks of plans without a start_time (the weekly schedule\'s time for that weekday comes first); no notification uses it.',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    },
    async () => run(() => getSettings(ctx.db, ctx.userId, ctx.now())),
  );

  server.registerTool(
    'update_settings',
    {
      title: 'Update settings',
      description:
        'Changes Eddy settings; only the fields you pass change and the app picks them up on its next sync. timezone must be an IANA name; ' +
        'protein_g_per_kg is 1.2-2.2; dumbbell_increment_kg is kg per dumbbell (above 0, at most 10); cable_increment_kg and machine_increment_kg are the stack steps in kg (above 0, at most 20; null resets to 2.5); hr_rest 30-120 and hr_max 100-230 bpm (hr_rest below hr_max); plates and bands replace their lists; ' +
        'preferences merge (null removes a key); strava_visibility sets what is sent to Strava per kind of upload, {"strength":"feed","mobility":"feed","max_test":"feed","gtg":"feed"} (max_test: a workout whose every working set is a max test; mobility: an all-stretch workout) with each value feed (shown, the default), hidden (uploaded, then hidden from followers\' home feeds) or off (not uploaded), and replaces the whole object, so pass every kind you want kept; who can see an activity still follows the athlete\'s Strava privacy setting; strava_auto_upload false stops all uploads; notifications is a partial patch deep-merged into the current notification settings (a null leaf resets it to the default; ' +
        'e.g. {"gtg":{"pause_lead_h":3}}; {"max_tests":{"weekend_reminder":false}} turns off the Saturday max-test reminder). A preferences.coach_notes you pass must be a string of at most 3000 characters (null removes it) and the result carries coach_notes_warnings for lines that belong in a structured field. Confirm changes with the user before making them, notifications especially. Change today\'s equipment profile with set_today_equipment_profile.',
      inputSchema: UpdateSettingsInput,
      annotations: { idempotentHint: true },
    },
    async (args) => run(() => updateSettings(ctx.db, ctx.userId, args, ctx.now())),
  );
}
