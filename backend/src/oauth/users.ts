import { findOrCreateUser } from '../auth/users';

/**
 * Same Apple `sub` as the iOS app: Apple user ids are stable across one developer team's apps and Services IDs.
 * Uses M1's `findOrCreateUser`, so a user who first signs in on the web also gets the default user_settings row.
 */
export async function findOrCreateUserByAppleSub(db: D1Database, appleSub: string, email: string | null): Promise<string> {
  return (await findOrCreateUser(db, appleSub, email ?? undefined)).id;
}
