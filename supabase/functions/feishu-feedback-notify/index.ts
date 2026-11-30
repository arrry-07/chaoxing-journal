const encoder = new TextEncoder();
const webhookLimit = 20_000;
const cardBudget = 18_500;
const receiptPattern = /^RPT-[0-9]{6}-[A-HJ-NP-Z2-9]{8}$/;
const hexPattern = /^[0-9a-f]{64}$/;
const botUrlPattern = /^https:\/\/open\.feishu\.cn\/open-apis\/bot\/v2\/hook\/[A-Za-z0-9-]+$/;
const labels = {
  bug: "功能异常",
  sync: "同步异常",
  reminder: "提醒异常",
  feature: "体验建议",
  other: "其他",
} as const;

export interface Report {
  report_id: string;
  category: keyof typeof labels;
  problem: string;
  steps: string;
  contact: string;
  app_version: string;
  build_code: number;
  platform: string;
  os_version: string;
  channel: "in_app";
  created_at: string;
  diagnostics?: string;
  diagnostics_length?: number;
}

type Delivery = "sent" | "failed" | "unknown";

function decodeHex(value: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(value.match(/../g) ?? [], (pair) => Number.parseInt(pair, 16));
}

export async function validSignature(message: string, signature: string, secret: string) {
  if (!hexPattern.test(signature) || !hexPattern.test(secret)) return false;
  const key = await crypto.subtle.importKey(
    "raw", decodeHex(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"],
  );
  return crypto.subtle.verify("HMAC", key, decodeHex(signature), encoder.encode(message));
}

export async function feishuSign(timestamp: string, secret: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw", encoder.encode(timestamp + "\n" + secret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const bytes = new Uint8Array(await crypto.subtle.sign("HMAC", key, new Uint8Array()));
  return btoa(String.fromCharCode(...bytes));
}

function diagnosticObject(value: unknown): Record<string, unknown> | undefined {
  return value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : undefined;
}

function diagnosticLabels(value: unknown): string[] {
  return (Array.isArray(value) ? value : [value]).filter((item) =>
    (typeof item === "string" && /^[a-zA-Z0-9_.:+-]{1,80}$/.test(item)) ||
    (typeof item === "number" && Number.isInteger(item))
  ).map(String);
}

export function summarizeDiagnostics(diagnostics: string): string[] {
  const lines = diagnostics.split(/\r?\n/).map((line) => line.trim());
  const syncHeading = lines.indexOf("同步结构摘要");
  const logHeading = lines.indexOf("近 24 小时运行日志");
  let sync: Record<string, unknown> | undefined;
  if (syncHeading >= 0) {
    const json = lines.slice(syncHeading + 1, logHeading > syncHeading ? logHeading : undefined);
    try {
      sync = diagnosticObject(JSON.parse(json.join("\n")));
    } catch (error) {
      // The app may clip its own export before the closing JSON delimiter.
      if (!(error instanceof SyntaxError)) throw error;
    }
  }

  const summary: string[] = [];
  if (sync) {
    const phase = diagnosticLabels(sync.syncPhase)[0];
    const scope = diagnosticLabels(sync.syncScope)[0];
    const context = [phase && "阶段 " + phase, scope && "范围 " + scope].filter(Boolean);
    if (context.length) summary.push("同步：" + context.join(" · "));

    const groups = Array.isArray(sync.issueGroups) ? sync.issueGroups : [];
    const sources = Array.isArray(sync.sources) ? sync.sources : [];
    const kinds = new Set<string>();
    const reasons = new Set<string>();
    const statuses = new Set<string>();
    for (const row of groups) {
      const group = diagnosticObject(row);
      if (!group) continue;
      const kind = [diagnosticLabels(group.stage)[0], diagnosticLabels(group.kind)[0]]
        .filter(Boolean).join("/");
      if (kind) kinds.add(kind);
      for (const reason of diagnosticLabels(group.reasonCodes ?? group.reasonCode)) reasons.add(reason);
      for (const status of diagnosticLabels(group.httpStatuses ?? group.httpStatus)) statuses.add(status);
    }
    for (const row of sources) {
      for (const reason of diagnosticLabels(diagnosticObject(row)?.reasonCodes)) reasons.add(reason);
    }
    const signals = [
      ...[...kinds].slice(0, 2),
      ...[...reasons].slice(0, 2),
      ...[...statuses].slice(0, 2).map((code) => "HTTP " + code),
    ];
    if (signals.length) summary.push("错误信号：" + signals.join(" · "));

    const shape = diagnosticObject(sync.courseListShape);
    if (shape) {
      const anomalies = [
        typeof shape.httpStatus === "number" && shape.httpStatus >= 300 && "HTTP " + shape.httpStatus,
        shape.isRedirect === true && "重定向",
        typeof shape.payloadType === "string" &&
          /^(html|text|number|boolean|null|unknown)$/.test(shape.payloadType) &&
          "载荷 " + shape.payloadType,
        typeof shape.rawListLength === "number" && shape.rawListLength > 0 &&
          shape.parsedCount === 0 && "未解析到课程",
        typeof shape.rejectedCount === "number" && shape.rejectedCount > 0 &&
          "拒收 " + shape.rejectedCount + " 条",
      ].filter(Boolean);
      if (anomalies.length) summary.push("课程列表：" + anomalies.join(" · "));
    }
  }

  const recentLogs = logHeading < 0 ? [] : lines.slice(logHeading + 1).filter((line) =>
    /\[(?:fg|bg)\/(?:warn|error)\]|\b[WE]\b|\b(?:HTTP[ /]?[45]\d{2}|9010)\b|(?:\b(?:error[ _-]?)?code|错误码)\s*[:=]/i
      .test(line)
  ).slice(0, 3);
  // Export order is newest first. Fall back to the first non-blank lines for other formats.
  const selected = [...summary, ...recentLogs];
  return (selected.length ? selected : lines.filter(Boolean).slice(0, 3)).map((line) => {
    const points = [...line];
    return points.length > 120 ? points.slice(0, 119).join("") + "…" : line;
  });
}

const utf8Bytes = (value: string) => encoder.encode(value).length;
const jsonBytes = (value: unknown) => utf8Bytes(JSON.stringify(value));
// Remove the surrounding quotes when measuring the contribution of a JSON string value.
const jsonTextBytes = (value: string) => jsonBytes(value) - 2;

export function truncateUtf8ByCodePoints(
  text: string,
  maxBytes: number,
  bytesOf = utf8Bytes,
): { text: string; truncated: boolean } {
  let used = 0;
  let end = 0;
  for (const point of text) {
    used += bytesOf(point);
    if (used > maxBytes) return { text: text.slice(0, end), truncated: true };
    end += point.length;
  }
  return { text, truncated: false };
}

type FeishuEnvelope = { timestamp: string; sign: string; msg_type: "interactive" };

export function buildCard(
  report: Report,
  dashboardUrl: string,
  // Standalone previews reserve the width of the current timestamp and HMAC-SHA256 signature.
  envelope: FeishuEnvelope = { timestamp: "0".repeat(10), sign: "A".repeat(44), msg_type: "interactive" },
) {
  const diagnostics = report.diagnostics ?? "";
  const diagnosticsLength = report.diagnostics_length ?? [...diagnostics].length;
  const beforeProblem = [
    "学习通课业手记 " + report.app_version + " (" + report.build_code + ")",
    "回执号：" + report.report_id,
    "类型：" + labels[report.category],
    "系统：" + report.platform + " " + report.os_version,
    "来源：应用内反馈",
  ].join("\n");
  const afterSteps = [
    "联系方式：" + (report.contact || "未填写"),
    diagnosticsLength > 0
      ? "脱敏诊断：已附带（约 " + diagnosticsLength + " 字符，请打开反馈表查看）"
      : "脱敏诊断：未附带",
    "入库时间：" + new Date(report.created_at).toISOString(),
  ].join("\n");

  const message = { tag: "div" as const, text: { tag: "plain_text", content: "" } };
  const panelText = { tag: "div", text: { tag: "plain_text", content: "" } };
  const panel = {
    tag: "collapsible_panel" as const,
    expanded: false,
    header: {
      title: { tag: "plain_text", content: "展开脱敏诊断日志（约 " + diagnosticsLength + " 字符）" },
      icon: { tag: "standard_icon", token: "down-small-ccm_outlined" },
    },
    elements: [panelText],
  };
  const button = {
    tag: "button" as const,
    type: "primary",
    behaviors: [{ type: "open_url", default_url: dashboardUrl }],
    text: { tag: "plain_text", content: "打开反馈表" },
  };
  const elements: Array<typeof message | typeof panel | typeof button> = [message];
  if (dashboardUrl.startsWith("https://supabase.com/dashboard/project/")) {
    elements.push(button);
  }
  const card = {
    schema: "2.0",
    header: {
      template: "blue",
      title: { tag: "plain_text", content: "课业手记反馈 · " + report.report_id },
    },
    body: { elements },
  };
  const requestBytes = () => jsonBytes({ ...envelope, card });
  const steps = report.steps || "未填写";
  const setMessage = (problem: string, stepsText: string, summary: string[] = [], shortened = false) => {
    message.text.content = [
      beforeProblem,
      "问题：" + problem,
      "复现步骤：" + stepsText,
      afterSteps,
      ...(shortened ? ["反馈正文已缩短，完整反馈请凭回执号查 Supabase。"] : []),
      ...(summary.length ? ["关键诊断摘要", ...summary] : []),
    ].join("\n");
  };

  const summary = diagnostics ? summarizeDiagnostics(diagnostics).slice(0, 4) : [];
  setMessage(report.problem, steps);
  if (requestBytes() > cardBudget) {
    // Keep both fields visible after accounting for the escaped content and the envelope.
    // Give spare space from steps to the problem when steps are short.
    const errorSignal = summary.find((line) => line.startsWith("错误信号："));
    const firstSignal = errorSignal ? [errorSignal] : summary.slice(0, 1);
    setMessage("", "", firstSignal, true);
    const available = Math.max(0, cardBudget - requestBytes());
    const problemBudget = Math.max(Math.floor(available / 2), available - jsonTextBytes(steps));
    const problem = truncateUtf8ByCodePoints(report.problem, problemBudget, jsonTextBytes).text;
    const trimmedSteps = truncateUtf8ByCodePoints(
      steps, available - jsonTextBytes(problem), jsonTextBytes,
    ).text;
    setMessage(problem, trimmedSteps, firstSignal, true);
  } else {
    // Preserve the complete feedback fields before spending space on summaries.
    for (let count = summary.length; count > 0; count--) {
      setMessage(report.problem, steps, summary.slice(0, count));
      if (requestBytes() <= cardBudget) break;
      if (count === 1) setMessage(report.problem, steps);
    }
  }

  if (diagnostics) {
    elements.splice(1, 0, panel);
    const available = cardBudget - requestBytes();
    if (jsonTextBytes(diagnostics) <= available) {
      panelText.text.content = diagnostics;
    } else {
      const notice = "\n…（飞书单卡长度受限已截断，完整日志请凭回执号查 Supabase）";
      const shortened = truncateUtf8ByCodePoints(diagnostics, available - jsonTextBytes(notice), jsonTextBytes);
      if (shortened.text) panelText.text.content = shortened.text + notice;
      else elements.splice(1, 1);
    }
  }
  return card;
}

export async function classifyFeishuResponse(response: Response): Promise<Delivery> {
  if (response.status === 429) return "failed";
  if (response.status >= 500) return "unknown";
  const json = await response.json().catch(() => null) as
    { code?: unknown; StatusCode?: unknown } | null;
  if (!json || typeof json !== "object") return "unknown";
  if (json.code !== undefined && json.StatusCode !== undefined &&
      json.code !== json.StatusCode) return "unknown";
  const code = json.code ?? json.StatusCode;
  if (response.ok && code === 0) return "sent";
  return Number.isInteger(code) && code !== 0 ? "failed" : "unknown";
}

type Env = (key: string) => string | undefined;
interface HandlerOptions {
  env: Env;
  fetcher?: typeof fetch;
  now?: () => number;
  logger?: Pick<Console, "warn" | "error">;
}

function readConfig(env: Env) {
  const baseUrl = (env("SUPABASE_URL") ?? "").replace(/\/$/, "");
  const botUrl = env("FEISHU_WEBHOOK_URL") ?? "";
  const botSecret = env("FEISHU_WEBHOOK_SECRET") ?? "";
  const keys = env("SUPABASE_SECRET_KEYS") ?? "{}";
  let apiKey: unknown;
  try {
    apiKey = JSON.parse(keys)?.["feedback_notifier"];
  } catch {
    return null;
  }
  if (!baseUrl || typeof apiKey !== "string" || !apiKey.startsWith("sb_secret_") ||
      !botUrlPattern.test(botUrl) || !botSecret) return null;
  return { baseUrl, apiKey, botUrl, botSecret,
    dashboardUrl: env("FEEDBACK_DASHBOARD_TABLE_URL") ?? "" };
}

export function createHandler({ env, fetcher = fetch, now = Date.now, logger = console }: HandlerOptions) {
  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") return new Response(null, { status: 405 });

    const reportId = request.headers.get("x-feedback-report-id") ?? "";
    const issuedAt = request.headers.get("x-feedback-issued-at") ?? "";
    const signature = request.headers.get("x-feedback-webhook-signature") ?? "";
    const seconds = () => Math.floor(now() / 1000);
    if (!receiptPattern.test(reportId) || !/^[0-9]{10}$/.test(issuedAt) ||
        Math.abs(seconds() - Number(issuedAt)) > 300 ||
        !await validSignature(reportId + "." + issuedAt, signature, env("FEEDBACK_EVENT_HMAC") ?? "")) {
      return new Response(null, { status: 401 });
    }

    const config = readConfig(env);
    if (!config) return new Response(null, { status: 503 });

    async function rpc<T>(name: string, args: object): Promise<T> {
      const response = await fetcher(config!.baseUrl + "/rest/v1/rpc/" + name, {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(2500),
        headers: { "apikey": config!.apiKey, "Content-Type": "application/json" },
        body: JSON.stringify(args),
      });
      if (!response.ok) throw new Error("feedback_rpc_failed");
      return await response.json() as T;
    }

    let state: Delivery;
    try {
      const report = await rpc<Report | null>("feedback_claim_notification", { p_report_id: reportId });
      if (report === null) return new Response(null, { status: 204 });
      if (report.report_id !== reportId) throw new Error("feedback_receipt_mismatch");

      try {
        const timestamp = String(seconds());
        const envelope: FeishuEnvelope = {
          timestamp,
          sign: await feishuSign(timestamp, config.botSecret),
          msg_type: "interactive",
        };
        const body = JSON.stringify({ ...envelope, card: buildCard(report, config.dashboardUrl, envelope) });
        if (utf8Bytes(body) > webhookLimit) {
          state = "failed";
        } else {
          const response = await fetcher(config.botUrl, {
            method: "POST",
            redirect: "error",
            signal: AbortSignal.timeout(6000),
            headers: { "Content-Type": "application/json; charset=utf-8" },
            body,
          });
          state = await classifyFeishuResponse(response);
        }
      } catch {
        state = "unknown";
      }

      const saved = await rpc<boolean>("feedback_finish_notification", {
        p_report_id: reportId,
        p_state: state,
      });
      if (saved !== true) throw new Error("feedback_status_not_saved");
    } catch {
      logger.error("feedback_notification_tracking_error", reportId);
      return new Response(null, { status: 502 });
    }
    if (state !== "sent") logger.warn("feedback_notification_unconfirmed", reportId, state);
    return new Response(null, { status: state === "sent" ? 204 : 502 });
  };
}

if (import.meta.main) Deno.serve(createHandler({ env: (name) => Deno.env.get(name) }));
