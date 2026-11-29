import { equal, match, doesNotMatch } from "node:assert/strict";
import { buildCard, type Report } from "../functions/feishu-feedback-notify/index.ts";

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

Deno.test("Feishu shows the attachment size without disclosing the diagnostic text", () => {
  const withDiagnostics = {
    ...report,
    diagnostics_length: 178,
    diagnostics: "synthetic-private-diagnostic",
  };
  const [message] = buildCard(withDiagnostics, "").body.elements;
  match(message.text.content, /脱敏诊断：已附带（约 178 字符）/);
  doesNotMatch(message.text.content, /synthetic-private-diagnostic/);
});

Deno.test("old notification payloads and empty attachments share the same summary", () => {
  const [oldMessage] = buildCard(report, "").body.elements;
  const [emptyMessage] = buildCard({ ...report, diagnostics_length: 0 }, "").body.elements;
  match(oldMessage.text.content, /脱敏诊断：未附带/);
  equal(oldMessage.text.content, emptyMessage.text.content);
});
