"""Read feedback and its scrubbed diagnostics through the maintainer RPC."""

import argparse
import http.client
import io
import json
import os
import re
import sys
import urllib.error
import urllib.request


DEFAULT_BASE_URL = "https://pooyjftjyjfjswyxfstz.supabase.co"
BASE_URL_PATTERN = re.compile(r"https://[a-z0-9]+\.supabase\.co/?")
RECEIPT_PATTERN = re.compile(r"RPT-[0-9]{6}-[A-HJ-NP-Z2-9]{8}")
STATUSES = ("new", "triaged", "planned", "resolved", "ignored")
REPORT_FIELDS = (
    "report_id", "category", "status", "fb_ref", "maintainer_note", "problem", "steps",
    "app_version", "build_code", "platform", "os_version", "channel", "diagnostics",
    "diagnostics_length", "notification_state", "created_at", "updated_at",
)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def main(argv=None):
    parser = argparse.ArgumentParser(description="按回执号或状态只读查询反馈及脱敏诊断。")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--id", help="反馈回执号，单条查询默认显示完整诊断")
    mode.add_argument("--latest", type=int, default=5, help="最近反馈条数，1–50（默认 5）")
    parser.add_argument("--status", choices=STATUSES, help="只查询指定状态")
    parser.add_argument("--full", action="store_true", help="在列表的文本输出中显示完整诊断")
    parser.add_argument("--json", action="store_true", help="输出包含完整脱敏诊断的 JSON")
    args = parser.parse_args(argv)
    if args.id is not None and not RECEIPT_PATTERN.fullmatch(args.id):
        parser.error("--id 必须符合 RPT-YYMMDD-XXXXXXXX 格式")
    if not 1 <= args.latest <= 50:
        parser.error("--latest 必须在 1–50 之间")

    base_url = os.environ.get("FEEDBACK_SUPABASE_BASE_URL", DEFAULT_BASE_URL)
    if not BASE_URL_PATTERN.fullmatch(base_url):
        print("FEEDBACK_SUPABASE_BASE_URL 必须是 Supabase 项目的 HTTPS 地址。", file=sys.stderr)
        return 2
    secret_key = os.environ.get("FEEDBACK_SUPABASE_SECRET_KEY", "")
    if not re.fullmatch(r"sb_secret_[A-Za-z0-9_-]+", secret_key):
        print("请设置有效的 FEEDBACK_SUPABASE_SECRET_KEY（sb_secret_ 格式）。", file=sys.stderr)
        return 2

    request = urllib.request.Request(
        base_url.rstrip("/") + "/rest/v1/rpc/feedback_read_reports",
        data=json.dumps({
            "p_report_id": args.id,
            "p_status": args.status,
            "p_limit": 1 if args.id else args.latest,
        }).encode("utf-8"),
        headers={"apikey": secret_key, "Content-Type": "application/json"},
        method="POST",
    )
    opener = urllib.request.build_opener(NoRedirect())
    try:
        with opener.open(request, timeout=12) as response:
            rows = json.load(response)
    except urllib.error.HTTPError as error:
        if 300 <= error.code < 400:
            message = "Supabase 返回重定向，查询已停止。"
        elif error.code in (401, 403):
            message = "Supabase 拒绝授权，请核对密钥和项目的 RPC 权限。"
        else:
            message = f"Supabase 查询失败（HTTP {error.code}）。"
        print(message, file=sys.stderr)
        return 1
    except (OSError, http.client.HTTPException):
        print("无法读取 Supabase 响应，请检查网络后重试。", file=sys.stderr)
        return 1
    except (json.JSONDecodeError, UnicodeDecodeError):
        print("Supabase 返回的反馈格式无效。", file=sys.stderr)
        return 1

    if not isinstance(rows, list) or any(
        not isinstance(row, dict) or not isinstance(row.get("report_id"), str)
        or not RECEIPT_PATTERN.fullmatch(row["report_id"])
        for row in rows
    ):
        print("Supabase 返回的反馈格式无效。", file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps([
            {field: row[field] for field in REPORT_FIELDS if field in row}
            for row in rows
        ], ensure_ascii=False, indent=2))
        return 0
    if not rows:
        print("没有匹配的反馈。")
        return 0

    for index, row in enumerate(rows):
        if index:
            print()
        print(f"{row['report_id']}  {row.get('status', '')}  {row.get('created_at', '')}")
        print(f"类型：{row.get('category', '')}  构建：{row.get('app_version', '')} ({row.get('build_code', '')})")
        print(f"问题：{row.get('problem', '')}")
        if row.get("steps"):
            print(f"复现步骤：{row['steps']}")
        if row.get("fb_ref"):
            print(f"反馈关联：{row['fb_ref']}")
        if row.get("maintainer_note"):
            print(f"维护者备注：{row['maintainer_note']}")
        if row.get("diagnostics") and (args.id or args.full):
            print(f"脱敏诊断：\n{row['diagnostics']}")
        elif row.get("diagnostics_length"):
            print(f"脱敏诊断：{row['diagnostics_length']} 字符，可用 --id 按回执号查看。")
        else:
            print("脱敏诊断：未附带")
    return 0


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8")
    if isinstance(sys.stderr, io.TextIOWrapper):
        sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())
