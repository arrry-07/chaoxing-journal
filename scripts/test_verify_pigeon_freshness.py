#!/usr/bin/env python3
"""Unit tests for scripts/verify_pigeon_freshness.py."""

from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import verify_pigeon_freshness as vpf


class VerifyPigeonFreshnessTest(unittest.TestCase):
    def _seed_workspace(self, root: Path, manifest: tuple[vpf.PigeonEntry, ...]) -> None:
        for entry in manifest:
            for rel, body in (
                (entry.input_rel, f"// schema {entry.input_rel}\n"),
                (entry.dart_out_rel, f"// dart {entry.input_rel}\n"),
                (entry.kotlin_out_rel, f"// kotlin {entry.input_rel}\n"),
            ):
                p = root / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(body, encoding="utf-8")

    def _fake_generator(
        self,
        _dart: str,
        _app_dir: Path,
        entry: vpf.PigeonEntry,
        tmp_root: Path,
    ) -> None:
        tmp_dart = tmp_root / entry.dart_out_rel
        tmp_kotlin = tmp_root / entry.kotlin_out_rel
        tmp_dart.parent.mkdir(parents=True, exist_ok=True)
        tmp_kotlin.parent.mkdir(parents=True, exist_ok=True)
        tmp_dart.write_text(f"// dart {entry.input_rel}\n", encoding="utf-8")
        tmp_kotlin.write_text(f"// kotlin {entry.input_rel}\n", encoding="utf-8")

    def _noop_formatter(self, _dart: str, _app_dir: Path, _files: object) -> None:
        return None

    def test_exact_manifest_and_matching_bytes_pass(self) -> None:
        manifest = (vpf.PIGEON_MANIFEST[0],)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = Path(tmp)
            self._seed_workspace(app_dir, manifest)
            errors = vpf.verify_pigeon_freshness(
                app_dir,
                manifest=manifest,
                dart_cmd="dart",
                run_pigeon_fn=self._fake_generator,
                format_dart_fn=self._noop_formatter,
            )
            self.assertEqual(errors, [])

    def test_missing_generated_file_fails(self) -> None:
        manifest = (vpf.PIGEON_MANIFEST[0],)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = Path(tmp)
            self._seed_workspace(app_dir, manifest)
            (app_dir / manifest[0].kotlin_out_rel).unlink()
            errors = vpf.verify_pigeon_freshness(app_dir, manifest=manifest, manifest_only=True)
            self.assertEqual(len(errors), 1)
            self.assertIn("Missing Generated Kotlin outputs", errors[0])

    def test_undeclared_stray_file_fails(self) -> None:
        manifest = (vpf.PIGEON_MANIFEST[0],)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = Path(tmp)
            self._seed_workspace(app_dir, manifest)
            stray_dart = app_dir / vpf.DART_GENERATED_DIR / "stray.g.dart"
            stray_dart.write_text("// stray\n", encoding="utf-8")
            stray_input = app_dir / vpf.PIGEON_INPUT_DIR / "orphan.dart"
            stray_input.write_text("// orphan\n", encoding="utf-8")
            errors = vpf.verify_pigeon_freshness(app_dir, manifest=manifest, manifest_only=True)
            joined = "\n".join(errors)
            self.assertIn("Undeclared stray Pigeon schema inputs", joined)
            self.assertIn("orphan.dart", joined)
            self.assertIn("Undeclared stray Generated Dart outputs", joined)
            self.assertIn("stray.g.dart", joined)

    def test_stale_content_drift_fails(self) -> None:
        manifest = (vpf.PIGEON_MANIFEST[0],)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = Path(tmp)
            self._seed_workspace(app_dir, manifest)
            (app_dir / manifest[0].dart_out_rel).write_text("// hand edited\n", encoding="utf-8")
            errors = vpf.verify_pigeon_freshness(
                app_dir,
                manifest=manifest,
                dart_cmd="dart",
                run_pigeon_fn=self._fake_generator,
                format_dart_fn=self._noop_formatter,
            )
            self.assertEqual(len(errors), 1)
            self.assertIn("stale", errors[0])
            self.assertIn(manifest[0].dart_out_rel, errors[0])

    def test_crlf_and_lf_normalized_as_equivalent(self) -> None:
        manifest = (vpf.PIGEON_MANIFEST[0],)
        with tempfile.TemporaryDirectory() as tmp:
            app_dir = Path(tmp)
            self._seed_workspace(app_dir, manifest)
            (app_dir / manifest[0].kotlin_out_rel).write_bytes(
                f"// kotlin {manifest[0].input_rel}\r\n".encode("utf-8")
            )
            errors = vpf.verify_pigeon_freshness(
                app_dir,
                manifest=manifest,
                dart_cmd="dart",
                run_pigeon_fn=self._fake_generator,
                format_dart_fn=self._noop_formatter,
            )
            self.assertEqual(errors, [])

    def test_repo_manifest_matches_tool_run_pigeon(self) -> None:
        repo = Path(__file__).resolve().parents[1]
        run_pigeon = (
            repo / "study_assistant-1.1.0" / "local_app" / "tool" / "run_pigeon.dart"
        ).read_text(encoding="utf-8")
        for entry in vpf.PIGEON_MANIFEST:
            self.assertIn(entry.input_rel, run_pigeon)
            self.assertIn(entry.dart_out_rel, run_pigeon)
            self.assertIn(entry.kotlin_out_rel, run_pigeon)


if __name__ == "__main__":
    unittest.main()
