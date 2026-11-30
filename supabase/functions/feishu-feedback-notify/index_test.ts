import {
  buildCard,
  classifyFeishuResponse,
  createHandler,
  feishuSign,
  type Report,
  validSignature,
} from "./index.ts";
import { deepStrictEqual, equal, match, ok } from "node:assert/strict";
import { createHmac } from "node:crypto";

const now = 1795824000000;
const seconds = String(now / 1000);
const reportId = "RPT-261128-7K3M5T8Q";
const eventSecret = "02".repeat(32);
const robotSecret = "synthetic-robot";
const report: Report = {
  report_id: reportId, category: "sync", problem: "<b>{{example}}</b> 🙂",
  steps: "", contact: "", app_version: "1.93.2", build_code: 138,
  platform: "android", os_version: "Android 15", channel: "in_app",
  created_at: "2026-11-28T00:00:00Z",
};
function event(id = reportId, time = seconds, signedId = id) {
  const signature = createHmac("sha256", Buffer.from(eventSecret, "hex"))
    .update(signedId + "." + time).digest("hex");
  return new Request("https://isolation.invalid", {
    method: "POST",
    headers: {
      "x-feedback-report-id": id, "x-feedback-issued-at": time,
      "x-feedback-webhook-signature": signature,
    },
  });
}

function setup({
  feishu = () => Response.json({ code: 0 }),
  claimed = () => Response.json(report),
  finished = () => Response.json(true),
  envOverrides = {},
} = {}) {
  const env: Record<string, string> = {
    FEEDBACK_EVENT_HMAC: eventSecret,
    SUPABASE_URL: "https://fixture.supabase.co",
    SUPABASE_SECRET_KEYS: JSON.stringify({ "feedback_notifier": "sb_secret_fixture" }),
    FEISHU_WEBHOOK_URL: "https://open.feishu.cn/open-apis/bot/v2/hook/synthetic",
    FEISHU_WEBHOOK_SECRET: robotSecret,
    ...envOverrides,
  };
  const calls: Array<{ url: string; args: Record<string, unknown>; init: RequestInit }> = [];
  const logs: unknown[][] = [];
  const handler = createHandler({
    env: (key) => env[key], now: () => now,
    logger: { warn: (...args) => logs.push(args), error: (...args) => logs.push(args) },
    fetcher: async (input, init) => {
      const url = String(input);
      if (!init?.signal || init.redirect !== "error") throw new Error("Unbounded request");
      calls.push({ url, args: JSON.parse(String(init.body)), init });
      if (url.includes("/feedback_claim_notification")) return claimed();
      if (url.includes("/feedback_finish_notification")) return finished();
      return feishu();
    },
  });
  return { handler, calls, logs };
}

Deno.test("SQL event HMAC and Feishu signature match independent vectors", async () => {
  const sig = createHmac("sha256", Buffer.from(eventSecret, "hex"))
    .update(reportId + "." + seconds).digest("hex");
  equal(await validSignature(reportId + "." + seconds, sig, eventSecret), true);
  equal(await validSignature(reportId + "." + seconds, sig, "01".repeat(32)), false);
  equal(await feishuSign(seconds, robotSecret), createHmac("sha256", seconds + "\n" + robotSecret)
    .update("").digest("base64"));
});

Deno.test("invalid events and incomplete config never claim", async () => {
  const { handler, calls } = setup();
  for (const badEvent of [
    event("RPT-261128-AAAAAAAA", seconds, reportId),
    event(reportId, String(Number(seconds) - 301)),
    event(reportId, String(Number(seconds) + 301)),
    event("malformed"),
  ]) equal((await handler(badEvent)).status, 401);
  equal((await handler(new Request("https://isolation.invalid"))).status, 405);
  equal(calls.length, 0);
  const missing = setup({ envOverrides: { FEISHU_WEBHOOK_SECRET: "" } });
  equal((await missing.handler(event())).status, 503);
  equal(missing.calls.length, 0);
});

Deno.test("one claimed event sends one signed card and finalizes only its receipt", async () => {
  let accepted = false;
  const { handler, calls, logs } = setup({
    claimed: () => {
      if (accepted) return Response.json(null);
      accepted = true;
      return Response.json(report);
    },
  });
  const results = await Promise.all([handler(event()), handler(event())]);
  deepStrictEqual(results.map((r) => r.status), [204, 204]);
  const messages = calls.filter(({ url }) => url.startsWith("https://open.feishu.cn/"));
  equal(messages.length, 1);
  const { args, init } = messages[0];
  equal(args.timestamp, seconds);
  equal(args.sign, await feishuSign(seconds, robotSecret));
  equal(args.msg_type, "interactive");
  equal(new Headers(init.headers).has("apikey"), false);
  const finishes = calls.filter(({ url }) => url.endsWith("/feedback_finish_notification"));
  deepStrictEqual(finishes[0].args, { p_report_id: reportId, p_state: "sent" });
  equal(new Headers(finishes[0].init.headers).has("Authorization"), false);
  deepStrictEqual(logs, []);
});

Deno.test("pure text card preserves user text and UTF-8 limit blocks oversized requests", async () => {
  const card = buildCard(report, "https://supabase.com/dashboard/project/fixture/editor");
  const [text, button] = card.body.elements;
  ok(text.tag === "div");
  equal(text.text.tag, "plain_text");
  match(text.text.content, /<b>\{\{example\}\}<\/b>/);
  equal(button.tag, "button");
  const largest = { ...report, problem: "🙂".repeat(2000), steps: "🙂".repeat(2000),
    contact: "🙂".repeat(120), os_version: "🙂".repeat(160) };
  const allowed = setup({ claimed: () => Response.json(largest) });
  equal((await allowed.handler(event())).status, 204);
  const outgoing = allowed.calls.find(({ url }) => url.startsWith("https://open.feishu.cn/"))!;
  equal(new TextEncoder().encode(String(outgoing.init.body)).length < 20000, true);
  const oversized = setup({ claimed: () => Response.json({ ...largest, os_version: "🙂".repeat(5000) }) });
  equal((await oversized.handler(event())).status, 502);
  equal(oversized.calls.length, 2);
  equal(oversized.calls[1].args.p_state, "failed");
});

Deno.test("signed webhook byte budget includes JSON escaping, metadata and full Unicode code points", async () => {
  const message = "🙂".repeat(1997) + '"\\字';
  const diagnostics = '🙂"\\\t字\n'.repeat(750);
  const documentedReport = {
    ...report, build_code: 151, problem: message, steps: message, diagnostics,
    diagnostics_length: [...diagnostics].length,
  };
  const { handler, calls } = setup({
    claimed: () => Response.json(documentedReport),
    envOverrides: {
      FEEDBACK_DASHBOARD_TABLE_URL: "https://supabase.com/dashboard/project/fixture/editor",
    },
  });
  equal((await handler(event())).status, 204);
  const outgoing = calls.filter(({ url }) => url.startsWith("https://open.feishu.cn/"));
  equal(outgoing.length, 1);
  const body = String(outgoing[0].init.body);
  const size = new TextEncoder().encode(body).length;
  ok(size <= 18_500 && size > 18_495);
  const [main, panel, button] = JSON.parse(body).card.body.elements;
  ok(main.text.content.includes("问题：" + message));
  ok(main.text.content.includes("复现步骤：" + message));
  equal(button.tag, "button");
  const content = panel.elements[0].text.content as string;
  const notice = "\n…（飞书单卡长度受限已截断，完整日志请凭回执号查 Supabase）";
  ok(content.endsWith(notice));
  const prefix = content.slice(0, -notice.length);
  ok(prefix.length > 0 && prefix.length < diagnostics.length);
  ok(diagnostics.startsWith(prefix));
  ok(!/\p{Cs}/u.test(prefix));
  equal(calls.at(-1)?.args.p_state, "sent");
});

Deno.test("escaped oversized base keeps both fields and the receipt lookup hint", async () => {
  // Simulate an unexpectedly escape-heavy RPC result. Today's insert guard rejects C0
  // controls other than tab and LF, independent of the notifier's byte protection.
  const escaped = "\u001f".repeat(1998);
  for (const diagnostics of ["", "近 24 小时运行日志\n2026-11-28T00:00:00Z [bg/error] clock 9010"]) {
    const { handler, calls } = setup({
      claimed: () => Response.json({
        ...report, build_code: 151, problem: "问题字" + escaped, steps: "步骤字" + escaped,
        diagnostics, diagnostics_length: [...diagnostics].length,
      }),
    });
    equal((await handler(event())).status, 204);
    equal(calls.length, 3);
    const wire = String(calls[1].init.body);
    ok(new TextEncoder().encode(wire).length <= 18_500);
    const elements = JSON.parse(wire).card.body.elements;
    equal(elements.length, 1);
    match(elements[0].text.content, /问题：问题字\u001f+/);
    match(elements[0].text.content, /复现步骤：步骤字\u001f+/);
    match(elements[0].text.content, /完整反馈请凭回执号查 Supabase/);
    equal(elements[0].text.content.includes("9010"), Boolean(diagnostics));
    equal(calls[2].args.p_state, "sent");
  }
});

Deno.test("Feishu replies distinguish refusal from an unknown delivery", async () => {
  for (const [status, body, state] of [
    [200, { code: 0 }, "sent"],
    [200, { StatusCode: 0 }, "sent"],
    [200, { code: 11232 }, "failed"],
    [200, "malformed", "unknown"],
    [200, { code: 0, StatusCode: 11232 }, "unknown"],
    [200, { code: "0" }, "unknown"],
    [429, {}, "failed"],
    [503, { code: 11232 }, "unknown"],
  ] as const) {
    equal(await classifyFeishuResponse(typeof body === "string"
      ? new Response(body, { status })
      : Response.json(body, { status })), state);
  }
});

Deno.test("Feishu timeout is unknown; claim and write-back failure stay trackable", async () => {
  const timeout = setup({ feishu: () => { throw new DOMException("synthetic", "TimeoutError"); } });
  equal((await timeout.handler(event())).status, 502);
  equal(timeout.calls.filter(({ url }) => url.startsWith("https://open.feishu.cn/")).length, 1);
  equal(timeout.calls.at(-1)?.args.p_state, "unknown");
  deepStrictEqual(timeout.logs, [["feedback_notification_unconfirmed", reportId, "unknown"]]);

  const claimFailure = setup({ claimed: () => new Response("ignored", { status: 503 }) });
  equal((await claimFailure.handler(event())).status, 502);
  equal(claimFailure.calls.length, 1);
  const finishFailure = setup({ finished: () => Response.json(false) });
  equal((await finishFailure.handler(event())).status, 502);
  equal(finishFailure.calls.length, 3);
  deepStrictEqual(finishFailure.logs, [["feedback_notification_tracking_error", reportId]]);
});
