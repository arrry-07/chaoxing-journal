import { deepStrictEqual, equal, match, doesNotMatch, ok } from "node:assert/strict";
import {
  buildCard, type Report, summarizeDiagnostics, truncateUtf8ByCodePoints,
} from "../functions/feishu-feedback-notify/index.ts";

const report: Report = {
  report_id: "RPT-261129-7K3M5T8Q",
  category: "sync",
  problem: "合成问题",
  steps: "",
  contact: "",
  app_version: "1.93.2",
  build_code: 138,
  platform: "android",
  os_version: "Android 15",
  channel: "in_app",
  created_at: "2026-11-29T00:00:00Z",
};

const diagnostics = [
  "同步结构摘要",
  JSON.stringify({
    syncPhase: "partial",
    syncScope: "current",
    issueGroups: [{ stage: "courseList", kind: "network", httpStatuses: [503, 503] }],
    sources: [{ reasonCodes: ["collectionDeferred"] }],
    courseListShape: {
      httpStatus: 301, isRedirect: true, payloadType: "html",
      rawListLength: 1, parsedCount: 0, rejectedCount: 1,
    },
    ignored: "合成内部字段",
  }),
  "",
  "近 24 小时运行日志",
  "2026-11-29T04:00:00.000Z [bg/error] sync 9010 <at id='all'>**bad**</at>",
  "2026-11-29T03:00:00.000Z [fg/warn] sync " + "🙂".repeat(130),
  "2026-11-29T02:00:00.000Z [bg/error] sync another",
  "2026-11-29T01:00:00.000Z [fg/warn] sync older",
].join("\n");

Deno.test("extracts structural errors and newest warnings in the actual app export format", () => {
  const summary = summarizeDiagnostics(diagnostics);
  equal(summary.length, 6);
  match(summary[0], /阶段 partial.*范围 current/);
  match(summary[1], /courseList\/network.*collectionDeferred.*HTTP 503/);
  equal(summary[1].match(/503/g)?.length, 1);
  match(summary[2], /HTTP 301.*重定向.*载荷 html.*未解析到课程.*拒收 1 条/);
  match(summary[3], /04:00:00.*9010/);
  equal([...summary[4]].length, 120);
  ok(summary[4].endsWith("…"));
  doesNotMatch(summary.join("\n"), /older|合成内部字段/);
});

Deno.test("Feishu puts four summary lines above a closed plain-text diagnostic panel", () => {
  const card = buildCard({ ...report, build_code: 151, diagnostics }, "");
  const [message, panel] = card.body.elements;
  equal(card.schema, "2.0");
  ok(message.tag === "div");
  equal(message.text.tag, "plain_text");
  const summary = message.text.content.split("\n关键诊断摘要\n")[1];
  deepStrictEqual(summary.split("\n"), summarizeDiagnostics(diagnostics).slice(0, 4));
  doesNotMatch(message.text.content, /合成内部字段/);
  ok(panel.tag === "collapsible_panel");
  equal(panel.expanded, false);
  equal(panel.header.title.tag, "plain_text");
  match(panel.header.title.content, /展开脱敏诊断日志/);
  deepStrictEqual(panel.elements, [{ tag: "div", text: { tag: "plain_text", content: diagnostics } }]);
});

Deno.test("clipped JSON still yields the available recent error or the first three nonempty lines", () => {
  deepStrictEqual(summarizeDiagnostics(
    '同步结构摘要\n{"syncPhase":\n…（已截断）\n\n近 24 小时运行日志\n' +
    "2026-11-29T04:00:00.000Z [fg/warn] sync unstable",
  ), ["2026-11-29T04:00:00.000Z [fg/warn] sync unstable"]);
  deepStrictEqual(summarizeDiagnostics("\nfirst\n\nsecond\r\nthird\nfourth"), ["first", "second", "third"]);
  deepStrictEqual(summarizeDiagnostics(""), []);
});

Deno.test("UTF-8 truncation retains complete Chinese characters and emoji", () => {
  deepStrictEqual(truncateUtf8ByCodePoints("中🙂x", 2), { text: "", truncated: true });
  deepStrictEqual(truncateUtf8ByCodePoints("中🙂x", 6), { text: "中", truncated: true });
  deepStrictEqual(truncateUtf8ByCodePoints("中🙂x", 7), { text: "中🙂", truncated: true });
  deepStrictEqual(truncateUtf8ByCodePoints("中🙂x", 8), { text: "中🙂x", truncated: false });
});

Deno.test("legacy claims show only diagnostic length and empty attachments have no panel", () => {
  const [oldMessage] = buildCard(report, "").body.elements;
  const [emptyMessage] = buildCard({ ...report, diagnostics_length: 0, diagnostics: "" }, "").body.elements;
  const legacyElements = buildCard({ ...report, diagnostics_length: 178 }, "").body.elements;
  const [legacyMessage] = legacyElements;
  ok(oldMessage.tag === "div" && emptyMessage.tag === "div" && legacyMessage.tag === "div");
  match(oldMessage.text.content, /脱敏诊断：未附带/);
  equal(oldMessage.text.content, emptyMessage.text.content);
  equal(legacyElements.length, 1);
  match(legacyMessage.text.content, /脱敏诊断：已附带（约 178 字符，请打开反馈表查看）/);
  doesNotMatch(legacyMessage.text.content, /关键诊断摘要/);
});
