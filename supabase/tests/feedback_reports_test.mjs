import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { after, before, test } from "node:test";
import { createRequire } from "node:module";

const pg = createRequire(import.meta.url)("pg");

const connectionString = process.env.FB017_TEST_DATABASE_URL;
const db = new URL(connectionString ?? "postgresql://localhost/invalid");
assert(
  ["127.0.0.1", "localhost"].includes(db.hostname) &&
    db.pathname === "/feedback_test",
  "Use a fresh loopback PostgreSQL database named feedback_test.",
);
const pool = new pg.Pool({ connectionString, max: 25 });
const migration = await readFile(
  new URL("../migrations/202611280001_feedback_reports.sql", import.meta.url),
  "utf8",
).catch((error) => {
  if (error.code === "ENOENT") assert.fail("FB-017 migration must exist");
  throw error;
});
const diagnosticsMigration = await readFile(
  new URL("../migrations/202611290001_feedback_diagnostics.sql", import.meta.url),
  "utf8",
);
const diagnosticsReadMigration = await readFile(
  new URL("../migrations/202611300001_feedback_diagnostics_card_and_read_rpc.sql", import.meta.url),
  "utf8",
);
const redactionMigration = await readFile(
  new URL("../migrations/202612040001_feedback_redaction_cloud_sync.sql", import.meta.url),
  "utf8",
);
const fixture = JSON.parse(await readFile(new URL(
  "../../study_assistant-1.1.0/local_app/test/fixtures/feedback_text_cases.json",
  import.meta.url,
)));
const recoveryCases = JSON.parse(await readFile(new URL(
  "../../study_assistant-1.1.0/local_app/test/fixtures/recovery_code_cases.json",
  import.meta.url,
)));
const timingDiagnostics = JSON.stringify(JSON.parse(await readFile(new URL(
  "../../study_assistant-1.1.0/local_app/test/fixtures/sync_diagnostics_w8.json",
  import.meta.url,
))));
const verificationEnums = JSON.parse(await readFile(new URL(
  "../../study_assistant-1.1.0/local_app/test/fixtures/sync_diagnostics_verification_enums.json",
  import.meta.url,
)));

const sql = (text, values) => pool.query(text, values);
const stateOf = async (id) =>
  (await sql("select notification_state from public.feedback_reports where report_id=$1", [id])).rows[0]
    .notification_state;

before(async () => {
  assert.equal((await sql("show server_version_num")).rows[0].server_version_num.slice(0, 2), "16");
  assert.equal((await sql("select to_regclass('public.feedback_reports') as prior")).rows[0].prior, null);
  await sql(await readFile(new URL("./local_prerequisites.sql", import.meta.url), "utf8"));
  for (const sqlMigration of [migration, diagnosticsMigration, diagnosticsReadMigration]) {
    await sql(process.env.FB017_TEST_WITHOUT_LOCK === "1"
      ? sqlMigration.replace("perform pg_advisory_xact_lock(73017, 1);",
        "perform pg_sleep(0);")
      : sqlMigration);
  }
  await sql(redactionMigration);
  await sql(redactionMigration);
});
after(() => pool.end());

const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
function reportId(n) {
  let suffix = "";
  for (let i = 0; i < 8; i++) {
    suffix = alphabet[n % 32] + suffix;
    n = Math.floor(n / 32);
  }
  return "RPT-261128-" + suffix;
}

async function asRole(role, command, args = [], { key, ip, isolation = "read committed" } = {}) {
  const client = await pool.connect();
  try {
    await client.query("begin isolation level " + isolation);
    await client.query("set local role " + role);
    await client.query("select set_config('request.headers', $1, true)", [
      JSON.stringify({ "cf-connecting-ip": ip, "x-feedback-submission-key": key }),
    ]);
    const result = await client.query(command, args);
    await client.query("commit");
    return result.rows;
  } catch (error) {
    await client.query("rollback");
    throw error;
  } finally {
    client.release();
  }
}

const baseFields = {
  category: "other", problem: "合成反馈 🙂", steps: "第一步\n第二步", contact: "",
  app_version: "1.93.2", build_code: 138, platform: "android",
  os_version: "Android 15", channel: "in_app",
};
function insert(n, { key = n, ip = "192.0.2.1", fields = {}, extra = "", copies = 1 } = {}) {
  const values = { report_id: reportId(n), ...baseFields, ...fields };
  const indices = Object.keys(values).map((_, i) => "$" + (i + 1));
  return asRole("anon", "insert into public.feedback_reports (" +
    Object.keys(values).join(",") + ") values " +
    Array(copies).fill("(" + indices.join(",") + ")").join(",") + " " + extra,
    Object.values(values), { key: key.toString(16).padStart(64, "0"), ip });
}
const failure = (code, message) => ({ code, ...(message ? { message } : {}) });

test("closed by default and read-only keepalive continues to work", async () => {
  await assert.rejects(insert(1), failure("PT503", "feedback_unavailable"));
  const [{ ping }] = await asRole("anon", "select public.keepalive_ping() as ping");
  assert.equal(ping.service, "chaoxing-journal-feedback");
  assert.equal(ping.ok, true);
  assert.match(ping.server_time_utc, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
  await sql("update feedback_private.ingress set enabled=true where singleton");
  await insert(1);
});

test("only anon can insert whitelisted fields, no changes through reads/upserts/RPC", async () => {
  for (const statement of [
    "select * from public.feedback_reports",
    "update public.feedback_reports set status='resolved'",
    "delete from public.feedback_reports",
    "select public.feedback_claim_notification('RPT-261128-AAAAAAAB')",
    "select public.feedback_finish_notification('RPT-261128-AAAAAAAB','sent')",
    "select public.feedback_read_reports()",
    "select * from feedback_private.accepted",
  ]) {
    await assert.rejects(asRole("anon", statement), failure("42501"));
    await assert.rejects(asRole("authenticated", statement), failure("42501"));
  }
  await assert.rejects(asRole("authenticated",
    "insert into public.feedback_reports (report_id) values ('RPT-261128-AAAAAAAB')"),
    failure("42501"));
  for (const [column, value] of Object.entries({
    status: "resolved", fb_ref: "FB-017", maintainer_note: "synthetic",
    created_at: "2026-11-28", updated_at: "2026-11-28", notification_state: "sent",
    notification_updated_at: "2026-11-28", submission_key_hash: "\\x00",
  })) {
    await assert.rejects(insert(2, { fields: { [column]: value } }), failure("42501"));
  }
  await assert.rejects(insert(2, { extra: "returning report_id" }), failure("42501"));
  await assert.rejects(insert(2, { extra: "on conflict(report_id) do update set problem=excluded.problem" }),
    failure("42501"));
  assert.deepEqual((await sql(
    "select status, fb_ref, maintainer_note, notification_state, octet_length(submission_key_hash) as hash_size from public.feedback_reports",
  )).rows, [{ status: "new", fb_ref: null, maintainer_note: "", notification_state: "pending", hash_size: 32 }]);
});

test("retry must match the key and the complete payload before confirming delivery", async () => {
  await assert.rejects(insert(1), failure("PT409", "feedback_already_received"));
  await assert.rejects(insert(1, { key: 2 }), failure("PT409", "feedback_report_id_conflict"));
  await assert.rejects(insert(1, { fields: { steps: "edited" } }),
    failure("PT409", "feedback_submission_conflict"));
  await assert.rejects(insert(2, { key: 1 }), failure("PT409", "feedback_submission_conflict"));
  assert.equal((await sql("select count(*)::int as n from feedback_private.accepted")).rows[0].n, 1);
  assert.equal((await sql("select count(*)::int as n from net.test_queue")).rows[0].n, 1);
});

test("a rollback of a bulk insert never acknowledges its uncommitted first row", async () => {
  await assert.rejects(insert(5, { copies: 2 }), failure("PT409", "feedback_submission_conflict"));
  assert.equal((await sql(
    "select count(*)::int as n from public.feedback_reports where report_id=$1",
    [reportId(5)],
  )).rows[0].n, 0);
});

test("cross-client sensitivity cases, validation and UTF-8 code point limits", async () => {
  for (const [name, input, expected] of fixture) {
    assert.equal((await sql("select feedback_private.has_sensitive_text($1) as found", [input])).rows[0]
      .found, expected, name);
    if (expected) {
      await assert.rejects(insert(3, { fields: { problem: input } }),
        failure("PT422", "feedback_sensitive_content"), name);
    }
  }
  for (const fields of [
    { category: "invalid" }, { problem: " " }, { problem: "🙂".repeat(2001) },
    { steps: "字".repeat(2001) }, { contact: "字".repeat(121) },
    { os_version: "字".repeat(161) }, { os_version: "Android\n15" },
    { channel: "web" }, { build_code: 1000000 }, { app_version: "1.2" },
  ]) {
    await assert.rejects(insert(4, { fields }), failure("PT422", "feedback_invalid_fields"));
  }
  await assert.rejects(insert(4, { ip: "192.0.2.1, 192.0.2.2" }),
    failure("PT503", "feedback_unavailable"));
  await insert(4, { fields: { problem: "🙂".repeat(2000) } });
});

async function parallel(ids, opts) {
  const samples = await Promise.allSettled(ids.map((id) => insert(id, opts(id))));
  for (const result of samples) {
    if (result.status === "rejected") {
      assert.equal(result.reason.code, "PT429", result.reason.message);
    }
  }
  return samples.filter((result) => result.status === "fulfilled").length;
}

test("concurrent intake enforces both windows and groups IPv6 by prefix", async () => {
  const range = (start, count) => Array.from({ length: count }, (_, i) => start + i);
  const ageWindow = () => sql(
    "update feedback_private.accepted set accepted_at=accepted_at - interval '61 seconds'",
  );
  await sql("truncate feedback_private.accepted");
  assert.equal(await parallel(range(100, 8), (n) => ({ ip: "2001:db8:1:2::" + n })), 3);
  for (let batch = 0; batch < 3; batch++) {
    await ageWindow();
    assert.equal(await parallel(range(120 + batch * 8, 8), () => ({ ip: "2001:db8:1:2::2" })), 3);
  }
  await ageWindow();
  await assert.rejects(insert(160, { ip: "2001:db8:1:2::3" }), failure("PT429"));
  await sql("update feedback_private.accepted set accepted_at=clock_timestamp()-interval '1 hour'");
  await insert(160, { ip: "2001:db8:1:2::3" });
  assert.equal((await sql("select count(*)::int as n from feedback_private.accepted")).rows[0].n, 1);

  await sql("truncate feedback_private.accepted");
  for (let batch = 0; batch < 6; batch++) {
    assert.equal(await parallel(range(200 + batch * 30, 24),
      (n) => ({ ip: "2001:db8:" + n + "::1" })), 20);
    await ageWindow();
  }
  await assert.rejects(insert(400, { ip: "2001:db8:400::1" }), failure("PT429"));
  await sql("update feedback_private.accepted set accepted_at=clock_timestamp()-interval '1 hour'");
  await insert(400, { ip: "2001:db8:400::1" });
});

test("only one notifier claims a report and queue contains only signed metadata", async () => {
  const id = reportId(1);
  const [{ headers, body }] = (await sql(
    "select headers,body from net.test_queue where headers->>'x-feedback-report-id'=$1", [id],
  )).rows;
  assert.deepEqual(body, {});
  assert.deepEqual(Object.keys(headers).sort(), [
    "Content-Type", "x-feedback-issued-at", "x-feedback-report-id", "x-feedback-webhook-signature",
  ]);
  const { createHmac } = await import("node:crypto");
  assert.equal(headers["x-feedback-webhook-signature"], createHmac("sha256", Buffer.alloc(32, 2))
    .update(id + "." + headers["x-feedback-issued-at"]).digest("hex"));
  const claims = await Promise.all(Array.from({ length: 8 }, () =>
    asRole("service_role", "select public.feedback_claim_notification($1) as report", [id])));
  const reports = claims.map(([{ report }]) => report).filter(Boolean);
  assert.equal(reports.length, 1);
  assert.deepEqual(Object.keys(reports[0]).sort(), [
    ...Object.keys(baseFields), "report_id", "created_at", "diagnostics_length",
  ].sort());
  assert.equal(reports[0].diagnostics_length, 0);
  assert.equal(Object.hasOwn(reports[0], "diagnostics"), false);
  assert.equal(await stateOf(id), "sending");
  await assert.rejects(asRole("service_role", "select * from public.feedback_reports"), failure("42501"));
  await asRole("service_role", "select public.feedback_finish_notification($1,'sent')", [id]);
  const [{ saved }] = await asRole("service_role", "select public.feedback_finish_notification($1,'failed') as saved", [id]);
  assert.equal(saved, false);
  assert.equal(await stateOf(id), "sent");
  await sql("update public.feedback_reports set status='triaged' where report_id=$1", [id]);
  assert.equal((await sql("select count(*)::int as n from net.test_queue where headers->>'x-feedback-report-id'=$1", [id])).rows[0].n, 1);
});

test("enqueue failure leaves the accepted report pending with no extra queue row", async () => {
  await sql("alter table net.test_queue add constraint test_reject check (false) not valid");
  try {
    await insert(401, { ip: "192.0.2.41" });
    assert.equal(await stateOf(reportId(401)), "pending");
    assert.equal((await sql("select count(*)::int as n from net.test_queue where headers->>'x-feedback-report-id'=$1",
      [reportId(401)])).rows[0].n, 0);
  } finally {
    await sql("alter table net.test_queue drop constraint test_reject");
  }
});

test("diagnostics reject private data while scrubbed text and ordinary contact pass", async () => {
  const ip = "192.0.2.43";
  for (const diagnostics of [
    "contact fixture@example.test",
    "phone 13800138000",
    "Bearer abc",
    'Authorization": "sample"',
    'Cookie": "sample"',
    "Set-Cookie: sample",
    "token: sample",
    "secret = sample",
    "apikey: sample",
    "session: sample",
    "https://downloads.example.test/files?download=1&signature=sample",
    "downloads.example.test/files?X-Amz-Signature=sample",
    "downloads.example.test/files?%74oken=sample",
    "downloads.example.test/files?%73%69%67=sample",
    "https://downloads.example.test/files?%74oken=sample",
    "https://downloads.example.test/files",
    "sync\u200b failed",
  ]) {
    await assert.rejects(insert(403, { ip, fields: { diagnostics } }),
      failure("PT422", "feedback_sensitive_content"), diagnostics);
  }
  const diagnostics = "sync: [REDACTED]\ncontact f***@*** phone 138****8000\nexample.test/files";
  await insert(403, { ip, fields: { diagnostics, contact: "fixture@example.test" } });
  await assert.rejects(insert(403, { ip, fields: { diagnostics, contact: "fixture@example.test" } }),
    failure("PT409", "feedback_already_received"));
});

test("validates and deduplicates diagnostics and gives disclosed builds the full claim text", async () => {
  const ip = "192.0.2.42";
  const n = 402;
  for (const diagnostics of [null, "🙂".repeat(4501)]) {
    await assert.rejects(insert(n, { ip, fields: { diagnostics } }),
      failure("PT422", "feedback_invalid_fields"));
  }
  for (const diagnostics of ["UID=fixture", "Bearer synthetic.token_123",
    "同步失败\u000b", "https://chaoxing.com/?enc=fixture"]) {
    await assert.rejects(insert(n, { ip, fields: { diagnostics } }),
      failure("PT422", "feedback_sensitive_content"));
  }
  const diagnostics = "🙂".repeat(4500);
  const fields = { build_code: 151, app_version: "1.95.1", diagnostics };
  await insert(n, { ip, fields });
  await assert.rejects(insert(n, { ip, fields }),
    failure("PT409", "feedback_already_received"));
  await assert.rejects(insert(n, { ip, fields: { ...fields, diagnostics: "" } }),
    failure("PT409", "feedback_submission_conflict"));
  const [{ report }] = await asRole("service_role",
    "select public.feedback_claim_notification($1) as report", [reportId(n)]);
  assert.equal(report.diagnostics_length, 4500);
  assert.equal(report.diagnostics, diagnostics);
  assert.equal(Object.hasOwn(report, "submission_key_hash"), false);

  const oldNumber = 404;
  await insert(oldNumber, { ip, fields: { app_version: "1.95.0", build_code: 150, diagnostics } });
  const [{ report: oldReport }] = await asRole("service_role",
    "select public.feedback_claim_notification($1) as report", [reportId(oldNumber)]);
  assert.equal(oldReport.diagnostics_length, 4500);
  assert.equal(Object.hasOwn(oldReport, "diagnostics"), false);
  assert.equal(await stateOf(reportId(oldNumber)), "sending");
});

test("service read RPC filters, sorts and limits explicit fields without changing delivery state", async () => {
  const read = async (params = []) => {
    const args = params.map((_, i) => "$" + (i + 1)).join(",");
    const [{ reports }] = await asRole("service_role",
      "select public.feedback_read_reports(" + args + ") as reports", params);
    return reports;
  };
  await assert.rejects(asRole("service_role", "select diagnostics from public.feedback_reports"),
    failure("42501"));
  const diagnostics = "sync: [REDACTED]\ncontact f***@*** phone 138****8000\nexample.test/files";
  const id = reportId(403);
  const [report] = await read([id]);
  assert.deepEqual(Object.keys(report).sort(), [
    "report_id", "category", "status", "fb_ref", "maintainer_note", "problem", "steps",
    "app_version", "build_code", "platform", "os_version", "channel", "diagnostics",
    "diagnostics_length", "notification_state", "created_at", "updated_at",
  ].sort());
  assert.equal(report.report_id, id);
  assert.equal(report.build_code, baseFields.build_code);
  assert.equal(report.diagnostics, diagnostics);
  assert.equal(report.diagnostics_length, diagnostics.length);
  assert.equal(report.notification_state, "pending");
  assert.equal(await stateOf(id), "pending");
  assert.deepEqual(await read([id, "triaged"]), []);
  assert.deepEqual(await read([reportId(405)]), []);
  assert.equal((await read()).length, 10);
  assert.equal((await read([null, null, 50])).length, 50);

  const filteredIds = [id, reportId(402), reportId(404)];
  await sql("update public.feedback_reports set status='planned', "
    + "created_at='2026-11-30T00:00:00Z'::timestamptz + array_position($1::text[], report_id) * interval '1 second' "
    + "where report_id=any($1)", [filteredIds]);
  const latestPlanned = await read([null, "planned", 2]);
  assert.deepEqual(latestPlanned.map((row) => row.report_id), [reportId(404), reportId(402)]);
  assert.equal(latestPlanned[0].diagnostics, "🙂".repeat(4500));

  for (const [args, reason] of [
    [["RPT-261128-AAAAAAAA\n"], "feedback_invalid_report_id"],
    [["RPT-261128-IIIIIIII"], "feedback_invalid_report_id"],
    [[null, "invalid"], "feedback_invalid_status"],
    ...[0, 51, null].map((limit) => [[null, null, limit], "feedback_invalid_limit"]),
  ]) await assert.rejects(read(args), failure("PT422", reason));
});

test("feedback guards share the recovery-code boundaries and accept structural diagnostics", async () => {
  for (const [index, [name, value, recovery, sensitive]] of recoveryCases.entries()) {
    const { rows: [checks] } = await sql(`
      select feedback_private.has_recovery_code($1) as recovery,
             feedback_private.has_sensitive_text($1) as sensitive
    `, [value]);
    assert.deepEqual(checks, { recovery, sensitive }, name);
    if (sensitive) {
      await assert.rejects(insert(2000 + index, {
        ip: "192.0.2.70", fields: { problem: value },
      }), failure("PT422", "feedback_sensitive_content"), name);
    }
  }
  await sql("truncate feedback_private.accepted");
  const dateInput = recoveryCases.find(([name]) => name.startsWith("54 digits"))[1];
  await insert(2100, { fields: { problem: dateInput, diagnostics: timingDiagnostics } });
  const { rows: [result] } = await sql(`
    select diagnostics, feedback_private.has_sensitive_diagnostics(diagnostics) as sensitive
      from public.feedback_reports where report_id=$1
  `, [reportId(2100)]);
  assert.deepEqual(result, { diagnostics: timingDiagnostics, sensitive: false });
});

test("the shared verification enum values pass server-side diagnostic redaction", async () => {
  const base = JSON.parse(timingDiagnostics).probes.verify9010;
  for (const [field, examples] of Object.entries(verificationEnums)) {
    for (const example of examples) {
      const payload = JSON.stringify({ probes: { verify9010: { ...base, [field]: example } } });
      const { rows: [{ sensitive }] } = await sql(
        "select feedback_private.has_sensitive_diagnostics($1) as sensitive",
        [payload],
      );
      assert.equal(sensitive, false, `${field}=${example}`);
    }
  }
});
