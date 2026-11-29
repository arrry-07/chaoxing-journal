const encoder = new TextEncoder();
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

export function buildCard(report: Report, dashboardUrl: string) {
  const diagnosticsLength = report.diagnostics_length ?? 0;
  const content = [
    "学习通课业手记 " + report.app_version + " (" + report.build_code + ")",
    "回执号：" + report.report_id,
    "类型：" + labels[report.category],
    "系统：" + report.platform + " " + report.os_version,
    "来源：应用内反馈",
    "问题：" + report.problem,
    "复现步骤：" + (report.steps || "未填写"),
    "联系方式：" + (report.contact || "未填写"),
    diagnosticsLength > 0
      ? "脱敏诊断：已附带（约 " + diagnosticsLength + " 字符）"
      : "脱敏诊断：未附带",
    "入库时间：" + new Date(report.created_at).toISOString(),
  ].join("\n");
  const elements = [
    { tag: "div", text: { tag: "plain_text", content } },
  ];
  if (dashboardUrl.startsWith("https://supabase.com/dashboard/project/")) {
    elements.push({
      ...{
        tag: "button", type: "primary",
        behaviors: [{ type: "open_url", default_url: dashboardUrl }],
      },
      text: { tag: "plain_text", content: "打开反馈表" },
    });
  }
  return {
    schema: "2.0",
    header: {
      template: "blue",
      title: { tag: "plain_text", content: "课业手记反馈 · " + report.report_id },
    },
    body: { elements },
  };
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
        const body = JSON.stringify({
          timestamp,
          sign: await feishuSign(timestamp, config.botSecret),
          msg_type: "interactive",
          card: buildCard(report, config.dashboardUrl),
        });
        if (encoder.encode(body).length > 20_000) {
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
