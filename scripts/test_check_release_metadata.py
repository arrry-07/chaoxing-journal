#!/usr/bin/env python3
"""Offline checks for the strict release metadata validator."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest import mock


REAL_METADATA = (
    Path(__file__).resolve().parents[1]
    / "study_assistant-1.1.0"
    / "local_app"
    / "tool"
    / "check_release_metadata.py"
)


def _make_repo(
    raw_version: str,
    *,
    formal_version: str | None = None,
    newline: str = "\n",
) -> tuple[Path, Path]:
    repo = Path(tempfile.mkdtemp(prefix="release-meta-"))
    app = repo / "study_assistant-1.1.0" / "local_app"
    (app / "tool").mkdir(parents=True)
    (app / "lib" / "src" / "app").mkdir(parents=True)
    name, code = raw_version.split("+")
    formal_name, formal_code = (formal_version or raw_version).split("+")
    files = {
        app / "pubspec.yaml": (
            f"name: study_assistant_mobile{newline}version: {raw_version}{newline}"
        ),
        app / "lib" / "src" / "app" / "app_version.dart": (
            "class AppVersion {" + newline
            + f"  static const name = '{name}';" + newline
            + f"  static const code = {code};" + newline
            + "}" + newline
        ),
        repo / "CHANGELOG.md": f"## {formal_name}（{formal_code}）{newline}",
        repo / "README.md": f"当前正式包为 {formal_name}（{formal_code}）{newline}",
        repo / "docs" / "guides" / "安装与使用.md": (
            f"当前正式版本为 `{formal_name}+{formal_code}`{newline}"
        ),
    }
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="")
    shutil.copy2(REAL_METADATA, app / "tool" / "check_release_metadata.py")
    return repo, app / "tool" / "check_release_metadata.py"


def _run(script: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(script), *args],
        env={**os.environ, "PYTHONUTF8": "1", "PYTHONIOENCODING": "utf-8"},
        text=True,
        encoding="utf-8",
        capture_output=True,
    )


class ReleaseMetadataTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dirs: list[Path] = []

    def tearDown(self) -> None:
        for path in self.temp_dirs:
            shutil.rmtree(path, ignore_errors=True)

    def _repo(
        self,
        version: str,
        *,
        formal_version: str | None = None,
        newline: str = "\n",
    ) -> Path:
        repo, script = _make_repo(
            version,
            formal_version=formal_version,
            newline=newline,
        )
        self.temp_dirs.append(repo)
        return script

    def test_formal_version_requires_docs(self) -> None:
        result = _run(self._repo("1.90.0+123"))
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn("1.90.0+123", result.stdout)

    def test_dev_version_passes_with_allow_dev_and_keeps_formal_docs(self) -> None:
        script = self._repo("1.8.27+121")
        result = _run(script, "--allow-dev")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn("1.8.27+121", result.stdout)

    def test_unfrozen_dev_version_without_allow_dev_is_rejected(self) -> None:
        repo, script = _make_repo("1.8.27+121")
        self.temp_dirs.append(repo)
        (repo / "CHANGELOG.md").write_text("## 1.8.26（120）\n", encoding="utf-8")
        (repo / "README.md").write_text("当前正式包为 1.8.26（120）\n", encoding="utf-8")
        result = _run(script)
        self.assertNotEqual(0, result.returncode)

    def test_formal_patch_version_passes_when_formal_docs_match(self) -> None:
        result = _run(self._repo("1.8.31+124"))
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertIn("1.8.31+124", result.stdout)

    def test_dev_suffix_is_rejected(self) -> None:
        result = _run(self._repo("1.90.0-dev.1+123"), "--allow-dev")
        self.assertEqual(1, result.returncode)
        self.assertIn("-dev.N", result.stderr)

    def test_leading_zero_is_rejected_with_actionable_message(self) -> None:
        for version in ("1.9.00+121", "1.90.00+123", "1.9.01+121", "1.09.0+121"):
            result = _run(self._repo(version))
            self.assertEqual(1, result.returncode, version)
            self.assertIn("leading zeros", result.stderr)

    def test_minor_version_over_99_is_rejected(self) -> None:
        result = _run(self._repo("1.100.0+121"))
        self.assertEqual(1, result.returncode)
        self.assertIn("must be <= 99", result.stderr)

    def test_crlf_pubspec_is_accepted(self) -> None:
        result = _run(self._repo("1.90.0+123", newline="\r\n"))
        self.assertEqual(0, result.returncode, result.stderr)

    def test_marked_patch_requires_every_formal_document_even_with_allow_dev(self) -> None:
        for path, expected in (
            ("CHANGELOG.md", "Changelog missing"),
            ("README.md", "README mismatch"),
            ("docs/guides/安装与使用.md", "Install guide mismatch"),
        ):
            with self.subTest(path=path):
                repo, script = _make_repo("1.92.4+135", newline="\r\n")
                self.temp_dirs.append(repo)
                pubspec = script.parents[1] / "pubspec.yaml"
                with pubspec.open("a", encoding="utf-8", newline="") as stream:
                    stream.write("# formal-release: 1.92.4+135\r\n")
                self.assertEqual(0, _run(script, "--allow-dev").returncode)
                (repo / path).unlink()
                result = _run(script, "--allow-dev")
                self.assertEqual(1, result.returncode)
                self.assertIn(expected, result.stderr)

    def test_mismatched_explicit_marker_is_rejected(self) -> None:
        script = self._repo("1.92.4+135")
        with (script.parents[1] / "pubspec.yaml").open("a", encoding="utf-8") as stream:
            stream.write("# formal-release: 1.92.5+136\n")
        result = _run(script, "--allow-dev")
        self.assertEqual(1, result.returncode)
        self.assertIn("Formal release marker", result.stderr)

    def test_dev_version_with_allow_dev_passes_when_formal_docs_stay_on_last_release(self) -> None:
        script = self._repo("1.92.1+133", formal_version="1.92.0+132")
        allowed = _run(script, "--allow-dev")
        self.assertEqual(0, allowed.returncode, allowed.stderr)
        self.assertIn("1.92.1+133", allowed.stdout)

        strict = _run(script)
        self.assertNotEqual(0, strict.returncode)

    def test_formal_zero_patch_requires_docs_even_with_allow_dev(self) -> None:
        script = self._repo("1.93.0+134", formal_version="1.92.0+132")
        result = _run(script, "--allow-dev")
        self.assertNotEqual(0, result.returncode)

    def test_tag_option_validates_tag_identity_and_strict_formal_docs(self) -> None:
        formal_script = self._repo("1.92.0+132")
        ok = _run(formal_script, "--tag", "v1.92.0")
        self.assertEqual(0, ok.returncode, ok.stderr)
        self.assertIn("1.92.0+132", ok.stdout)

        mismatch = _run(formal_script, "--tag", "v1.93.0")
        self.assertEqual(1, mismatch.returncode)
        self.assertIn("Tag mismatch", mismatch.stderr)

        unfrozen_hotfix = self._repo("1.92.1+133", formal_version="1.92.0+132")
        strict_fail = _run(unfrozen_hotfix, "--tag", "v1.92.1")
        self.assertNotEqual(0, strict_fail.returncode)

        frozen_hotfix = self._repo("1.92.1+133")
        strict_ok = _run(frozen_hotfix, "--tag", "v1.92.1")
        self.assertEqual(0, strict_ok.returncode, strict_ok.stderr)

        conflict = _run(frozen_hotfix, "--tag", "v1.92.1", "--allow-dev")
        self.assertNotEqual(0, conflict.returncode)

    def test_flutter_checks_workflow_metadata_gate_contract(self) -> None:
        workflow = (
            Path(__file__).resolve().parents[1]
            / ".github"
            / "workflows"
            / "flutter-checks.yml"
        ).read_text(encoding="utf-8")
        self.assertIn("python3 tool/check_release_metadata.py --tag", workflow)
        self.assertIn("python3 tool/check_release_metadata.py --allow-dev", workflow)
        self.assertIn("python3 scripts/check_governance_ratchets.py", workflow)
        self.assertIn("ruff check scripts study_assistant-1.1.0/local_app/tool", workflow)
        self.assertIn("dart analyze --fatal-infos lib test", workflow)
        self.assertIn("github.event.before", workflow)
        self.assertIn('tool/check_changed_format.py --base "$format_base"', workflow)
        self.assertIn("study_assistant-1.1.0/pubspec.lock", workflow)
        self.assertNotIn("study_assistant-1.1.0/local_app/pubspec.lock", workflow)
        self.assertNotIn(
            'GITHUB_EVENT_NAME" == workflow_dispatch && "$GITHUB_REF" == refs/heads/dev',
            workflow,
        )
        # Ruleset-required summary job keeps exact name and always() guard.
        self.assertIn("  android:\n    name: Analyze, test and build Android", workflow)
        self.assertIn("if: always()", workflow)
        # Strict single run_id + run_attempt Tag reuse check.
        self.assertIn("attempts/{run_attempt}/jobs", workflow)
        # All 14 cross-timezone deadline tests are preserved across pure + app jobs.
        expected_tz_tests = [
            "test/assignment_query_test.dart",
            "test/home_manual_timeline_test.dart",
            "test/chaoxing_api_parser_test.dart",
            "test/signed_deadline_anchor_test.dart",
            "test/features/journal_flow_test.dart",
            "test/services/core_store_remediation_test.dart",
            "test/features/assignment_detail_navigation_test.dart",
            "test/features/home_scope_sort_test.dart",
            "test/features/academic_term_scope_test.dart",
            "test/features/calendar_clock_test.dart",
            "test/features/calendar_scope_test.dart",
            "test/features/exam_notice_metadata_test.dart",
            "test/features/home_swipe_and_context_menu_test.dart",
            "test/features/home_manual_coursework_test.dart",
        ]
        for test_path in expected_tz_tests:
            self.assertIn(test_path, workflow, f"Missing timezone test {test_path}")

    def _run_scope_detector(
        self,
        workflow: str,
        repo: Path,
        env: dict[str, str],
        *,
        subprocess_side_effect=None,
    ) -> tuple[str, str]:
        marker = "          python3 - <<'PY'\n"
        start = workflow.index(marker) + len(marker)
        end = workflow.index("\n          PY", start)
        code = textwrap.dedent(workflow[start:end])
        with tempfile.NamedTemporaryFile(
            "w+", encoding="utf-8", delete=False
        ) as gh_out:
            out_path = Path(gh_out.name)
        try:
            merged_env = {
                key: os.environ[key]
                for key in (
                    "PATH",
                    "SYSTEMROOT",
                    "SYSTEMDRIVE",
                    "COMSPEC",
                    "PATHEXT",
                    "TEMP",
                    "TMP",
                    "USERPROFILE",
                    "ALLUSERSPROFILE",
                )
                if key in os.environ
            }
            merged_env.update({"GITHUB_OUTPUT": str(out_path), **env})
            old_cwd = Path.cwd()
            os.chdir(repo)
            try:
                with mock.patch.dict(os.environ, merged_env, clear=True):
                    if subprocess_side_effect is not None:
                        with mock.patch(
                            "subprocess.run", side_effect=subprocess_side_effect
                        ):
                            try:
                                exec(compile(code, "ci-scope.py", "exec"), {})
                            except SystemExit as exit_exc:
                                self.assertIn(exit_exc.code, (0, None))
                    else:
                        try:
                            exec(compile(code, "ci-scope.py", "exec"), {})
                        except SystemExit as exit_exc:
                            self.assertIn(exit_exc.code, (0, None))
            finally:
                os.chdir(old_cwd)
            lines = out_path.read_text(encoding="utf-8").splitlines()
            self.assertFalse(
                (repo / "%SystemDrive%").exists(),
                "Scope detector must preserve SYSTEMDRIVE and never pollute repo root",
            )
            self.assertEqual(len(lines), 1, lines)
            key, val = lines[0].split("=", 1)
            return key, val
        finally:
            out_path.unlink(missing_ok=True)

    def test_flutter_checks_docs_fast_path_is_fail_closed(self) -> None:
        workflow_path = (
            Path(__file__).resolve().parents[1]
            / ".github"
            / "workflows"
            / "flutter-checks.yml"
        )
        workflow = workflow_path.read_text(encoding="utf-8")
        for required_step in (
            "actions/setup-java@v5",
            "subosito/flutter-action@v2",
            "Configure CI Maven Central mirror",
            "Install locked dependencies",
            "Analyze and test pure Dart packages in UTC",
            "Check pure package deadline tests in other time zones",
            "Run synthetic JVM checks",
            "Use official Gradle distribution on CI",
            "Run application native unit tests and lint",
            "Analyze Dart code",
            "Run all tests in UTC",
            "Check deadline tests in other time zones",
            "Build Android debug APK",
            "Verify packaged Android ABIs",
        ):
            self.assertIn(required_step, workflow)
        self.assertEqual(
            workflow.count(
                "if: ${{ needs.gate-scope-and-metadata.outputs.full_ci == 'true' "
                "&& needs.gate-scope-and-metadata.outputs.skip_heavy_matrix != 'true' }}"
            ),
            4,
        )
        # The docs fast path still runs the shared metadata, safety, ratchets and docs gate.
        meta_idx = workflow.index("Check release metadata and changed Dart formatting")
        safety_idx = workflow.index(
            "Check repo safety, ratchets, scripts and documentation freshness"
        )
        reuse_idx = workflow.index("Evaluate Tag heavy-matrix reuse (fail-closed)")
        self.assertLess(meta_idx, safety_idx)
        self.assertLess(safety_idx, reuse_idx)
        self.assertIn("python3 scripts/check_docs_freshness.py", workflow[safety_idx:reuse_idx])
        self.assertIn("python3 scripts/check_governance_ratchets.py", workflow[safety_idx:reuse_idx])
        self.assertNotIn("full_ci", workflow[meta_idx:reuse_idx])

        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self.temp_dirs.append(repo)

            def git(*args: str) -> str:
                return subprocess.check_output(
                    ["git", "-c", "commit.gpgsign=false", *args],
                    cwd=repo,
                    text=True,
                ).strip()

            git("init", "-b", "main", "--template=")
            git("config", "user.email", "test@example.com")
            git("config", "user.name", "Test")
            (repo / "README.md").write_text("init\n", encoding="utf-8")
            git("add", "README.md")
            git("commit", "-m", "base")

            # 1. Tag and workflow_dispatch always force full CI
            for env in (
                {
                    "EVENT_NAME": "push",
                    "REF_TYPE": "tag",
                    "REF_NAME_FULL": "refs/tags/v1.98.0",
                },
                {
                    "EVENT_NAME": "workflow_dispatch",
                    "REF_TYPE": "branch",
                    "REF_NAME_FULL": "refs/heads/dev",
                },
            ):
                k, v = self._run_scope_detector(workflow, repo, env)
                self.assertEqual((k, v), ("full_ci", "true"))

            # 2. Pure docs & skills commit -> fast path (full_ci=false)
            (repo / "docs" / "reviews").mkdir(parents=True, exist_ok=True)
            (repo / ".agents" / "skills" / "release-chaoxing-journal").mkdir(
                parents=True, exist_ok=True
            )
            (repo / "docs" / "reviews" / "note.md").write_text(
                "review\n", encoding="utf-8"
            )
            (
                repo
                / ".agents"
                / "skills"
                / "release-chaoxing-journal"
                / "SKILL.md"
            ).write_text("skill\n", encoding="utf-8")
            (repo / "AGENTS.md").write_text("agents\n", encoding="utf-8")
            git("add", ".")
            git("commit", "-m", "docs only")
            k, v = self._run_scope_detector(
                workflow,
                repo,
                {
                    "EVENT_NAME": "pull_request",
                    "REF_TYPE": "branch",
                    "REF_NAME_FULL": "refs/pull/99/merge",
                },
            )
            self.assertEqual((k, v), ("full_ci", "false"))

            # 3. Formal freeze touching pubspec.yaml + docs -> full CI
            (repo / "study_assistant-1.1.0" / "local_app").mkdir(
                parents=True, exist_ok=True
            )
            (
                repo / "study_assistant-1.1.0" / "local_app" / "pubspec.yaml"
            ).write_text("version: 1.99.0+162\n", encoding="utf-8")
            (repo / "CHANGELOG.md").write_text("## 1.99.0\n", encoding="utf-8")
            (repo / "README.md").write_text("1.99.0\n", encoding="utf-8")
            git("add", ".")
            git("commit", "-m", "freeze")
            k, v = self._run_scope_detector(
                workflow,
                repo,
                {
                    "EVENT_NAME": "pull_request",
                    "REF_TYPE": "branch",
                    "REF_NAME_FULL": "refs/pull/100/merge",
                },
            )
            self.assertEqual((k, v), ("full_ci", "true"))

            # 4. Cross-directory rename from code into docs -> full CI
            (repo / "study_assistant-1.1.0" / "local_app" / "lib").mkdir(
                parents=True, exist_ok=True
            )
            (
                repo / "study_assistant-1.1.0" / "local_app" / "lib" / "core.dart"
            ).write_text("void core() {}\n", encoding="utf-8")
            git("add", "study_assistant-1.1.0/local_app/lib/core.dart")
            git("commit", "-m", "add dart file")
            git("mv", "study_assistant-1.1.0/local_app/lib/core.dart", "docs/core.dart")
            git("commit", "-m", "rename dart file into docs")
            k, v = self._run_scope_detector(
                workflow,
                repo,
                {
                    "EVENT_NAME": "pull_request",
                    "REF_TYPE": "branch",
                    "REF_NAME_FULL": "refs/pull/101/merge",
                },
            )
            self.assertEqual((k, v), ("full_ci", "true"))

            # 5. Script or workflow change -> full CI
            for rel_path in (
                "scripts/gitee_release_sync.py",
                ".github/workflows/flutter-checks.yml",
            ):
                target = repo / rel_path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("# changed\n", encoding="utf-8")
                git("add", rel_path)
                git("commit", "-m", f"change {rel_path}")
                k, v = self._run_scope_detector(
                    workflow,
                    repo,
                    {
                        "EVENT_NAME": "pull_request",
                        "REF_TYPE": "branch",
                        "REF_NAME_FULL": "refs/pull/101/merge",
                    },
                )
                self.assertEqual((k, v), ("full_ci", "true"))

            # 5. Empty diff or git diff failure -> fail-closed full_ci=true
            for rc, out in ((0, b""), (128, b"docs/a.md\x00")):
                failed_proc = subprocess.CompletedProcess([], rc, out, b"")
                k, v = self._run_scope_detector(
                    workflow,
                    repo,
                    {
                        "EVENT_NAME": "pull_request",
                        "REF_TYPE": "branch",
                        "REF_NAME_FULL": "refs/pull/102/merge",
                    },
                    subprocess_side_effect=lambda *a, **kw: failed_proc,
                )
                self.assertEqual((k, v), ("full_ci", "true"))

    def test_tag_reuse_detector_is_fail_closed_and_requires_single_attempt(
        self,
    ) -> None:
        workflow = (
            Path(__file__).resolve().parents[1]
            / ".github"
            / "workflows"
            / "flutter-checks.yml"
        ).read_text(encoding="utf-8")
        reuse_start = workflow.index("Evaluate Tag heavy-matrix reuse (fail-closed)")
        marker = "          python3 - <<'PY'\n"
        start = workflow.index(marker, reuse_start) + len(marker)
        end = workflow.index("\n          PY", start)
        code = textwrap.dedent(workflow[start:end])

        def run_reuse(env: dict[str, str], urls: dict[str, dict] | None = None) -> tuple[str, str]:
            with tempfile.NamedTemporaryFile("w+", encoding="utf-8", delete=False) as gh_out:
                out_path = Path(gh_out.name)
            try:
                class _Resp:
                    def __init__(self, payload: dict) -> None:
                        self._data = __import__("json").dumps(payload).encode("utf-8")
                    def read(self) -> bytes:
                        return self._data
                    def __enter__(self):
                        return self
                    def __exit__(self, *a):
                        return False

                def fake_urlopen(req, timeout=20):
                    if urls is None:
                        raise OSError("network down")
                    for key, payload in urls.items():
                        if key in req.full_url:
                            return _Resp(payload)
                    raise OSError(f"unexpected url {req.full_url}")

                sha = "a" * 40
                with (
                    mock.patch.dict(os.environ, {"GITHUB_OUTPUT": str(out_path), **env}, clear=True),
                    mock.patch("subprocess.check_output", return_value=f"{sha}\n"),
                    mock.patch("urllib.request.urlopen", side_effect=fake_urlopen),
                ):
                    try:
                        exec(compile(code, "tag-reuse.py", "exec"), {})
                    except SystemExit as exc:
                        self.assertIn(exc.code, (0, None))
                line = out_path.read_text(encoding="utf-8").strip()
                k, v = line.split("=", 1)
                return k, v
            finally:
                out_path.unlink(missing_ok=True)

        sha = "a" * 40
        base_env = {
            "GITHUB_TOKEN": "tok",
            "REF_TYPE": "tag",
            "REF_NAME_FULL": "refs/tags/v2.4.0",
            "REPO_SLUG": "arrry-07/chaoxing-journal",
            "API_URL": "https://api.github.com",
        }
        # Non-tag -> false
        self.assertEqual(
            run_reuse({**base_env, "REF_TYPE": "branch", "REF_NAME_FULL": "refs/heads/main"}),
            ("skip_heavy_matrix", "false"),
        )
        # API failure -> fail-closed false
        self.assertEqual(run_reuse(base_env, None), ("skip_heavy_matrix", "false"))
        # Single run_id + run_attempt with all 5 required jobs succeeded -> true
        all_jobs = [
            {"name": name, "status": "completed", "conclusion": "success"}
            for name in (
                "Pure Dart packages",
                "Flutter app tests",
                "Android native checks",
                "Android APK ABI packaging",
                "Analyze, test and build Android",
            )
        ]
        runs_payload = {
            "workflow_runs": [
                {
                    "id": 999,
                    "run_attempt": 2,
                    "head_sha": sha,
                    "head_branch": "main",
                    "event": "push",
                    "conclusion": "success",
                }
            ]
        }
        self.assertEqual(
            run_reuse(
                base_env,
                {"/runs?": runs_payload, "/runs/999/attempts/2/jobs": {"jobs": all_jobs}},
            ),
            ("skip_heavy_matrix", "true"),
        )
        # Docs-only run where heavy jobs were skipped -> fail-closed false
        skipped_jobs = [
            {"name": "Analyze, test and build Android", "status": "completed", "conclusion": "success"},
            {"name": "Pure Dart packages", "status": "completed", "conclusion": "skipped"},
        ]
        self.assertEqual(
            run_reuse(
                base_env,
                {"/runs?": runs_payload, "/runs/999/attempts/2/jobs": {"jobs": skipped_jobs}},
            ),
            ("skip_heavy_matrix", "false"),
        )


if __name__ == "__main__":
    unittest.main()
