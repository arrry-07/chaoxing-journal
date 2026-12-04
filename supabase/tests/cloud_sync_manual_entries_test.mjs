import assert from "node:assert/strict";
import { createHash } from "node:crypto";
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
const migration = new URL("../migrations/202612010001_cloud_sync_manual_entries.sql", import.meta.url);
const id = (byte) => byte.repeat(64);
const proof = id("a");
const envelope = { v: 1, alg: "AES-256-GCM", n: "A".repeat(16), c: "eA==", t: "A".repeat(22) + "==" };

const op = (entry_id, expected_version = 0, deleted = false, encrypted = envelope) =>
  ({ entry_id, expected_version, deleted, envelope: encrypted });

const compatibilityVault = "5d".repeat(32);
const compatibilityOptions = { ip: "192.0.2.83", raw: true };
let originalResponses;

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
  const sql = await readFile(migration, "utf8");
  assert.equal((await pool.query("show server_version_num")).rows[0].server_version_num.slice(0, 2), "16");
  await pool.query(sql);
  await pool.query(sql);
  originalResponses = await manualResponses();
  for (const file of [
    "202612020001_cloud_sync_settings.sql",
    "202612040002_cloud_sync_settings_history_coursework.sql",
  ]) {
    const contents = await readFile(new URL("../migrations/" + file, import.meta.url), "utf8");
    await pool.query(contents);
    if (file.startsWith("202612040002")) await pool.query(contents);
  }
});
after(() => pool.end());

async function setAnon(client, headers) {
  await client.query("set local role anon");
  await client.query("select set_config('request.headers', $1, true)", [JSON.stringify(headers)]);
}

async function call({ vault, args, method, auth = proof, ip = "192.0.2.1", raw = false }) {
  const client = await pool.connect();
  try {
    await client.query("begin");
    await setAnon(client, { "x-sync-auth": auth, "cf-connecting-ip": ip });
    const rpc = method === "pull"
      ? "public.cloud_sync_pull($1, $2, $3)"
      : "public.cloud_sync_push($1, $2::jsonb)";
    const { rows: [{ body }] } = await client.query(
      `select ${rpc}${raw ? "::text" : ""} as body`,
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

async function manualResponses() {
  return [
    await push(compatibilityVault, [op("fixture")], compatibilityOptions),
    await pull(compatibilityVault, 0, 100, compatibilityOptions),
    await push(compatibilityVault, [op("fixture", 7)], compatibilityOptions),
    await pull(compatibilityVault, 0, 100, { ...compatibilityOptions, auth: null }),
  ];
}

test("settings migration preserves the original manual RPC response bytes", async () => {
  assert.deepEqual(originalResponses.map((response) => response.status), [200, 200, 409, 401]);
  assert.ok(originalResponses.every((response) => typeof response.body === "string"));
  assert.deepEqual(await manualResponses(), originalResponses);
});

test("missing vault pulls as an empty page and only a valid write binds the proof", async () => {
  const vault = id("1");
  assert.deepEqual(await pull(vault), {
    status: 200, headers: null, body: { items: [], next_since_seq: 0, has_more: false },
  });
  assert.equal((await push(vault, [])).status, 422);
  assert.equal((await push(vault, [op("m-首次", 0)], { auth: null })).status, 401);
  const result = await push(vault, [op("m-首次", 0)], { auth: id("b") });
  assert.equal(result.status, 200);
  assert.deepEqual(result.body, {
    applied: [{ entry_id: "m-首次", version: 1, seq: result.body.applied[0].seq }],
    conflicts: [],
  });
  const { rows: [stored] } = await pool.query(
    "select encode(auth_hash, 'hex') as hash from cloud_sync_private.vaults where vault_id=$1", [vault],
  );
  assert.equal(stored.hash, createHash("sha256").update(Buffer.from(id("b"), "hex")).digest("hex"));
  assert.deepEqual((await pull(vault)).body, { error: "cloud_sync_unauthorized" });
  assert.equal((await push(vault, [op("cross-vault")])).status, 401);
  const read = await pull(vault, 0, 100, { auth: id("b") });
  assert.deepEqual(read.body.items, [{
    ...result.body.applied[0], deleted: false, envelope,
  }]);
});

test("pagination returns only consumed seq and terminates on empty and exact-size pages", async () => {
  const vault = id("2");
  const result = await push(vault, [op("one"), op("two"), op("three")]);
  const first = await pull(vault, 0, 2);
  assert.equal(first.body.has_more, true);
  assert.equal(first.body.next_since_seq, result.body.applied[1].seq);
  assert.deepEqual(first.body.items.map(({ entry_id }) => entry_id), ["one", "two"]);
  const final = await pull(vault, first.body.next_since_seq, 1);
  assert.deepEqual(final.body.items.map(({ entry_id }) => entry_id), ["three"]);
  assert.equal(final.body.has_more, false);
  assert.deepEqual((await pull(vault, final.body.next_since_seq)).body, {
    items: [], next_since_seq: final.body.next_since_seq, has_more: false,
  });
});

test("reusing the pull cursor after a push still retrieves rows committed before the push confirmation", async () => {
  const vault = id("a");
  const { next_since_seq: cursor } = (await pull(vault)).body;
  const remote = (await push(vault, [op("remote")])).body.applied[0];
  const local = (await push(vault, [op("local")])).body.applied[0];
  assert.ok(remote.seq < local.seq);
  const nextPull = await pull(vault, cursor);
  assert.deepEqual(nextPull.body.items.map(({ entry_id, seq }) => ({ entry_id, seq })), [
    { entry_id: "remote", seq: remote.seq }, { entry_id: "local", seq: local.seq },
  ]);
  assert.equal(nextPull.body.next_since_seq, local.seq);
});

test("stale pushes apply independent edits, return current records, and replay identical writes", async () => {
  const vault = id("3");
  await push(vault, [op("old")]);
  const update = op("old", 1, true);
  const saved = (await push(vault, [update])).body.applied[0];
  const replay = await push(vault, [update]);
  assert.equal(replay.status, 200);
  assert.deepEqual(replay.body.applied, [saved]);
  const result = await push(vault, [op("old", 1), op("new"), op("missing", 5)]);
  assert.equal(result.status, 409);
  assert.deepEqual(result.body.applied.map(({ entry_id }) => entry_id), ["new"]);
  assert.deepEqual(result.body.conflicts, [
    { entry_id: "old", current: { ...saved, deleted: true, envelope } },
    { entry_id: "missing", current: null },
  ]);
  assert.equal((await push(vault, [op("old", saved.version)])).status, 409);
  assert.deepEqual((await pull(vault, saved.seq)).body.items.map(({ entry_id }) => entry_id), ["new"]);
});

test("invalid or oversized batches never partially write and all attempts count", async () => {
  const vault = id("4");
  const cases = [
    [op("dup"), op("dup")],
    [op("negative", -1)],
    [op("string", "0")],
    [op("no-room-for-next-version", 2147483647)],
    [op("overflow", 2147483648)],
    [op("boolean", 0, "false")],
    [{ ...op("extra"), note: "plaintext" }],
    [op("envelope-extra", 0, false, { ...envelope, note: "plaintext" })],
    [op("short-nonce", 0, false, { ...envelope, n: "AA==" })],
    [op("bad-ciphertext", 0, false, { ...envelope, c: "abc" })],
    Array.from({ length: 51 }, (_, i) => op(`item-${i}`)),
  ];
  for (const batch of cases) {
    assert.equal((await push(vault, batch)).status, 422, batch[0].entry_id);
  }
  const oversized = { ...envelope, c: "A".repeat(32768) };
  assert.equal((await push(vault, [op("valid"), op("large", 0, false, oversized)])).status, 413);
  assert.equal((await pull(vault, 0, 0)).status, 422);
  assert.equal((await pull(vault, -1)).status, 422);
  assert.equal((await pull(vault, 0, 101)).status, 422);
  assert.equal((await pull(vault, 0, 100, { auth: "bogus" })).status, 401);
  const { rows: [state] } = await pool.query(`
    select (select count(*)::int from cloud_sync_private.rate_events where vault_id=$1) as attempts,
      (select count(*)::int from cloud_sync_private.vaults where vault_id=$1) as registered
  `, [vault]);
  assert.equal(state.registered, 0);
  assert.equal(state.attempts, cases.length + 5);
});

test("requests without a usable edge IP fail closed without registering a vault", async () => {
  const vault = id("b");
  for (const ip of [null, "not-an-ip", "1234"]) {
    assert.deepEqual(await push(vault, [op("blocked")], { ip }), {
      status: 503, headers: null, body: { error: "cloud_sync_unavailable" },
    });
  }
  assert.deepEqual((await pull(vault)).body, { items: [], next_since_seq: 0, has_more: false });
});

test("the envelope byte cap uses compact JSON and accepts the largest fitting base64 field", async () => {
  const vault = id("9");
  const baseSize = Buffer.byteLength(JSON.stringify({ ...envelope, c: "" }), "utf8");
  const fit = "A".repeat(Math.floor((32768 - baseSize) / 4) * 4);
  assert.equal((await push(vault, [op("fits", 0, false, { ...envelope, c: fit })])).status, 200);
  assert.equal((await push(vault, [op("over", 0, false, { ...envelope, c: fit + "AAAA" })])).status, 413);
  assert.equal((await pull(vault)).body.items[0].envelope.c, fit);
});

test("the 1000-entry capacity includes tombstones, and a capacity failure writes nothing", async () => {
  const vault = id("5");
  const options = { ip: "192.0.2.5" };
  for (let first = 0; first < 1000; first += 50) {
    const batch = Array.from({ length: 50 }, (_, i) => op(`entry-${first + i}`, 0, true));
    assert.equal((await push(vault, batch, options)).status, 200);
  }
  assert.deepEqual((await push(vault, [op("entry-0", 1, true), op("extra")], options)).body,
    { error: "cloud_sync_vault_capacity" });
  assert.equal((await pull(vault, 0, 1, options)).body.items[0].version, 1);
  assert.equal((await push(vault, [op("entry-0", 1, true)], options)).status, 200);
});

test("both source and vault rate limits survive rejected RPC responses", async () => {
  const vault = id("6");
  assert.equal((await push(vault, [op("exists")])).status, 200);
  for (let n = 1; n < 60; n++) {
    assert.equal((await pull(vault, 0, 100, { ip: `198.51.100.${n}`, auth: id("b") })).status, 401);
  }
  const limited = await pull(vault, 0, 100, { ip: "198.51.100.200" });
  assert.equal(limited.status, 429);
  assert.deepEqual(limited.body, { error: "cloud_sync_rate_limited" });
  assert.deepEqual(limited.headers, [{ "Retry-After": "60" }]);

  const options = { ip: "203.0.113.55" };
  for (let n = 0; n < 120; n++) {
    assert.equal((await pull(n.toString(16).padStart(64, "0"), -1, 100, options)).status, 422);
  }
  assert.equal((await pull(id("7"), 0, 100, options)).status, 429);
  assert.equal((await pull(id("7"), 0, 100, { ip: "203.0.113.56" })).status, 200);
  await pool.query(
    "update cloud_sync_private.rate_events set requested_at = clock_timestamp() - interval '61 seconds'",
  );
  assert.equal((await pull(vault, 0, 100, options)).status, 200);
  assert.equal((await pool.query("select count(*)::int as n from cloud_sync_private.rate_events")).rows[0].n, 1);
});

test("only anon can execute the public RPCs, with no direct private access", async () => {
  const { rows } = await pool.query(`
    select role, has_schema_privilege(role, 'cloud_sync_private', 'USAGE') as schema_access,
      has_function_privilege(role, 'public.cloud_sync_pull(text,bigint,integer)', 'EXECUTE') as pull,
      has_function_privilege(role, 'public.cloud_sync_push(text,jsonb)', 'EXECUTE') as push,
      has_table_privilege(role, 'cloud_sync_private.manual_items', 'SELECT,INSERT,UPDATE,DELETE') as items,
      has_sequence_privilege(role, 'cloud_sync_private.manual_items_seq_seq', 'USAGE') as seq
    from unnest(array['anon', 'authenticated', 'service_role']) role
  `);
  for (const { role, ...access } of rows) {
    assert.deepEqual(access, {
      schema_access: false, pull: role === "anon", push: role === "anon", items: false, seq: false,
    });
  }
});

test("two concurrent pushes to one vault cannot publish a later seq before an earlier one commits", async () => {
  const vault = id("8");
  // An existing vault with distinct item IDs isolates the advisory commit-order
  // lock from the registration and item uniqueness constraints.
  const seed = (await push(vault, [op("seed")])).body.applied[0].seq;
  const first = await pool.connect();
  const second = await pool.connect();
  let pending;
  try {
    await first.query("begin");
    await second.query("begin");
    await setAnon(first, { "x-sync-auth": proof, "cf-connecting-ip": "192.0.2.8" });
    await setAnon(second, { "x-sync-auth": proof, "cf-connecting-ip": "192.0.2.9" });
    const statement = "select public.cloud_sync_push($1, $2::jsonb) as body";
    const started = await first.query(statement, [vault, JSON.stringify([op("first")])]);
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
    const early = started.rows[0].body.applied[0].seq;
    const late = finished.rows[0].body.applied[0].seq;
    assert.ok(early < late);
    const page = await pull(vault, seed, 1);
    assert.equal(page.body.next_since_seq, early);
    assert.equal((await pull(vault, early)).body.next_since_seq, late);
  } finally {
    await first.query("rollback");
    await pending?.catch(() => {});
    await second.query("rollback");
    first.release();
    second.release();
  }
});
