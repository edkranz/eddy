import { findOrCreateUser } from '../auth/users';

/**
 * Same Apple `sub` as the iOS app: Apple user ids are stable across one developer team's apps and Services IDs.
 * Uses M1's `findOrCreateUser`, so a user who first signs in on the web also gets the default user_settings row.
 */
export async function findOrCreateUserByAppleSub(db: D1Database, appleSub: string, email: string | null): Promise<string> {
  return (await findOrCreateUser(db, appleSub, email ?? undefined)).id;
}

/** The user already linked to an Apple `sub`, or null. Never creates one: the web key manager signs in existing users only. */
export async function findUserIdByAppleSub(db: D1Database, appleSub: string): Promise<string | null> {
  const row = await db.prepare('SELECT id FROM users WHERE apple_sub = ?').bind(appleSub).first<{ id: string }>();
  return row?.id ?? null;
}
