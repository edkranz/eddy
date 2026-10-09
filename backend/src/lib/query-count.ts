/**
 * Counts the D1 queries a piece of work makes, the way Cloudflare bills them against the per-invocation limit (50 on
 * the Workers Free plan): every `first`/`all`/`run`/`raw` is one query, and a whole `db.batch` is one query however
 * many statements it holds. Bounded background work (account/followups.ts) uses it to stop before the limit; the
 * tests use it to check an import request's budget.
 */
export interface CountedDb {
  db: D1Database;
  /** Queries made through `db` so far. */
  readonly queries: number;
}

const COUNTED = ['first', 'all', 'run', 'raw'] as const;

export function countQueries(db: D1Database): CountedDb {
  let queries = 0;
  // The real statement behind each wrapper: db.batch only takes statements the binding itself prepared.
  const real = new WeakMap<object, D1PreparedStatement>();
  const wrap = (stmt: D1PreparedStatement): D1PreparedStatement => {
    const proxy = new Proxy(stmt, {
      get(target, prop) {
        if (prop === 'bind') return (...values: unknown[]) => wrap(target.bind(...values));
        if ((COUNTED as readonly PropertyKey[]).includes(prop)) {
          return (...args: unknown[]) => {
            queries++;
            return (target[prop as (typeof COUNTED)[number]] as (...a: unknown[]) => unknown).apply(target, args);
          };
        }
        const value = Reflect.get(target, prop, target) as unknown;
        return typeof value === 'function' ? (value as (...a: unknown[]) => unknown).bind(target) : value;
      },
    });
    real.set(proxy, stmt);
    return proxy;
  };
  const counted = new Proxy(db, {
    get(target, prop) {
      if (prop === 'prepare') return (sql: string) => wrap(target.prepare(sql));
      if (prop === 'batch') {
        return (statements: D1PreparedStatement[]) => {
          queries++;
          return target.batch(statements.map((s) => real.get(s) ?? s));
        };
      }
      if (prop === 'exec') {
        return (sql: string) => {
          queries++;
          return target.exec(sql);
        };
      }
      const value = Reflect.get(target, prop, target) as unknown;
      return typeof value === 'function' ? (value as (...a: unknown[]) => unknown).bind(target) : value;
    },
  });
  return {
    db: counted,
    get queries() {
      return queries;
    },
  };
}
