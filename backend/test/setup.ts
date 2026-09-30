import { applyD1Migrations, env } from 'cloudflare:test';

await applyD1Migrations(env.DB, env.TEST_MIGRATIONS);
if (env.TEST_SEED.length > 0) {
  await env.DB.batch(env.TEST_SEED.map((sql) => env.DB.prepare(sql)));
}
