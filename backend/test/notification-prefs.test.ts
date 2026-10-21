import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import {
  applyNotificationPatch, NOTIFICATION_RANGES, NotificationPrefsPatch, resolveNotificationPrefs, validNotificationsColumn,
} from '../src/settings/notifications';
import { applyChanges, pullChanges } from '../src/sync/service';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

// Relative to now: createTestUser stamps its settings row with the current time, and an older push loses last-writer-wins.
const T1 = new Date(Date.now() + 60_000).toISOString();
const T2 = new Date(Date.now() + 120_000).toISOString();

const DEFAULTS = {
  v: 1,
  enabled: true,
  workout_reminders: { enabled: true, default_remind_before_min: 30, snooze_min: 15 },
  plan_ready: { enabled: true },
  live_workout: { live_activity: true, rest_alert: 'sound', time_sensitive: true, rest_alert_lead_s: 0, rest_adjust_s: 15, finished_dismiss_min: 0, personal_records: true },
  gtg: {
    enabled: true, live_activity: true, show_progress: true, pause_before_sessions: true, pause_lead_h: 4, resume_after_h: 2,
    fatigue_hold_all_day: true, notify_pauses: false, snooze_min: 15, horizon_h: 72,
    default_window: { start: '09:00', end: '17:00', interval_min: 60 },
    pause_on_rest_days: false,
  },
  max_tests: { weekend_reminder: true },
};

describe('NotificationPrefs', () => {
  it('fills every default for null, {} and partial objects', () => {
    expect(resolveNotificationPrefs(null)).toEqual(DEFAULTS);
    expect(resolveNotificationPrefs({})).toEqual(DEFAULTS);
    const partial = resolveNotificationPrefs({ gtg: { pause_lead_h: 6, default_window: { start: '08:00' } } });
    expect(partial.gtg).toMatchObject({ pause_lead_h: 6, resume_after_h: 2, default_window: { start: '08:00', end: '17:00', interval_min: 60 } });
  });

  it('keeps unknown keys at every level, so a newer app never loses them through an older writer', () => {
    const out = resolveNotificationPrefs({ future: { x: 1 }, gtg: { new_flag: true } }) as Record<string, unknown>;
    expect(out.future).toEqual({ x: 1 });
    expect((out.gtg as Record<string, unknown>).new_flag).toBe(true);
  });

  it('falls back to the default for an invalid stored leaf instead of failing', () => {
    const out = resolveNotificationPrefs({ enabled: 'yes', gtg: { pause_lead_h: 99, snooze_min: 20, default_window: { start: '18:00', end: '10:00' } } });
    expect(out.enabled).toBe(true);
    expect(out.gtg.pause_lead_h).toBe(4);
    expect(out.gtg.snooze_min).toBe(20);
    // An inconsistent window falls back as a whole.
    expect(out.gtg.default_window).toEqual({ start: '09:00', end: '17:00', interval_min: 60 });
    expect(resolveNotificationPrefs('garbage')).toEqual(DEFAULTS);
  });

  it('validates the synced column: ranges, enums and windows', () => {
    expect(validNotificationsColumn(null)).toBe(true);
    expect(validNotificationsColumn(DEFAULTS)).toBe(true);
    expect(validNotificationsColumn({ unknown_key: 1 })).toBe(true);
    expect(validNotificationsColumn({ gtg: { pause_lead_h: 13 } })).toBe(false);
    expect(validNotificationsColumn({ gtg: { resume_after_h: -1 } })).toBe(false);
    expect(validNotificationsColumn({ live_workout: { rest_alert: 'loud' } })).toBe(false);
    expect(validNotificationsColumn({ gtg: { default_window: { start: '17:00', end: '09:00' } } })).toBe(false);
    expect(validNotificationsColumn([1])).toBe(false);
  });

  it('deep-merges a patch, resets null leaves and reports the field path on a bad value', () => {
    const stored = { gtg: { pause_lead_h: 6, snooze_min: 30, custom: 'kept' }, enabled: false };
    const out = applyNotificationPatch(stored, NotificationPrefsPatch.parse({ gtg: { snooze_min: null, resume_after_h: 3 }, enabled: true }));
    expect(out.gtg).toMatchObject({ pause_lead_h: 6, snooze_min: 15, resume_after_h: 3, custom: 'kept' });
    expect(out.enabled).toBe(true);
    expect(() => applyNotificationPatch({}, { gtg: { default_window: { start: '18:00' } } })).toThrow(/notifications\.gtg\.default_window\.end must be after start/);
  });

  it('applies a patch over an invalid stored leaf it does not touch, resetting that leaf to its default', () => {
    const stored = { gtg: { horizon_h: 500, pause_lead_h: 6, custom: 'kept' }, live_workout: { rest_alert: 'loud' } };
    const out = applyNotificationPatch(stored, NotificationPrefsPatch.parse({ gtg: { snooze_min: 20 } }));
    expect(out.gtg).toMatchObject({ horizon_h: 72, pause_lead_h: 6, snooze_min: 20, custom: 'kept' });
    expect(out.live_workout.rest_alert).toBe('sound');
  });

  it('accepts get_settings.notifications sent back whole (including v) with one change', () => {
    const echoed = { ...structuredClone(DEFAULTS), gtg: { ...DEFAULTS.gtg, pause_lead_h: 3 } };
    const out = applyNotificationPatch(null, NotificationPrefsPatch.parse(echoed));
    expect(out).toEqual({ ...DEFAULTS, gtg: { ...DEFAULTS.gtg, pause_lead_h: 3 } });
    expect(NotificationPrefsPatch.safeParse({ v: 2 }).success).toBe(false);
  });

  it('has live_workout.personal_records, on by default, settable and resettable by a patch', () => {
    expect(resolveNotificationPrefs(null).live_workout.personal_records).toBe(true);
    expect(resolveNotificationPrefs({ live_workout: { personal_records: 'no' } }).live_workout.personal_records).toBe(true);
    const off = applyNotificationPatch(null, NotificationPrefsPatch.parse({ live_workout: { personal_records: false } }));
    expect(off.live_workout).toMatchObject({ personal_records: false, rest_alert: 'sound' });
    const reset = applyNotificationPatch(off, NotificationPrefsPatch.parse({ live_workout: { personal_records: null } }));
    expect(reset.live_workout.personal_records).toBe(true);
    expect(validNotificationsColumn({ live_workout: { personal_records: 1 } })).toBe(false);
  });

  it('has gtg.pause_on_rest_days, off by default, settable, resettable and keeping unknown GTG keys', () => {
    expect(resolveNotificationPrefs(null).gtg.pause_on_rest_days).toBe(false);
    expect(resolveNotificationPrefs({ gtg: { pause_on_rest_days: 'yes' } }).gtg.pause_on_rest_days).toBe(false);
    const on = applyNotificationPatch({ gtg: { future_flag: 1 } }, NotificationPrefsPatch.parse({ gtg: { pause_on_rest_days: true } }));
    expect(on.gtg).toMatchObject({ pause_on_rest_days: true, pause_lead_h: 4, future_flag: 1 });
    const reset = applyNotificationPatch(on, NotificationPrefsPatch.parse({ gtg: { pause_on_rest_days: null } }));
    expect(reset.gtg.pause_on_rest_days).toBe(false);
    expect(validNotificationsColumn({ gtg: { pause_on_rest_days: true } })).toBe(true);
    expect(validNotificationsColumn({ gtg: { pause_on_rest_days: 1 } })).toBe(false);
  });

  it('has max_tests.weekend_reminder, on by default, settable, resettable and keeping unknown keys', () => {
    expect(resolveNotificationPrefs(null).max_tests).toEqual({ weekend_reminder: true });
    expect(resolveNotificationPrefs({ max_tests: { weekend_reminder: 'no' } }).max_tests.weekend_reminder).toBe(true);
    const off = applyNotificationPatch({ max_tests: { future: 1 } }, NotificationPrefsPatch.parse({ max_tests: { weekend_reminder: false } }));
    expect(off.max_tests).toMatchObject({ weekend_reminder: false, future: 1 });
    const reset = applyNotificationPatch(off, NotificationPrefsPatch.parse({ max_tests: { weekend_reminder: null } }));
    expect(reset.max_tests.weekend_reminder).toBe(true);
    expect(validNotificationsColumn({ max_tests: { weekend_reminder: false } })).toBe(true);
    expect(validNotificationsColumn({ max_tests: { weekend_reminder: 1 } })).toBe(false);
    expect(NotificationPrefsPatch.safeParse({ max_tests: { weekend: true } }).success).toBe(false);
  });

  it('rejects unknown patch keys and out-of-range values', () => {
    expect(NotificationPrefsPatch.safeParse({ gtg: { pause_lead: 3 } }).success).toBe(false);
    expect(NotificationPrefsPatch.safeParse({ quiet_hours: {} }).success).toBe(false);
    for (const [key, [min, max]] of Object.entries(NOTIFICATION_RANGES)) {
      const patch = (v: number) => key.split('.').reduceRight<unknown>((acc, k) => ({ [k]: acc }), v);
      expect(NotificationPrefsPatch.safeParse(patch(min)).success, `${key}=${min}`).toBe(true);
      expect(NotificationPrefsPatch.safeParse(patch(max)).success, `${key}=${max}`).toBe(true);
      expect(NotificationPrefsPatch.safeParse(patch(min - 1)).success, `${key}=${min - 1}`).toBe(false);
      expect(NotificationPrefsPatch.safeParse(patch(max + 1)).success, `${key}=${max + 1}`).toBe(false);
    }
  });
});

describe('user_settings.notifications sync', () => {
  it('defaults to NULL, round-trips as JSON and rejects invalid prefs', async () => {
    const { userId } = await createTestUser();
    const initial = await pullChanges(env.DB, userId, 0);
    expect(initial.changes.find((c) => c.table === 'user_settings')?.row.notifications).toBeNull();

    const value = { ...DEFAULTS, gtg: { ...DEFAULTS.gtg, pause_lead_h: 3 } };
    expect(await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T1, notifications: value } }]))
      .toEqual({ applied: 1, rejected: [] });
    const pulled = await pullChanges(env.DB, userId, initial.cursor);
    expect(pulled.changes.find((c) => c.table === 'user_settings')?.row.notifications).toEqual(value);

    const bad = await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T2, notifications: { gtg: { snooze_min: 0 } } } }]);
    expect(bad.rejected).toEqual([{ table: 'user_settings', id: userId, reason: 'invalid_notifications' }]);
  });

  it('is left unchanged by a push that omits it (older app builds)', async () => {
    const { userId } = await createTestUser();
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T1, notifications: { enabled: false } } }]);
    await applyChanges(env.DB, userId, [{ table: 'user_settings', row: { id: userId, updated_at: T2, units: 'imperial' } }]);
    const stored = await env.DB.prepare('SELECT units, notifications FROM user_settings WHERE id = ?').bind(userId)
      .first<{ units: string; notifications: string }>();
    expect(stored!.units).toBe('imperial');
    expect(JSON.parse(stored!.notifications)).toEqual({ enabled: false });
  });
});

describe('get_settings / update_settings notifications', () => {
  async function setup() {
    const u = await createTestUser(env);
    return { ...u, client: await connectDirect(u.userId) };
  }
  type Settings = { notifications: typeof DEFAULTS; notifications_note: string; units: string };

  it('returns the prefs with defaults applied and a delivery note', async () => {
    const { client } = await setup();
    const s = await callJson<Settings>(client, 'get_settings');
    expect(s.notifications).toEqual(DEFAULTS);
    expect(s.notifications_note).toMatch(/iOS permission and Focus/);
  });

  it('deep-merges a patch, keeps other settings and syncs the row', async () => {
    const { client, userId } = await setup();
    const res = await callJson<Settings>(client, 'update_settings', {
      notifications: { gtg: { pause_lead_h: 3, resume_after_h: 1, fatigue_hold_all_day: false }, workout_reminders: { default_remind_before_min: 45 } },
    });
    expect(res.notifications.gtg).toMatchObject({ pause_lead_h: 3, resume_after_h: 1, fatigue_hold_all_day: false, snooze_min: 15 });
    expect(res.notifications.workout_reminders).toEqual({ enabled: true, default_remind_before_min: 45, snooze_min: 15 });
    const again = await callJson<Settings>(client, 'update_settings', { notifications: { gtg: { pause_lead_h: null } }, units: 'imperial' });
    expect(again.notifications.gtg).toMatchObject({ pause_lead_h: 4, resume_after_h: 1 });
    expect(again.units).toBe('imperial');
    const stored = await env.DB.prepare('SELECT notifications FROM user_settings WHERE id = ?').bind(userId).first<{ notifications: string }>();
    expect(JSON.parse(stored!.notifications).gtg.resume_after_h).toBe(1);
  });

  it('accepts a whole notifications object that contains max_tests, and toggles max_tests.weekend_reminder', async () => {
    const { client, userId } = await setup();
    // The app writes max_tests into the column; get_settings returns it and a client sends it back whole.
    await env.DB.prepare('UPDATE user_settings SET notifications = ? WHERE id = ?')
      .bind(JSON.stringify({ max_tests: { weekend_reminder: false } }), userId).run();
    const before = await callJson<Settings>(client, 'get_settings');
    expect(before.notifications.max_tests).toEqual({ weekend_reminder: false });
    const whole = await callJson<Settings>(client, 'update_settings', { notifications: { ...before.notifications, enabled: false } });
    expect(whole.notifications).toEqual({ ...before.notifications, enabled: false });
    const on = await callJson<Settings>(client, 'update_settings', { notifications: { max_tests: { weekend_reminder: true } } });
    expect(on.notifications.max_tests).toEqual({ weekend_reminder: true });
    const reset = await callJson<Settings>(client, 'update_settings', { notifications: { max_tests: { weekend_reminder: false } } });
    expect(reset.notifications.max_tests.weekend_reminder).toBe(false);
    const back = await callJson<Settings>(client, 'update_settings', { notifications: { max_tests: { weekend_reminder: null } } });
    expect(back.notifications.max_tests.weekend_reminder).toBe(true);
    const { tools } = await client.listTools();
    for (const name of ['get_settings', 'update_settings']) expect(tools.find((t) => t.name === name)!.description).toMatch(/weekend_reminder/);
  });

  it('returns actionable errors', async () => {
    const { client } = await setup();
    expect(await callError(client, 'update_settings', { notifications: { gtg: { pause_lead_h: 13 } } })).toMatch(/pause_lead_h[\s\S]*1-12/);
    expect(await callError(client, 'update_settings', { notifications: { quiet_hours: { start: '22:00' } } })).toMatch(/quiet_hours|Unrecognized/i);
    expect(await callError(client, 'update_settings', { notifications: { gtg: { default_window: { start: '18:00' } } } }))
      .toMatch(/notifications\.gtg\.default_window\.end must be after start/);
  });

  it("only touches the caller's prefs", async () => {
    const a = await setup();
    const b = await setup();
    await callJson(a.client, 'update_settings', { notifications: { enabled: false } });
    expect((await callJson<Settings>(b.client, 'get_settings')).notifications.enabled).toBe(true);
  });
});
