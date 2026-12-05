import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

// Use a fresh disposable PG16 cluster. Roles and function definitions are synthetic.
test("L9 collector and offline comparison on loopback PostgreSQL 16", async (t) => {
  const port = process.env.L9_TEST_PGPORT;
  assert.match(port ?? "", /^[1-9]\d{0,4}$/, "Set L9_TEST_PGPORT to the disposable cluster port");
  const scratch = mkdtempSync(join(tmpdir(), "l9-catalog-"));
  t.after(() => rmSync(scratch, { recursive: true, force: true }));
  const collector = fileURLToPath(new URL("../../scripts/l9_catalog.sql", import.meta.url));
  const comparer = fileURLToPath(new URL("../../scripts/compare_l9_catalog.mjs", import.meta.url));
  const reference = join(scratch, "reference.json");
  const candidate = join(scratch, "candidate.json");
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !/^PG/i.test(key)));
  env.PGPASSFILE = join(scratch, "unused-passfile");
  function psql(...commands) {
    const result = spawnSync("psql", ["-XqAtw", "-v", "ON_ERROR_STOP=1", "-h", "127.0.0.1",
      "-p", port, "-U", "postgres", "-d", "l9_catalog_test", ...commands], { encoding: "utf8", env });
    assert.equal(result.status, 0, result.error?.message ?? result.stderr);
    return result.stdout.trim();
  }
  function snapshot() {
    return JSON.parse(psql("-c", "BEGIN READ ONLY", "-c", "SET LOCAL search_path = pg_catalog, public",
      "-f", collector, "-c", "ROLLBACK"));
  }
  function check(actual, expectedCode, output) {
    writeFileSync(candidate, JSON.stringify(actual));
    const result = spawnSync(process.execPath, [comparer, reference, candidate], { encoding: "utf8" });
    assert.equal(result.status, expectedCode, result.stdout + result.stderr);
    assert.match(result.stdout + result.stderr, output);
  }
  function define(lineBreak, value = 1, volatility = "stable") {
    psql("-c", `CREATE OR REPLACE FUNCTION public.keepalive_ping() RETURNS integer
      LANGUAGE sql ${volatility} AS E'${lineBreak}SELECT ${value};${lineBreak}'`);
  }

  assert.match(psql("-c", "SHOW server_version_num"), /^16\d{4}$/);
  psql("-c", `CREATE SCHEMA extensions;
    CREATE EXTENSION pgcrypto WITH SCHEMA extensions;
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS`);
  define("\\n");
  psql("-c", "REVOKE ALL ON FUNCTION public.keepalive_ping() FROM PUBLIC");
  const baseline = snapshot();
  writeFileSync(reference, JSON.stringify(baseline));

  await t.test("search path is captured and required on both sides", () => {
    assert.equal(baseline.search_path, "pg_catalog, public");
    const wrong = JSON.parse(psql("-c", "BEGIN READ ONLY", "-c", "SET LOCAL search_path = public, pg_catalog",
      "-f", collector, "-c", "ROLLBACK"));
    assert.equal(wrong.search_path, "public, pg_catalog");
    check(wrong, 1, /search_path/);
    check({ ...baseline, search_path: undefined }, 1, /search_path/);
    writeFileSync(reference, JSON.stringify(wrong));
    try {
      check(wrong, 1, /search_path/);
      check(baseline, 1, /search_path/);
    } finally {
      writeFileSync(reference, JSON.stringify(baseline));
    }
  });

  await t.test("CRLF and LF produce identical definition and source fingerprints", () => {
    define("\\r\\n");
    assert.equal(psql("-c", "SELECT strpos(prosrc, chr(13)||chr(10)) > 0 FROM pg_proc WHERE oid='public.keepalive_ping()'::regprocedure"), "t");
    check(snapshot(), 0, /PASS/);
  });
  await t.test("changed body, lone CR and changed function attribute block", () => {
    define("\\n", 2);
    check(snapshot(), 1, /source_md5/);
    define("\\r");
    check(snapshot(), 1, /source_md5/);
    define("\\n", 1, "immutable");
    check(snapshot(), 1, /\bmd5\b/);
    define("\\n");
  });
  await t.test("each EXECUTE privilege is still compared", () => {
    for (const role of ["anon", "authenticated", "service_role", "public"]) {
      psql("-c", `GRANT EXECUTE ON FUNCTION public.keepalive_ping() TO ${role}`);
      check(snapshot(), 1, new RegExp(role));
      psql("-c", `REVOKE EXECUTE ON FUNCTION public.keepalive_ping() FROM ${role}`);
    }
  });
  await t.test("added overload, old digest format and missing evidence block", () => {
    psql("-c", "CREATE FUNCTION public.keepalive_ping(integer) RETURNS integer LANGUAGE sql AS 'SELECT 1'");
    check(snapshot(), 1, /keepalive_ping/);
    psql("-c", "DROP FUNCTION public.keepalive_ping(integer)");
    check({ ...baseline, fingerprint_format: undefined }, 1, /fingerprint_format/);
    check({ ...baseline, objects: [] }, 1, /objects/);
    const missingAcl = structuredClone(baseline);
    delete missingAcl.objects[0].public;
    check(missingAcl, 1, /public/);
  });
  await t.test("extension, ledger, check constraints and column are still checked", () => {
    psql("-c", `CREATE SCHEMA cloud_sync_private;
      CREATE TABLE cloud_sync_private.setting_items (recent_hashes integer CHECK (recent_hashes > 0))`);
    const schemaChange = snapshot();
    check(schemaChange, 1, /recent_hashes/);
    check(schemaChange, 1, /checks/);
    psql("-c", "ALTER EXTENSION pgcrypto SET SCHEMA public");
    check(snapshot(), 1, /pgcrypto_schema/);
    psql("-c", `ALTER EXTENSION pgcrypto SET SCHEMA extensions;
      CREATE SCHEMA supabase_migrations; CREATE TABLE supabase_migrations.schema_migrations (version text)`);
    check(snapshot(), 1, /ledger/);
  });
});
