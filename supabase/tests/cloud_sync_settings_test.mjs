import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { setTimeout as delay } from "node:timers/promises";
import { after, before, test } from "node:test";

// Supply a fresh loopback DB and the pg package (NODE_PATH can point outside the repo).
const connectionString = process.env.FB015_TEST_DATABASE_URL;
const db = new URL(connectionString ?? "postgresql://127.0.0.1/invalid");
assert(
  ["postgresql:", "postgres:"].includes(db.protocol) &&
    ["127.0.0.1", "[::1]"].includes(db.hostname) &&
    db.pathname === "/cloud_sync_test" && !db.search && !db.hash,
  "Set FB015_TEST_DATABASE_URL to a fresh loopback PostgreSQL database named cloud_sync_test.",
);
const { Pool } = createRequire(import.meta.url)("pg");
const pool = new Pool({ connectionString, statement_timeout: 5000 });
const course = (i) => "c-" + i.toString(16).padStart(40, "0");
const id = (byte) => byte.repeat(64);
const proof = id("a");
const envelope = { v: 1, alg: "AES-256-GCM", n: "A".repeat(16), c: "eA==", t: "A".repeat(22) + "==" };

const op = (entry_id, expected_version = 0, deleted = false, encrypted = envelope) =>
  ({ entry_id, expected_version, deleted, envelope: encrypted });

before(async () => {
  const { rows: [state] } = await pool.query(
    "select to_regnamespace('cloud_sync_private') as sync, to_regclass('public.feedback_reports') as feedback",
  );
  assert.deepEqual(state, { sync: null, feedback: null });
  await pool.query(`do $$
    begin
      if not exists (select from pg_roles where rolname = 'anon') then create role anon; end if;
      if not exists (select from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
      if not exists (select from pg_roles where rolname = 'service_role') then create role service_role bypassrls; end if;
    end;
  $$;`);
  await pool.query(`
    alter default privileges grant all on tables to anon, authenticated, service_role;
    alter default privileges grant all on sequences to anon, authenticated, service_role;
    alter default privileges grant execute on functions to anon, authenticated, service_role;
  `);
  assert.equal((await pool.query("show server_version_num")).rows[0].server_version_num.slice(0, 2), "16");
  for (const file of ["202612010001_cloud_sync_manual_entries.sql", "202612020001_cloud_sync_settings.sql"]) {
    await pool.query(await readFile(new URL("../migrations/" + file, import.meta.url), "utf8"));
  }
});
after(() => pool.end());

async function setAnon(client, headers) {
  await client.query("set local role anon");
  await client.query("select set_config('request.headers', $1, true)", [JSON.stringify(headers)]);
}

async function call({ vault, args, method, manual = false, auth = proof, ip = "192.0.2.1" }) {
  const client = await pool.connect();
  try {
    await client.query("begin");
    await setAnon(client, { "x-sync-auth": auth, "cf-connecting-ip": ip });
    const prefix = manual ? "public.cloud_sync_" : "public.cloud_sync_settings_";
    const { rows: [{ body }] } = await client.query(
      method === "pull"
        ? `select ${prefix}pull($1, $2, $3) as body`
        : `select ${prefix}push($1, $2::jsonb) as body`,
      [vault, ...args],
    );
    const { rows: [response] } = await client.query(`
      select coalesce(nullif(current_setting('response.status', true), ''), '200')::int as status,
        nullif(current_setting('response.headers', true), '')::jsonb as headers
    `);
    await client.query("commit");
    return { ...response, body };
  } catch (error) {
    await client.query("rollback");
    throw error;
  } finally {
    client.release();
  }
}

const pull = (vault, since = 0, limit = 100, options) =>
  call({ vault, args: [since, limit], method: "pull", ...options });
const push = (vault, ops, options) =>
  call({ vault, args: [JSON.stringify(ops)], method: "push", ...options });

test("validation and conflict-only batches leave a missing vault unclaimed", async () => {
  const vault = id("1");
  assert.deepEqual((await pull(vault)).body, { items: [], next_since_seq: 0, has_more: false });
  const badIds = ["", "pins-1", "PINS", "c-" + "a".repeat(39), "c-" + "0".repeat(41),
    "c-" + "B".repeat(40), "c-" + "g".repeat(40), course(0) + "\n", 123];
  const badBatches = [[], ...badIds.map((entry) => [op("pins"), op(entry)]),
    [op("pins", 0, true)], [op("pins", 0, "false")], [op("pins", 0, null)],
    [op("pins"), op("pins")], [op("pins", -1)], [op("pins", 0, false, { ...envelope, v: 2 })],
    Array.from({ length: 51 }, (_, i) => op(course(i)))];
  for (const batch of badBatches) {
    const rejected = await push(vault, batch);
    assert.equal(rejected.status, 422);
    assert.deepEqual(rejected.body, { error: "cloud_sync_invalid_request" });
  }
  assert.equal((await push(vault, [op("pins")], { auth: null })).status, 401);
  assert.equal((await push(vault, [op("pins", 1)])).status, 409);
  const auth = id("b");
  const saved = await push(vault, [op("pins")], { auth });
  assert.equal(saved.status, 200);
  for (const res of [await pull(vault), await push(vault, [op(course(0))])]) {
    assert.equal(res.status, 401);
    assert.deepEqual(res.body, { error: "cloud_sync_unauthorized" });
  }
  assert.deepEqual((await pull(vault, 0, 1, { auth })).body.items,
    [{ ...saved.body.applied[0], deleted: false, envelope }]);
});

test("envelope size uses compact bytes and rejects the entire oversized batch", async () => {
  const vault = id("2");
  const bytes = Buffer.byteLength(JSON.stringify({ ...envelope, c: "" }));
  const fit = { ...envelope, c: "A".repeat(4 * Math.floor((32768 - bytes) / 4)) };
  assert.equal((await push(vault, [op("pins", 0, false, fit)])).status, 200);
  const rejected = await push(vault, [op(course(0)), op("pins", 1, false, { ...fit, c: fit.c + "AAAA" })]);
  assert.equal(rejected.status, 413);
  assert.deepEqual(rejected.body, { error: "cloud_sync_envelope_too_large" });
  assert.deepEqual((await pull(vault)).body.items.map((item) => item.entry_id), ["pins"]);
});

test("exact retries preserve version and seq; mixed conflicts commit independent edits", async () => {
  const vault = id("3");
  const initial = await push(vault, [op("pins")]);
  const next = op("pins", 1, false, { ...envelope, c: "eQ==" });
  const updated = await push(vault, [next]);
  const ack = updated.body.applied[0];
  assert.equal(ack.version, 2);
  assert.ok(ack.seq > initial.body.applied[0].seq);
  assert.deepEqual(await push(vault, [next]), updated);
  const mixed = await push(vault, [op("pins", 1), op(course(0)), op(course(1), 7)]);
  assert.equal(mixed.status, 409);
  assert.deepEqual(mixed.body.conflicts, [
    { entry_id: "pins", current: { ...ack, deleted: false, envelope: next.envelope } },
    { entry_id: course(1), current: null },
  ]);
  const applied = mixed.body.applied;
  assert.deepEqual(applied.map(({ entry_id, version }) => [entry_id, version]), [[course(0), 1]]);
  const first = (await pull(vault, 0, 1)).body;
  assert.equal(first.next_since_seq, ack.seq);
  assert.equal(first.has_more, true);
  assert.deepEqual((await pull(vault, first.next_since_seq)).body, {
    items: [{ ...applied[0], deleted: false, envelope }], next_since_seq: applied[0].seq, has_more: false,
  });
  assert.deepEqual((await pull(vault, 0, 100, { manual: true })).body.items, []);
});

test("2000 historical course IDs and one pins slot are independent", async () => {
  const vault = id("4");
  // The server cannot distinguish an encrypted empty override from any other payload.
  for (let first = 0; first < 2000; first += 50) {
    assert.equal((await push(vault, Array.from({ length: 50 }, (_, i) => op(course(first + i))))).status, 200);
  }
  assert.equal((await push(vault, [op("pins")])).status, 200);
  const blocked = await push(vault, [op(course(0), 1), op(course(2000))]);
  assert.equal(blocked.status, 422);
  assert.deepEqual(blocked.body, { error: "cloud_sync_vault_capacity" });
  const update = await push(vault, [op("pins", 1), op(course(0), 1, false, { ...envelope, c: "eg==" })]);
  assert.deepEqual(update.body.applied.map(({ version }) => version), [2, 2]);
  assert.equal((await push(vault, [op(course(2000))])).status, 422);
});

test("manual and settings share both minute budgets in either direction", async () => {
  for (const [i, manual] of [false, true].entries()) {
    const vault = id(String(5 + i));
    const ip = "203.0.113." + (10 + i);
    for (let n = 0; n < 60; n++) {
      assert.equal((await pull(vault, 0, 1, { manual, ip })).status, 200);
    }
    const limited = await pull(vault, 0, 1, { manual: !manual, ip: "192.0.2.99" });
    assert.equal(limited.status, 429);
    assert.deepEqual(limited.body, { error: "cloud_sync_rate_limited" });
    assert.deepEqual(limited.headers, [{ "Retry-After": "60" }]);
    for (let n = 0; n < 60; n++) {
      assert.equal((await pull(n.toString(16).padStart(64, "0"), 0, 1, { manual, ip })).status, 200);
    }
    assert.equal((await pull(id("e"), 0, 1, { manual: !manual, ip })).status, 429);
  }
});

test("settings table, identity sequence and RPC permissions survive broad default grants", async () => {
  const { rows } = await pool.query(`
    select role, has_function_privilege(role, 'public.cloud_sync_settings_pull(text,bigint,integer)', 'EXECUTE') as pull,
      has_function_privilege(role, 'public.cloud_sync_settings_push(text,jsonb)', 'EXECUTE') as push,
      has_table_privilege(role, 'cloud_sync_private.setting_items', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') as items,
      has_sequence_privilege(role, 'cloud_sync_private.setting_items_seq_seq', 'USAGE,SELECT,UPDATE') as seq
    from unnest(array['anon','authenticated','service_role']) role
  `);
  for (const { role, ...acl } of rows) {
    assert.deepEqual(acl, { pull: role === "anon", push: role === "anon", items: false, seq: false });
  }
  assert.equal((await pool.query("select relrowsecurity from pg_class where oid='cloud_sync_private.setting_items'::regclass")).rows[0].relrowsecurity, true);
  const client = await pool.connect();
  try {
    for (const statement of ["select * from cloud_sync_private.setting_items",
      "select nextval('cloud_sync_private.setting_items_seq_seq')"]) {
      await client.query("begin");
      await client.query("set local role anon");
      await assert.rejects(client.query(statement), { code: "42501" });
      await client.query("rollback");
    }
  } finally {
    client.release();
  }
});

test("concurrent settings and manual first writes serialize registration and cascade on vault deletion", async () => {
  const vault = id("8");
  const first = await pool.connect();
  const second = await pool.connect();
  let pending;
  try {
    await first.query("begin");
    await second.query("begin");
    await setAnon(first, { "x-sync-auth": proof, "cf-connecting-ip": "192.0.2.8" });
    await setAnon(second, { "x-sync-auth": proof, "cf-connecting-ip": "192.0.2.9" });
    const statement = "select public.cloud_sync_push($1, $2::jsonb) as body";
    const started = await first.query("select public.cloud_sync_settings_push($1, $2::jsonb) as body", [vault, JSON.stringify([op("pins")])]);
    pending = second.query(statement, [vault, JSON.stringify([op("second")])]);
    // Observe an actual lock wait with the first transaction still open.
    let waiting;
    for (let attempt = 0; attempt < 100 && !waiting; attempt++) {
      const { rows: [state] } = await pool.query(`
        select $1 = any(pg_blocking_pids($2)) and exists (
          select from pg_locks where pid = $2 and locktype = 'advisory' and not granted
        ) as waiting
      `, [first.processID, second.processID]);
      waiting = state.waiting;
      if (!waiting) await delay(10);
    }
    assert.equal(waiting, true);
    await first.query("commit");
    const finished = await pending;
    await second.query("commit");
    assert.equal(started.rows[0].body.applied[0].entry_id, "pins");
    assert.equal(finished.rows[0].body.applied[0].entry_id, "second");
    assert.deepEqual((await pull(vault)).body.items.map((row) => row.entry_id), ["pins"]);
    assert.deepEqual((await pull(vault, 0, 100, { manual: true })).body.items.map((row) => row.entry_id), ["second"]);
    assert.equal((await pool.query("delete from cloud_sync_private.vaults where vault_id=$1", [vault])).rowCount, 1);
    assert.deepEqual((await pull(vault)).body.items, []);
    assert.deepEqual((await pull(vault, 0, 100, { manual: true })).body.items, []);
  } finally {
    await first.query("rollback");
    await pending?.catch(() => {});
    await second.query("rollback");
    first.release();
    second.release();
  }
});
