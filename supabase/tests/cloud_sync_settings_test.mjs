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
const coursework = (i) => "w-" + i.toString(16).padStart(40, "0");
const id = (byte) => byte.repeat(64);
const proof = id("a");
const envelope = { v: 1, alg: "AES-256-GCM", n: "A".repeat(16), c: "eA==", t: "A".repeat(22) + "==" };

const op = (entry_id, expected_version = 0, deleted = false, encrypted = envelope) =>
  ({ entry_id, expected_version, deleted, envelope: encrypted });

const pins = (version = 0, device = "a") => Array.from({ length: 39 }, (_, i) =>
  op(i === 0 ? "pins" : `pins-${i}`, version, false,
    { ...envelope, c: Buffer.from(`${device}-${version}-${i}`).toString("base64") }));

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
  const migration = await readFile(new URL(
    "../migrations/202612040002_cloud_sync_settings_history_coursework.sql", import.meta.url,
  ), "utf8");
  await pool.query(migration);
  await pool.query(migration);
});
after(() => pool.end());

async function setAnon(client, headers) {
  await client.query("set local role anon");
  await client.query("select set_config('request.headers', $1, true)", [JSON.stringify(headers)]);
}

async function call({ vault, args, method, manual = false, v2 = false, auth = proof, ip = "192.0.2.1" }) {
  const client = await pool.connect();
  try {
    await client.query("begin");
    await setAnon(client, { "x-sync-auth": auth, "cf-connecting-ip": ip });
    const prefix = manual ? "public.cloud_sync_" : "public.cloud_sync_settings_";
    const { rows: [{ body }] } = await client.query(
      method === "pull"
        ? `select ${prefix}pull${v2 ? "_v2" : ""}($1, $2, $3) as body`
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

test("coursework-only first push registers the vault and old pull filters before pagination", async () => {
  const vault = "1d".repeat(32);
  const options = { ip: "192.0.2.20" };
  const first = await push(vault, [op(coursework(0))], options);
  assert.equal(first.status, 200);
  assert.deepEqual((await pull(vault, 0, 100, options)).body, {
    items: [], next_since_seq: 0, has_more: false,
  });
  const mixed = await push(vault, [op(course(10)), op(coursework(1)), op(course(11))], options);
  assert.equal(mixed.status, 200);
  const legacy = (await pull(vault, 0, 1, options)).body;
  assert.deepEqual(legacy.items.map((row) => row.entry_id), [course(10)]);
  assert.equal(legacy.has_more, true);
  const last = (await pull(vault, legacy.next_since_seq, 1, options)).body;
  assert.deepEqual(last.items.map((row) => row.entry_id), [course(11)]);
  assert.equal(last.has_more, false);
  const current = (await pull(vault, 0, 100, { ...options, v2: true })).body;
  assert.deepEqual(current.items.map((row) => row.entry_id),
    [coursework(0), course(10), coursework(1), course(11)]);
  assert.deepEqual(Object.keys(current.items[0]).sort(),
    ["deleted", "entry_id", "envelope", "seq", "version"]);
  assert.equal((await pull(vault, 0, 100, { ...options, v2: true, auth: null })).status, 401);
  assert.equal((await push(vault, [op("e-" + "0".repeat(40))], options)).status, 422);
});

test("coursework CAS identifies overwritten ciphertext, with exactly sixteen prior writes", async () => {
  const vault = "2d".repeat(32);
  const options = { ip: "192.0.2.21" };
  const entry = coursework(0);
  const first = op(entry, 0, false, { ...envelope, c: "YQ==" });
  assert.equal((await push(vault, [first], options)).status, 200);
  for (let version = 1; version <= 16; version++) {
    const next = op(entry, version, false, {
      ...envelope, c: Buffer.from("update-" + version).toString("base64"),
    });
    const ack = await push(vault, [next], options);
    assert.equal(ack.status, 200);
    if (version === 16) assert.deepEqual(await push(vault, [next], options), ack);
  }
  const old = await push(vault, [first], options);
  assert.equal(old.status, 409);
  assert.equal(old.body.conflicts[0].applied_earlier, true);
  assert.equal(Object.hasOwn(old.body.conflicts[0].current, "applied_earlier"), false);
  assert.equal(Object.hasOwn(old.body.conflicts[0].current, "recent_hashes"), false);
  assert.equal((await push(vault, [op(entry, 17, false, envelope)], options)).status, 200);
  const expired = await push(vault, [first], options);
  assert.equal(expired.status, 409);
  assert.equal(Object.hasOwn(expired.body.conflicts[0], "applied_earlier"), false);
});

test("pin history reports previous exact shards without writing a conflicted group", async () => {
  const vault = "3d".repeat(32);
  const options = { ip: "192.0.2.23" };
  const group = pins();
  assert.equal((await push(vault, group, options)).status, 200);
  assert.equal((await push(vault, pins(1), options)).status, 200);
  const before = (await pull(vault, 0, 100, options)).body;
  const replay = await push(vault, group.with(0, { ...group[0], envelope }), options);
  assertGroupConflict(replay, group, before.items);
  assert.equal(replay.body.conflicts[0].applied_earlier, undefined);
  assert.ok(replay.body.conflicts.slice(1).every((row) => row.applied_earlier === true));
  assert.deepEqual((await pull(vault, 0, 100, options)).body, before);
});

test("full coursework capacity rejects a mixed batch atomically and leaves old clients usable", async () => {
  const vault = "4d".repeat(32);
  const options = { ip: "192.0.2.24" };
  for (let first = 0; first < 2000; first += 50) {
    const batch = Array.from({ length: 50 }, (_, i) => op(coursework(first + i)));
    assert.equal((await push(vault, batch, options)).status, 200);
  }
  const rejected = await push(vault, [op(course(0)), op(coursework(2000))], options);
  assert.equal(rejected.status, 422);
  assert.deepEqual(rejected.body, { error: "cloud_sync_coursework_capacity" });
  assert.deepEqual((await pull(vault, 0, 100, options)).body.items, []);
  assert.equal((await push(vault, [op(course(0))], options)).status, 200);
  assert.equal((await push(vault, [op(coursework(0), 1)], options)).status, 200);
});

test("validation and conflict-only batches leave a missing vault unclaimed", async () => {
  const vault = id("1");
  assert.deepEqual((await pull(vault)).body, { items: [], next_since_seq: 0, has_more: false });
  const badIds = ["", "pins-39", "PINS", "c-" + "a".repeat(39), "c-" + "0".repeat(41),
    "c-" + "B".repeat(40), "c-" + "g".repeat(40), course(0) + "\n", 123];
  const badBatches = [[], ...badIds.map((entry) => [op(course(9)), op(entry)]),
    [op(course(9), 0, true)], [op(course(9), 0, "false")], [op(course(9), 0, null)],
    [op(course(9)), op(course(9))], [op(course(9), -1)], [op(course(9), 0, false, { ...envelope, v: 2 })],
    Array.from({ length: 51 }, (_, i) => op(course(i)))];
  for (const batch of badBatches) {
    const rejected = await push(vault, batch);
    assert.equal(rejected.status, 422);
    assert.deepEqual(rejected.body, { error: "cloud_sync_invalid_request" });
  }
  assert.equal((await push(vault, [op(course(9))], { auth: null })).status, 401);
  assert.equal((await push(vault, [op(course(9), 1)])).status, 409);
  const auth = id("b");
  const saved = await push(vault, [op(course(9))], { auth });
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
  assert.equal((await push(vault, [op(course(9), 0, false, fit)])).status, 200);
  const rejected = await push(vault, [op(course(0)), op(course(9), 1, false, { ...fit, c: fit.c + "AAAA" })]);
  assert.equal(rejected.status, 413);
  assert.deepEqual(rejected.body, { error: "cloud_sync_envelope_too_large" });
  assert.deepEqual((await pull(vault)).body.items.map((item) => item.entry_id), [course(9)]);
});

test("exact retries preserve version and seq; mixed conflicts commit independent edits", async () => {
  const vault = id("3");
  const initial = await push(vault, [op(course(9))]);
  const next = op(course(9), 1, false, { ...envelope, c: "eQ==" });
  const updated = await push(vault, [next]);
  const ack = updated.body.applied[0];
  assert.equal(ack.version, 2);
  assert.ok(ack.seq > initial.body.applied[0].seq);
  assert.deepEqual(await push(vault, [next]), updated);
  const mixed = await push(vault, [op(course(9), 1), op(course(0)), op(course(1), 7)]);
  assert.equal(mixed.status, 409);
  assert.deepEqual(mixed.body.conflicts, [
    { entry_id: course(9), current: { ...ack, deleted: false, envelope: next.envelope } },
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

test("2000 historical course IDs and 39 pins slots are independent", async () => {
  const vault = id("4");
  // The server cannot distinguish an encrypted empty override from any other payload.
  for (let first = 0; first < 2000; first += 50) {
    assert.equal((await push(vault, Array.from({ length: 50 }, (_, i) => op(course(first + i))))).status, 200);
  }
  assert.equal((await push(vault, pins())).body.applied.length, 39);
  const blocked = await push(vault, [op(course(0), 1), op(course(2000))]);
  assert.equal(blocked.status, 422);
  assert.deepEqual(blocked.body, { error: "cloud_sync_vault_capacity" });
  const update = await push(vault, [op(course(0), 1, false, { ...envelope, c: "eg==" })]);
  assert.deepEqual(update.body.applied.map(({ version }) => version), [2]);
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
      has_function_privilege(role, 'public.cloud_sync_settings_pull_v2(text,bigint,integer)', 'EXECUTE') as v2,
      has_function_privilege(role, 'cloud_sync_private.pull_settings_page(text,bigint,integer,boolean)', 'EXECUTE') as helper,
      has_table_privilege(role, 'cloud_sync_private.setting_items', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') as items,
      has_sequence_privilege(role, 'cloud_sync_private.setting_items_seq_seq', 'USAGE,SELECT,UPDATE') as seq
    from unnest(array['anon','authenticated','service_role']) role
  `);
  for (const { role, ...acl } of rows) {
    assert.deepEqual(acl, {
      pull: role === "anon", push: role === "anon", v2: role === "anon",
      helper: false, items: false, seq: false,
    });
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
    const started = await first.query("select public.cloud_sync_settings_push($1, $2::jsonb) as body", [vault, JSON.stringify(pins())]);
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
    assert.deepEqual((await pull(vault)).body.items.map((row) => row.entry_id), pins().map((op) => op.entry_id));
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

test("pin batches require all canonical IDs, no courses and one expected version", async () => {
  const vault = id("9");
  const group = pins();
  for (const invalid of [
    group.slice(1), [...group, op(course(0))], [...group.slice(1), op(course(0))],
    [...group.slice(1), group[1]], [...group.slice(1), op("pins", 1)],
    ...["pins-0", "pins-01", "pins-39", "pins-38x"].map((key) => [...group.slice(1), op(key)]),
  ]) {
    const response = await push(vault, invalid);
    assert.equal(response.status, 422);
    assert.deepEqual(response.body, { error: "cloud_sync_invalid_request" });
  }
  assert.deepEqual((await pull(vault)).body.items, []);
});

function assertGroupConflict(response, group, rows) {
  const current = new Map(rows.map((row) => [row.entry_id, row]));
  assert.equal(response.status, 409);
  assert.deepEqual(response.body.applied, []);
  assert.deepEqual(response.body.conflicts.length, 39);
  const expected = new Map(group.map(({ entry_id }) => [entry_id, current.get(entry_id) ?? null]));
  assert.deepEqual(new Map(response.body.conflicts.map((item) => [item.entry_id, item.current])), expected);
}

test("all pins advance together and only an exact group replay keeps every seq", async () => {
  const vault = id("a");
  const group = pins().reverse();
  assertGroupConflict(await push(vault, pins(1)), group, []);
  const initial = await push(vault, group);
  assert.equal(initial.status, 200);
  assert.deepEqual(initial.body.conflicts, []);
  assert.deepEqual(initial.body.applied.map((ack) => [ack.entry_id, ack.version]),
    group.map((item) => [item.entry_id, 1]));
  assert.deepEqual(await push(vault, group), initial);
  const rows = (await pull(vault)).body.items;
  const changed = group.with(19, { ...group[19], envelope });
  assertGroupConflict(await push(vault, changed), group, rows);
  assert.deepEqual((await pull(vault)).body.items, rows);
  const next = pins(1);
  const update = await push(vault, next);
  assert.equal(update.status, 200);
  assert.deepEqual(update.body.applied.map((ack) => [ack.entry_id, ack.version]),
    next.map((item) => [item.entry_id, 2]));
  assert.deepEqual(await push(vault, next), update);
});

test("partial or inconsistent stored groups conflict on all 39 without repair writes", async () => {
  const vault = id("b");
  assert.equal((await push(vault, pins())).status, 200);
  const before = (await pull(vault)).body.items;
  await pool.query("update cloud_sync_private.setting_items set version=2 where vault_id=$1 and entry_id='pins-18'", [vault]);
  const inconsistent = before.map((row) => row.entry_id === "pins-18" ? { ...row, version: 2 } : row);
  assertGroupConflict(await push(vault, pins(1)), pins(1), inconsistent);
  assert.deepEqual((await pull(vault)).body.items, inconsistent);
  await pool.query("delete from cloud_sync_private.setting_items where vault_id=$1 and entry_id='pins-18'", [vault]);
  const partial = before.filter((row) => row.entry_id !== "pins-18");
  for (const version of [0, 1]) {
    const group = pins(version);
    assertGroupConflict(await push(vault, group), group, partial);
    assert.deepEqual((await pull(vault)).body.items, partial);
  }
});

test("two devices racing on one pin revision produce one complete winner", async () => {
  const vault = id("c");
  assert.equal((await push(vault, pins())).status, 200);
  const groups = [pins(1, "left"), pins(1, "right")];
  const results = await Promise.all(groups.map((group, i) =>
    push(vault, group, { ip: "198.51.100." + (10 + i) })));
  assert.deepEqual(results.map((result) => result.status).sort(), [200, 409]);
  const winner = results.findIndex((result) => result.status === 200);
  const receipts = results[winner].body.applied;
  assert.deepEqual(receipts.map(({ entry_id, version }) => [entry_id, version]),
    groups[winner].map(({ entry_id }) => [entry_id, 2]));
  const rows = receipts.map((ack, i) => ({ ...ack, deleted: false, envelope: groups[winner][i].envelope }));
  assert.deepEqual((await pull(vault)).body.items, rows);
  assertGroupConflict(results[1 - winner], groups[1 - winner], rows);
});
