#!/usr/bin/env python3
"""Unit tests for scripts/check_governance_ratchets.py."""

from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest

SCRIPTS_DIR = Path(__file__).resolve().parent
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import check_governance_ratchets as mod  # noqa: E402


class GovernanceRatchetsTests(unittest.TestCase):
    def test_count_class_fields_counts_multi_vars_and_skips_methods(self) -> None:
        src = """
        class AssignmentStore extends ChangeNotifier {
          static const a = 1;
          AssignmentStore({required this.x});
          final int x;
          bool _f1 = false, _f2 = false, _f3 = false;
          int get computed => x + 1;
          void doWork() { final local = 1; }
          Future<void> asyncWork() async => Future.value();
          final void Function(int, int) callback = (a, b) {};
        }
        """
        # a, x, _f1, _f2, _f3, callback = 6
        self.assertEqual(mod.count_class_fields(src, "AssignmentStore"), 6)

    def test_evaluate_ratchets_enforces_upper_and_reload_lower_bounds(self) -> None:
        config = {
            "assignment_store_fields_max": 10,
            "assignment_store_lib_importers_max": 5,
            "local_repository_lines_max": 100,
            "shared_preferences_lib_files_max": 3,
            "prefs_reload_calls_min": 30,
            "prefs_reload_calls_max": 30,
            "method_channel_ctors_max": 2,
            "method_channel_invokes_max": 4,
            "mock_initial_values_calls_max": 10,
            "business_ui_mock_initial_values_calls_max": 0,
            "business_ui_seed_raw_calls_max": 5,
            "silent_catch_underscore_max": 5,
            "undocumented_silent_catch_underscore_max": 2,
            "raw_from_environment_outside_config": 0,
            "snapshot_named_tests": 0,
            "ui_spacing_literals_max": 10,
            "ui_radius_literals_max": 5,
            "ui_duration_literals_max": 3,
        }
        passing = {
            "assignment_store_fields": 10,
            "assignment_store_lib_importers": 5,
            "local_repository_lines": 100,
            "shared_preferences_lib_files": 3,
            "prefs_reload_calls": 30,
            "method_channel_ctors": 2,
            "method_channel_invokes": 4,
            "mock_initial_values_calls": 10,
            "business_ui_mock_initial_values_calls": 0,
            "business_ui_seed_raw_calls": 5,
            "silent_catch_underscore": 5,
            "undocumented_silent_catch_underscore": 2,
            "raw_from_environment_outside_config": 0,
            "snapshot_named_tests": 0,
            "ui_spacing_literals": 10,
            "ui_radius_literals": 5,
            "ui_duration_literals": 3,
        }
        self.assertEqual(mod.evaluate_ratchets(passing, config), [])

        regressed = dict(passing, raw_from_environment_outside_config=1, prefs_reload_calls=29)
        failures = mod.evaluate_ratchets(regressed, config)
        self.assertEqual(len(failures), 2)
        self.assertTrue(any("raw_from_environment_outside_config" in f for f in failures))
        self.assertTrue(any("prefs_reload_calls_min" in f for f in failures))

    def test_real_repo_passes_ratchets(self) -> None:
        repo = Path(__file__).resolve().parents[1]
        self.assertEqual(mod.main(["--repo", str(repo)]), 0)

    def test_snapshot_test_detection_across_workspace_packages(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            pkg_test = repo / "study_assistant-1.1.0" / "packages" / "journal_core" / "test"
            pkg_test.mkdir(parents=True)
            (repo / "study_assistant-1.1.0" / "packages" / "journal_core" / "pubspec.yaml").write_text(
                "name: journal_core\n", encoding="utf-8"
            )
            (pkg_test / "home_v1903_test.dart").write_text("void main() {}\n", encoding="utf-8")
            (pkg_test / "backup_schema_v6_test.dart").write_text("void main() {}\n", encoding="utf-8")
            metrics = mod.measure_metrics(repo)
            self.assertEqual(metrics["snapshot_named_tests"], 1)

    def test_business_ui_mock_initial_values_enforces_zero_outside_allowlist(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            app_test = repo / "study_assistant-1.1.0" / "local_app" / "test"
            (app_test / "services").mkdir(parents=True)
            (app_test / "features").mkdir(parents=True)
            (app_test / "services" / "repo_contract_test.dart").write_text(
                "void main() { SharedPreferences.setMockInitialValues({}); }\n",
                encoding="utf-8",
            )
            (app_test / "features" / "home_ui_test.dart").write_text(
                "void main() { SharedPreferences.setMockInitialValues({}); }\n",
                encoding="utf-8",
            )
            allowlist = {
                "study_assistant-1.1.0/local_app/test/services/repo_contract_test.dart",
            }
            metrics = mod.measure_metrics(repo, mock_initial_values_allowlist=allowlist)
            self.assertEqual(metrics["mock_initial_values_calls"], 2)
            self.assertEqual(metrics["business_ui_mock_initial_values_calls"], 1)

            cfg = {
                "assignment_store_fields_max": 0,
                "assignment_store_lib_importers_max": 0,
                "local_repository_lines_max": 0,
                "shared_preferences_lib_files_max": 0,
                "prefs_reload_calls_min": 0,
                "prefs_reload_calls_max": 0,
                "method_channel_ctors_max": 0,
                "method_channel_invokes_max": 0,
                "mock_initial_values_calls_max": 2,
                "business_ui_mock_initial_values_calls_max": 0,
                "business_ui_seed_raw_calls_max": 0,
                "silent_catch_underscore_max": 0,
                "undocumented_silent_catch_underscore_max": 0,
                "raw_from_environment_outside_config": 0,
                "snapshot_named_tests": 0,
                "ui_spacing_literals_max": 0,
                "ui_radius_literals_max": 0,
                "ui_duration_literals_max": 0,
            }
            failures = mod.evaluate_ratchets(metrics, cfg)
            self.assertEqual(len(failures), 1)
            self.assertIn("business_ui_mock_initial_values_calls", failures[0])

    def test_business_ui_seed_raw_ratchet_counts_outside_allowlist_and_ignores_comments(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            app_test = repo / "study_assistant-1.1.0" / "local_app" / "test"
            (app_test / "support").mkdir(parents=True)
            (app_test / "features").mkdir(parents=True)
            (app_test / "support" / "test_assembler.dart").write_text(
                "abstract final class TestStorageSeeder { static void seedRaw(Map<String, Object> v) {} static void empty() => seedRaw({}); }\n",
                encoding="utf-8",
            )
            (app_test / "features" / "home_ui_test.dart").write_text(
                "// TestStorageSeeder.seedRaw({'ignored': true});\n"
                "const note = 'seedRaw(ignored)';\n"
                "void main() {\n"
                "  final url = 'https://example.invalid'; TestStorageSeeder.seedRaw({'u': url});\n"
                "  TestStorageSeeder.seedRaw({'k': 2});\n"
                "}\n",
                encoding="utf-8",
            )
            allowlist = {
                "study_assistant-1.1.0/local_app/test/support/test_assembler.dart",
            }
            metrics = mod.measure_metrics(repo, mock_initial_values_allowlist=allowlist)
            self.assertEqual(metrics["business_ui_seed_raw_calls"], 2)

            cfg = {
                "assignment_store_fields_max": 0,
                "assignment_store_lib_importers_max": 0,
                "local_repository_lines_max": 0,
                "shared_preferences_lib_files_max": 0,
                "prefs_reload_calls_min": 0,
                "prefs_reload_calls_max": 0,
                "method_channel_ctors_max": 0,
                "method_channel_invokes_max": 0,
                "mock_initial_values_calls_max": 0,
                "business_ui_mock_initial_values_calls_max": 0,
                "business_ui_seed_raw_calls_max": 2,
                "silent_catch_underscore_max": 0,
                "undocumented_silent_catch_underscore_max": 0,
                "raw_from_environment_outside_config": 0,
                "snapshot_named_tests": 0,
                "ui_spacing_literals_max": 0,
                "ui_radius_literals_max": 0,
                "ui_duration_literals_max": 0,
            }
            self.assertEqual(mod.evaluate_ratchets(metrics, cfg), [])

            tighter = dict(cfg, business_ui_seed_raw_calls_max=1)
            failures = mod.evaluate_ratchets(metrics, tighter)
            self.assertEqual(len(failures), 1)
            self.assertIn("business_ui_seed_raw_calls", failures[0])

    def test_shared_preferences_lib_files_allowlist_is_exact_path_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            demo_dir = repo / "study_assistant-1.1.0" / "local_app" / "lib" / "src" / "demo"
            svc_dir = repo / "study_assistant-1.1.0" / "local_app" / "lib" / "src" / "services"
            demo_dir.mkdir(parents=True)
            svc_dir.mkdir(parents=True)
            (demo_dir / "demo_memory_storage.dart").write_text(
                "import 'package:shared_preferences/shared_preferences.dart';\n"
                "void reset() { SharedPreferences.setMockInitialValues({}); }\n",
                encoding="utf-8",
            )
            (demo_dir / "demo_unlisted.dart").write_text(
                "import 'package:shared_preferences/shared_preferences.dart';\n"
                "Future<void> bad() async { await SharedPreferences.getInstance(); }\n",
                encoding="utf-8",
            )
            (svc_dir / "real_service.dart").write_text(
                "import 'package:shared_preferences/shared_preferences.dart';\n"
                "Future<void> load() async { await SharedPreferences.getInstance(); }\n",
                encoding="utf-8",
            )
            sp_allowlist = {
                "study_assistant-1.1.0/local_app/lib/src/demo/demo_memory_storage.dart",
            }
            metrics = mod.measure_metrics(
                repo,
                shared_preferences_lib_files_allowlist=sp_allowlist,
            )
            # Only the exact allowlisted path is excluded; sibling file under demo/ is still counted.
            self.assertEqual(metrics["shared_preferences_lib_files"], 2)

            cfg = {
                "assignment_store_fields_max": 0,
                "assignment_store_lib_importers_max": 0,
                "local_repository_lines_max": 0,
                "shared_preferences_lib_files_max": 1,
                "prefs_reload_calls_min": 0,
                "prefs_reload_calls_max": 0,
                "method_channel_ctors_max": 0,
                "method_channel_invokes_max": 0,
                "mock_initial_values_calls_max": 0,
                "business_ui_mock_initial_values_calls_max": 0,
                "business_ui_seed_raw_calls_max": 0,
                "silent_catch_underscore_max": 0,
                "undocumented_silent_catch_underscore_max": 0,
                "raw_from_environment_outside_config": 0,
                "snapshot_named_tests": 0,
                "ui_spacing_literals_max": 0,
                "ui_radius_literals_max": 0,
                "ui_duration_literals_max": 0,
            }
            failures = mod.evaluate_ratchets(metrics, cfg)
            self.assertEqual(len(failures), 1)
            self.assertIn("shared_preferences_lib_files", failures[0])

    def test_ui_token_literal_ratchets_count_app_and_features_excluding_tokens_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            app_dir = repo / "study_assistant-1.1.0" / "local_app" / "lib" / "src" / "app"
            feat_dir = repo / "study_assistant-1.1.0" / "local_app" / "lib" / "src" / "features"
            svc_dir = repo / "study_assistant-1.1.0" / "local_app" / "lib" / "src" / "services"
            app_dir.mkdir(parents=True)
            feat_dir.mkdir(parents=True)
            svc_dir.mkdir(parents=True)
            (app_dir / "journal_tokens.dart").write_text(
                "abstract final class JournalDurations { static const fast = Duration(milliseconds: 120); }\n"
                "abstract final class JournalRadii { static const xsRadius = Radius.circular(6); }\n",
                encoding="utf-8",
            )
            (feat_dir / "sample_screen.dart").write_text(
                "// EdgeInsets.all(14) ignored in comments\n"
                "const a = EdgeInsets.all(14);\n"
                "const b = EdgeInsets.symmetric(horizontal: 10, vertical: JournalSpacing.sm);\n"
                "const c = SizedBox(height: 6);\n"
                "final d = BorderRadius.circular(12);\n"
                "const e = Duration(milliseconds: 200);\n",
                encoding="utf-8",
            )
            (svc_dir / "ignored_service.dart").write_text(
                "const x = Duration(milliseconds: 250);\n",
                encoding="utf-8",
            )
            metrics = mod.measure_metrics(repo)
            self.assertEqual(metrics["ui_spacing_literals"], 3)
            self.assertEqual(metrics["ui_radius_literals"], 1)
            self.assertEqual(metrics["ui_duration_literals"], 1)

            cfg = {
                "assignment_store_fields_max": 0,
                "assignment_store_lib_importers_max": 0,
                "local_repository_lines_max": 0,
                "shared_preferences_lib_files_max": 0,
                "prefs_reload_calls_min": 0,
                "prefs_reload_calls_max": 0,
                "method_channel_ctors_max": 0,
                "method_channel_invokes_max": 0,
                "mock_initial_values_calls_max": 0,
                "business_ui_mock_initial_values_calls_max": 0,
                "business_ui_seed_raw_calls_max": 0,
                "silent_catch_underscore_max": 0,
                "undocumented_silent_catch_underscore_max": 0,
                "raw_from_environment_outside_config": 0,
                "snapshot_named_tests": 0,
                "ui_spacing_literals_max": 2,
                "ui_radius_literals_max": 1,
                "ui_duration_literals_max": 0,
            }
            failures = mod.evaluate_ratchets(metrics, cfg)
            self.assertEqual(len(failures), 2)
            self.assertTrue(any("ui_spacing_literals" in f for f in failures))
            self.assertTrue(any("ui_duration_literals" in f for f in failures))

    def test_ui_scale_counter_catches_nested_parens_multi_sizedbox_leading_dot_and_digit_sep(self) -> None:
        # 1. EdgeInsets with nested call in sibling arg still counts literal sibling.
        self.assertEqual(
            mod.count_ui_scale_literals("final x = EdgeInsets.only(left: 8, bottom: foo());"),
            (1, 0, 0),
        )
        # 2. Multi-dimension spacer SizedBox counts both width and height; child-bearing box is widget sizing.
        self.assertEqual(
            mod.count_ui_scale_literals("const x = SizedBox(width: 8, height: 12);"),
            (2, 0, 0),
        )
        self.assertEqual(
            mod.count_ui_scale_literals("const x = SizedBox(width: 18, height: 18, child: Icon(Icons.add));"),
            (0, 0, 0),
        )
        # 3. Leading-dot decimal radius literal.
        self.assertEqual(
            mod.count_ui_scale_literals("const r = Radius.circular(.5);"),
            (0, 1, 0),
        )
        # 4. Underscore digit separator in millisecond duration literal.
        self.assertEqual(
            mod.count_ui_scale_literals("const d = Duration(milliseconds: 1_000);"),
            (0, 0, 1),
        )
        # 5. EdgeInsetsDirectional spacing literals present in repo are tracked.
        self.assertEqual(
            mod.count_ui_scale_literals(
                "const p = EdgeInsetsDirectional.only(start: 16, end: 12);\n"
                "const q = EdgeInsetsDirectional.fromSTEB(16, 2, 12, 2);\n"
            ),
            (6, 0, 0),
        )

    def test_undocumented_silent_catch_underscore_requires_justification_comment(self) -> None:
        src = (
            "void f() {\n"
            "  // intentional fallback for corrupted legacy blob\n"
            "  try { a(); } catch (_) {}\n"
            "  try { b(); } catch (_) { /* ignore */ }\n"
            "  try {\n"
            "    c();\n"
            "  } catch (_, _) {\n"
            "    // best-effort cleanup\n"
            "  }\n"
            "  try {\n"
            "    d();\n"
            "  } catch (_) {\n"
            "    fallback();\n"
            "  }\n"
            "}\n"
        )
        self.assertEqual(mod.count_silent_catch_underscore(src), (4, 1))

    def test_evaluate_analyzer_baseline_checks_strict_modes_and_pigeon_version(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            app = repo / "study_assistant-1.1.0" / "local_app"
            pkg = repo / "study_assistant-1.1.0" / "packages" / "journal_core"
            app.mkdir(parents=True)
            pkg.mkdir(parents=True)
            (app / "analysis_options.yaml").write_text(
                "analyzer:\n  language:\n    strict-casts: true\n    strict-raw-types: true\n",
                encoding="utf-8",
            )
            (app / "pubspec.yaml").write_text(
                "dev_dependencies:\n  pigeon: 27.3.0\n",
                encoding="utf-8",
            )
            (pkg / "pubspec.yaml").write_text("name: journal_core\n", encoding="utf-8")
            (pkg / "analysis_options.yaml").write_text(
                "analyzer:\n  language:\n    strict-casts: true\n    strict-inference: true\n    strict-raw-types: true\n",
                encoding="utf-8",
            )
            cfg = {
                "analyzer_baseline": {
                    "strict_casts_enabled": True,
                    "strict_inference_issues_max": 96,
                    "pure_packages_strict_all": True,
                    "pigeon_version": "27.3.0",
                }
            }
            self.assertEqual(mod.evaluate_analyzer_baseline(repo, cfg), [])

            # Regress local_app strict-casts, pure package strict-inference, and pigeon pin.
            (app / "analysis_options.yaml").write_text("analyzer:\n  language:\n    strict-casts: false\n", encoding="utf-8")
            (pkg / "analysis_options.yaml").write_text(
                "analyzer:\n  language:\n    strict-casts: true\n    strict-raw-types: true\n",
                encoding="utf-8",
            )
            (app / "pubspec.yaml").write_text("dev_dependencies:\n  pigeon: 28.0.0\n", encoding="utf-8")
            failures = mod.evaluate_analyzer_baseline(repo, cfg)
            self.assertEqual(len(failures), 3)
            self.assertTrue(any("strict-casts" in f for f in failures))
            self.assertTrue(any("strict-inference" in f for f in failures))
            self.assertTrue(any("pigeon=" in f for f in failures))

    def test_check_strict_inference_baseline_counts_and_restores_yaml(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            app = repo / "study_assistant-1.1.0" / "local_app"
            app.mkdir(parents=True)
            opts = app / "analysis_options.yaml"
            original = "analyzer:\n  language:\n    strict-casts: true\n    strict-raw-types: true\n"
            opts.write_text(original, encoding="utf-8")

            saw_strict_inference = []

            def fake_runner(cmd, **kwargs):
                saw_strict_inference.append("strict-inference: true" in opts.read_text(encoding="utf-8"))
                return type(
                    "Proc",
                    (),
                    {
                        "returncode": 1,
                        "stdout": (
                            "   info - a.dart:1:1 - inference_failure_on_function_invocation\n"
                            "   info - b.dart:2:2 - inference_failure_on_collection_literal\n"
                        ),
                        "stderr": "",
                    },
                )()

            self.assertEqual(
                mod.check_strict_inference_baseline(repo, 2, dart_cmd="dart", runner=fake_runner),
                [],
            )
            self.assertEqual(saw_strict_inference, [True])
            self.assertEqual(opts.read_text(encoding="utf-8"), original)

            failures = mod.check_strict_inference_baseline(repo, 1, dart_cmd="dart", runner=fake_runner)
            self.assertEqual(len(failures), 1)
            self.assertIn("actual 2 > max 1", failures[0])
            self.assertEqual(opts.read_text(encoding="utf-8"), original)

    def test_cli_fails_when_config_missing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(mod.main(["--repo", tmp]), 1)


if __name__ == "__main__":
    unittest.main()
