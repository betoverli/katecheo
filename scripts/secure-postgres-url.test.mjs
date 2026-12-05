import assert from "node:assert/strict";
import { test } from "node:test";
import { securePostgresUrl } from "./secure-postgres-url.mjs";

test("upgrades sslmode=require and keeps channel_binding=require", () => {
  const input =
    "postgresql://owner:secret@db.example.com/neondb?channel_binding=require&sslmode=require";
  const out = securePostgresUrl(input);
  assert.equal(new URL(out).searchParams.get("sslmode"), "verify-full");
  assert.equal(new URL(out).searchParams.get("channel_binding"), "require");
  assert.ok(out.startsWith("postgresql://owner:secret@db.example.com/neondb?"));
  assert.equal((out.match(/sslmode=/g) || []).length, 1);
  assert.equal((out.match(/channel_binding=/g) || []).length, 1);
});

test("adds both params when the URL has no query", () => {
  const out = securePostgresUrl("postgres://user:pass@localhost:5432/db");
  assert.equal(out, "postgres://user:pass@localhost:5432/db?sslmode=verify-full&channel_binding=require");
});

test("does not re-encode a password with reserved characters", () => {
  // %40 is '@', %2B is '+', %2F is '/'. Re-parsing the whole URL would
  // be a footgun if those got decoded and re-encoded.
  const input =
    "postgresql://owner:p%40ss%2Bw%2Ford@db.example.com:5432/neondb?sslmode=require";
  const out = securePostgresUrl(input);
  assert.match(out, /^postgresql:\/\/owner:p%40ss%2Bw%2Ford@db\.example\.com:5432\/neondb\?/);
  assert.ok(out.includes("://owner:p%40ss%2Bw%2Ford@"), "password left byte-for-byte");
  assert.equal(new URL(out).searchParams.get("sslmode"), "verify-full");
  assert.equal(new URL(out).searchParams.get("channel_binding"), "require");
});

test("preserves other query parameters byte-for-byte", () => {
  const input =
    "postgresql://u:p@h/db?options=-c%20search_path%3Dapp&sslmode=prefer";
  const out = securePostgresUrl(input);
  assert.ok(out.includes("options=-c%20search_path%3Dapp"));
  assert.ok(out.includes("sslmode=verify-full"));
  assert.ok(!out.includes("sslmode=prefer"));
});

test("leaves empty or non-string values alone", () => {
  assert.equal(securePostgresUrl(""), "");
  assert.equal(securePostgresUrl("   "), "   ");
  assert.equal(securePostgresUrl(undefined), undefined);
  assert.equal(securePostgresUrl(null), null);
});
