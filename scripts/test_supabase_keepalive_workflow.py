#!/usr/bin/env python3
"""Exercise the keepalive workflow's Bash step with a local curl stub."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "supabase-keepalive.yml"
PUBLIC_KEY = "sb_publishable_synthetic"


def bash() -> str:
    if os.name == "nt":
        return str(Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Git/bin/bash.exe")
    return "bash"


class SupabaseKeepaliveWorkflowTest(unittest.TestCase):
    def test_schedule_permissions_and_configuration(self) -> None:
        text = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn('cron: "17 2 * * *"', text)
        self.assertIn("workflow_dispatch:", text)
        self.assertIn("permissions: {}", text)
        self.assertNotIn("pull_request:", text)
        self.assertIn("FEEDBACK_BASE_URL: ${{ vars.SUPABASE_FEEDBACK_URL }}", text)
        self.assertIn("FEEDBACK_PUBLIC_KEY: ${{ secrets.SUPABASE_FEEDBACK_PUBLISHABLE_KEY }}", text)
        self.assertIn("/rest/v1/rpc/keepalive_ping", text)
        self.assertNotIn("feedback_reports", text)

    def invoke(
        self, scenario: str, *, url: str = "https://fixture.supabase.co/",
        key: str = PUBLIC_KEY,
    ) -> tuple[subprocess.CompletedProcess[str], list[str]]:
        inline = WORKFLOW.read_text(encoding="utf-8").split("run: |\n", 1)[1]
        with tempfile.TemporaryDirectory() as directory:
            working = Path(directory)
            tools = working / "bin"
            tools.mkdir()
            curl = tools / "curl"
            curl.write_text(textwrap.dedent("""\
                #!/bin/bash
                set -euo pipefail
                [[ $# == 16 ]] || exit 71
                [[ $1 == --silent && $2 == --proto && $3 == =https ]] || exit 72
                [[ $4 == --max-time && $5 == 15 ]] || exit 73
                [[ $6 == --output && $8 == --write-out && $9 == '%{http_code}' ]] || exit 74
                echo request >> attempts
                [[ ${10} == --header && ${11} == "apikey: $FEEDBACK_PUBLIC_KEY" ]] || exit 75
                [[ ${12} == --header && ${13} == 'Content-Type: application/json' ]] || exit 76
                """), encoding="utf-8", newline="\n")
            # Curl also gets --data, the empty RPC input, and the fixed URL.
            with curl.open("a", encoding="utf-8", newline="\n") as script:
                script.write(textwrap.dedent("""\
                    [[ ${14} == --data && ${15} == '{}' ]] || exit 77
                    [[ ${16} == https://fixture.supabase.co/rest/v1/rpc/keepalive_ping ]] || exit 78
                    if [[ "$SCENARIO" == timeout ]] ||
                        [[ "$SCENARIO" == retry && "$(wc -l < attempts)" == 1 ]]; then
                      exit 28
                    fi
                    if [[ "$SCENARIO" == rejected ]]; then
                      printf 503
                      exit 0
                    fi
                    if [[ "$SCENARIO" == invalid ]]; then
                      echo '{"ok":true,"service":"chaoxing-journal-feedback","server_time_utc":"invalid"}' > "$7"
                    else
                      echo '{"ok":true,"service":"chaoxing-journal-feedback","server_time_utc":"2026-11-28T02:17:00Z"}' > "$7"
                    fi
                    printf 200
                    """))
            sleep = tools / "sleep"
            sleep.write_text("#!/bin/bash\nexit 0\n", encoding="utf-8", newline="\n")
            curl.chmod(0o755)
            sleep.chmod(0o755)
            step = working / "step.sh"
            step.write_text("export PATH=./bin:$PATH\n" + textwrap.dedent(inline),
                            encoding="utf-8", newline="\n")
            result = subprocess.run(
                [bash(), "step.sh"],
                cwd=working,
                env={**os.environ, "FEEDBACK_BASE_URL": url, "FEEDBACK_PUBLIC_KEY": key,
                     "SCENARIO": scenario},
                capture_output=True,
                text=True,
                timeout=25,
                check=False,
            )
            attempts = working / "attempts"
            return result, attempts.read_text().splitlines() if attempts.exists() else []

    def test_fixed_rpc_retries_and_succeeds_without_printing_credentials(self) -> None:
        for scenario, count in [("ok", 1), ("retry", 2)]:
            with self.subTest(scenario=scenario):
                result, attempts = self.invoke(scenario)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(len(attempts), count)
                self.assertIn("Feedback database reachable.", result.stdout)
                self.assertNotIn(PUBLIC_KEY, result.stdout + result.stderr)

    def test_timeout_wrong_status_and_invalid_response_fail_after_three_attempts(self) -> None:
        for scenario in ["timeout", "rejected", "invalid"]:
            with self.subTest(scenario=scenario):
                result, attempts = self.invoke(scenario)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertEqual(len(attempts), 3)
                self.assertIn("::error::Feedback keepalive failed.", result.stdout)

    def test_missing_or_invalid_configuration_never_calls_curl(self) -> None:
        for options in [{"url": ""}, {"key": ""}, {"key": "sb_secret_fixture"},
                        {"url": "https://fixture.supabase.co.evil.invalid"}]:
            with self.subTest(options=options):
                result, attempts = self.invoke("ok", **options)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(attempts, [])


if __name__ == "__main__":
    unittest.main()
