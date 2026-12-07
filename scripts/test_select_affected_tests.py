#!/usr/bin/env python3
"""Unit tests for scripts/select_affected_tests.py."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import select_affected_tests as mod  # noqa: E402


def _write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


class SelectAffectedTestsUnitTests(unittest.TestCase):
    def _build_synthetic_workspace(self, root: Path) -> None:
        ws = root / "study_assistant-1.1.0"
        _write(ws / "pubspec.yaml", "name: workspace\n")
        _write(ws / "packages/journal_core/pubspec.yaml", "name: journal_core\n")
        _write(
            ws / "packages/journal_core/lib/journal_core.dart",
            "export 'src/a.dart';\nexport 'src/b.dart';\n",
        )
        _write(
            ws / "packages/journal_core/lib/src/a.dart",
            "part 'a_part.dart';\nint a() => 1;\n",
        )
        _write(
            ws / "packages/journal_core/lib/src/a_part.dart",
            "part of 'a.dart';\nint aHelper() => 2;\n",
        )
        _write(
            ws / "packages/journal_core/lib/src/b.dart",
            "// import 'a.dart';\nint b() => 3;\n",
        )
        _write(
            ws / "packages/journal_core/test/a_test.dart",
            "import 'package:journal_core/journal_core.dart';\nvoid main() {}\n",
        )
        _write(
            ws / "packages/journal_core/test/b_only_test.dart",
            "import 'package:journal_core/src/b.dart';\nvoid main() {}\n",
        )
        _write(
            ws / "packages/journal_core/test_vectors/policy_vectors.json",
            '{"cases": []}\n',
        )
        _write(
            ws / "packages/journal_core/test/policy_vector_test.dart",
            "const f = 'policy_vectors.json';\nvoid main() {}\n",
        )

        _write(ws / "local_app/pubspec.yaml", "name: study_assistant_mobile\n")
        _write(
            ws / "local_app/lib/src/store.dart",
            "import 'package:journal_core/src/a.dart';\npart 'store_sync.dart';\n",
        )
        _write(
            ws / "local_app/lib/src/store_sync.dart",
            "part of 'store.dart';\n",
        )
        _write(
            ws / "local_app/lib/src/screen.dart",
            "import 'store.dart';\n",
        )
        _write(
            ws / "local_app/lib/src/unrelated.dart",
            "int u() => 0;\n",
        )
        _write(
            ws / "local_app/test/support/helper.dart",
            "import 'package:study_assistant_mobile/src/store.dart';\n",
        )
        _write(
            ws / "local_app/test/store_test.dart",
            "import 'support/helper.dart';\nvoid main() {}\n",
        )
        _write(
            ws / "local_app/test/screen_test.dart",
            "import 'package:study_assistant_mobile/src/screen.dart';\nvoid main() {}\n",
        )
        _write(
            ws / "local_app/test/unrelated_test.dart",
            "import 'package:study_assistant_mobile/src/unrelated.dart';\nvoid main() {}\n",
        )
        _write(
            ws / "local_app/test/guards/architecture_guard_test.dart",
            "void main() {}\n",
        )
        _write(
            ws / "local_app/test/guards/android_manifest_test.dart",
            "void main() {}\n",
        )

    def test_reverse_closure_follows_part_export_cross_package_and_test_support(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._build_synthetic_workspace(repo)

            # Editing a part file in journal_core propagates to a.dart -> journal_core.dart ->
            # journal_core/test/a_test.dart AND local_app/lib/src/store.dart -> helper/screen -> tests.
            selection = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/packages/journal_core/lib/src/a_part.dart"],
            )
            self.assertFalse(selection.requires_full)
            self.assertEqual(
                selection.pure_package_tests,
                {"journal_core": ["test/a_test.dart"]},
            )
            self.assertEqual(
                selection.local_app_tests,
                [
                    "test/guards/architecture_guard_test.dart",
                    "test/screen_test.dart",
                    "test/store_test.dart",
                ],
            )

    def test_commented_import_is_ignored_and_leaf_change_stays_narrow(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._build_synthetic_workspace(repo)

            selection = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/local_app/lib/src/unrelated.dart"],
            )
            self.assertFalse(selection.requires_full)
            self.assertEqual(selection.pure_package_tests, {})
            self.assertEqual(
                selection.local_app_tests,
                [
                    "test/guards/architecture_guard_test.dart",
                    "test/unrelated_test.dart",
                ],
            )

            # Editing a.dart must NOT select b_only_test.dart despite commented import in b.dart.
            sel_a = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/packages/journal_core/lib/src/a.dart"],
            )
            self.assertNotIn("test/b_only_test.dart", sel_a.pure_package_tests.get("journal_core", []))

    def test_vector_json_and_native_guard_mappings(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._build_synthetic_workspace(repo)

            vec_sel = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/packages/journal_core/test_vectors/policy_vectors.json"],
            )
            self.assertEqual(
                vec_sel.pure_package_tests,
                {"journal_core": ["test/policy_vector_test.dart"]},
            )
            self.assertEqual(vec_sel.local_app_tests, [])

            for android_rel in (
                "study_assistant-1.1.0/local_app/android/app/src/main/AndroidManifest.xml",
                "study_assistant-1.1.0/local_app/android/app/src/main/res/values/dimens.xml",
                "study_assistant-1.1.0/local_app/android/app/src/main/kotlin/com/example/studyassistant/MainActivity.kt",
                "study_assistant-1.1.0/local_app/android/app/build.gradle",
            ):
                android_sel = mod.select_affected_tests(repo, [android_rel])
                self.assertFalse(android_sel.requires_full, msg=android_rel)
                self.assertEqual(
                    android_sel.local_app_tests,
                    [
                        "test/guards/android_manifest_test.dart",
                        "test/guards/architecture_guard_test.dart",
                    ],
                    msg=android_rel,
                )

    def test_unmapped_workspace_file_fails_closed_while_docs_stay_empty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._build_synthetic_workspace(repo)

            unmapped = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/local_app/custom_config.json"],
            )
            self.assertTrue(unmapped.requires_full)
            self.assertTrue(unmapped.reasons)

            docs_only = mod.select_affected_tests(
                repo,
                ["docs/ai-workflow/DEV_STATE.md"],
            )
            self.assertFalse(docs_only.requires_full)
            self.assertEqual(docs_only.pure_package_tests, {})
            self.assertEqual(docs_only.local_app_tests, [])

    def test_pubspec_change_fails_closed_to_requires_full(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            self._build_synthetic_workspace(repo)

            sel = mod.select_affected_tests(
                repo,
                ["study_assistant-1.1.0/pubspec.lock"],
            )
            self.assertTrue(sel.requires_full)
            self.assertTrue(sel.reasons)

    def test_real_repo_smoke_selection_on_quiet_hours_policy(self) -> None:
        repo = Path(__file__).resolve().parents[1]
        sel = mod.select_affected_tests(
            repo,
            ["study_assistant-1.1.0/packages/journal_core/lib/src/services/deadline_quiet_hours_policy.dart"],
        )
        self.assertFalse(sel.requires_full)
        self.assertIn(
            "test/deadline_quiet_hours_policy_test.dart",
            sel.pure_package_tests.get("journal_core", []),
        )
        self.assertIn(
            "test/deadline_quiet_hours_vector_test.dart",
            sel.pure_package_tests.get("journal_core", []),
        )
        # Must also select dependent local_app tests (transitively through journal_core.dart).
        self.assertTrue(sel.local_app_tests)
        # Verify CLI JSON output parses cleanly.
        from io import StringIO
        import contextlib

        buf = StringIO()
        with contextlib.redirect_stdout(buf):
            rc = mod.main(
                [
                    "--repo",
                    str(repo),
                    "--files",
                    "study_assistant-1.1.0/packages/campus_client/test/fixtures/csust/electricity_balance.json",
                    "--json",
                ]
            )
        self.assertEqual(rc, 0)
        parsed = json.loads(buf.getvalue())
        self.assertEqual(
            parsed["pure_package_tests"],
            {"campus_client": ["test/csust_fixtures_test.dart"]},
        )


if __name__ == "__main__":
    unittest.main()
