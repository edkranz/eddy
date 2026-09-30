/**
 * Cheap structural check for a compact JWS with the expected `alg`.
 * Call it before jose's jwtVerify: jose rejects malformed input synchronously inside an async
 * function, which workerd reports as an unhandled rejection (and fails the Vitest run).
 */
export function isCompactJws(token: string, alg: string): boolean {
  const parts = token.split('.');
  if (parts.length !== 3 || parts.some((p) => !/^[A-Za-z0-9_-]+$/.test(p))) return false;
  try {
    const header: unknown = JSON.parse(atob(parts[0]!.replace(/-/g, '+').replace(/_/g, '/')));
    return typeof header === 'object' && header !== null && (header as { alg?: unknown }).alg === alg;
  } catch {
    return false;
  }
}
