/**
 * Force libpq-style certificate verification on Neon/Postgres URLs used with
 * the `pg` TCP driver.
 *
 * Neon-managed `DATABASE_URL` values typically ship `sslmode=require`. In
 * node-postgres 8 / pg-connection-string 2.14 that mode already verifies the
 * CA and hostname (it is treated as an alias of `verify-full`, and emits a
 * deprecation warning asking us to spell `verify-full`). If `uselibpqcompat=true`
 * is ever set, or if we drop to an older parser, `require` would stop verifying.
 * Rewriting the query string keeps the intent explicit and survives Neon
 * resetting the env var to `sslmode=require`.
 *
 * The userinfo and host are left byte-for-byte so a password with encoded
 * characters is not re-serialized. Never log the return value.
 */
export function securePostgresUrl(connectionString) {
  if (typeof connectionString !== "string") return connectionString;
  const raw = connectionString.trim();
  if (!raw) return connectionString;

  const qIndex = raw.indexOf("?");
  const base = qIndex === -1 ? raw : raw.slice(0, qIndex);
  const query = qIndex === -1 ? "" : raw.slice(qIndex + 1);
  const parts = query
    ? query.split("&").filter((part) => {
        if (!part) return false;
        const key = part.split("=", 1)[0];
        return key !== "sslmode" && key !== "channel_binding";
      })
    : [];
  parts.push("sslmode=verify-full", "channel_binding=require");
  return `${base}?${parts.join("&")}`;
}
