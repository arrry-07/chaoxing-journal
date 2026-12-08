#!/usr/bin/env python3
"""Verify Pigeon schema manifest completeness and zero-drift generated outputs.

Per Ruling P4-2:
- Fails on missing declared outputs AND undeclared stray files in `pigeons/`,
  `lib/src/platform/generated/`, or `.../studyassistant/pigeon/`.
- Regenerates every schema into an isolated temp directory (formatting Dart
  outputs with `dart format`) and compares against committed outputs without
  mutating the working tree.
"""

from __future__ import annotations

import argparse
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


@dataclass(frozen=True)
class PigeonEntry:
    input_rel: str
    dart_out_rel: str
    kotlin_out_rel: str


PIGEON_MANIFEST: tuple[PigeonEntry, ...] = (
    PigeonEntry(
        input_rel="pigeons/interaction_and_migration.dart",
        dart_out_rel="lib/src/platform/generated/interaction_and_migration.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "InteractionAndMigrationPigeon.g.kt"
        ),
    ),
    PigeonEntry(
        input_rel="pigeons/credentials_and_keys.dart",
        dart_out_rel="lib/src/platform/generated/credentials_and_keys.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "CredentialsAndKeysPigeon.g.kt"
        ),
    ),
    PigeonEntry(
        input_rel="pigeons/permissions_and_links.dart",
        dart_out_rel="lib/src/platform/generated/permissions_and_links.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "PermissionsAndLinksPigeon.g.kt"
        ),
    ),
    PigeonEntry(
        input_rel="pigeons/files_and_backup.dart",
        dart_out_rel="lib/src/platform/generated/files_and_backup.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "FilesAndBackupPigeon.g.kt"
        ),
    ),
    PigeonEntry(
        input_rel="pigeons/background_worker.dart",
        dart_out_rel="lib/src/platform/generated/background_worker.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "BackgroundWorkerPigeon.g.kt"
        ),
    ),
    PigeonEntry(
        input_rel="pigeons/background_reminders.dart",
        dart_out_rel="lib/src/platform/generated/background_reminders.g.dart",
        kotlin_out_rel=(
            "android/app/src/main/kotlin/com/example/studyassistant/pigeon/"
            "BackgroundRemindersPigeon.g.kt"
        ),
    ),
)

PIGEON_INPUT_DIR = "pigeons"
DART_GENERATED_DIR = "lib/src/platform/generated"
KOTLIN_GENERATED_DIR = "android/app/src/main/kotlin/com/example/studyassistant/pigeon"


def _resolve_dart() -> str:
    for name in ("dart.bat", "dart"):
        found = shutil.which(name)
        if found:
            return found
    raise FileNotFoundError("dart executable not found in PATH")


def _normalize_text(raw: bytes) -> str:
    return raw.decode("utf-8").replace("\r\n", "\n")


def _list_rel_files(base_dir: Path, app_dir: Path) -> set[str]:
    if not base_dir.is_dir():
        return set()
    return {
        p.relative_to(app_dir).as_posix()
        for p in base_dir.rglob("*")
        if p.is_file()
    }


def check_manifest_inventory(
    app_dir: Path,
    manifest: Sequence[PigeonEntry] = PIGEON_MANIFEST,
) -> list[str]:
    """Validate that on-disk schema & generated files match the declared manifest exactly."""
    errors: list[str] = []

    expected_inputs = {e.input_rel for e in manifest}
    expected_dart = {e.dart_out_rel for e in manifest}
    expected_kotlin = {e.kotlin_out_rel for e in manifest}

    actual_inputs = _list_rel_files(app_dir / PIGEON_INPUT_DIR, app_dir)
    actual_dart = _list_rel_files(app_dir / DART_GENERATED_DIR, app_dir)
    actual_kotlin = _list_rel_files(app_dir / KOTLIN_GENERATED_DIR, app_dir)

    for label, expected, actual in (
        ("Pigeon schema inputs", expected_inputs, actual_inputs),
        ("Generated Dart outputs", expected_dart, actual_dart),
        ("Generated Kotlin outputs", expected_kotlin, actual_kotlin),
    ):
        missing = sorted(expected - actual)
        stray = sorted(actual - expected)
        if missing:
            errors.append(f"Missing {label}: {', '.join(missing)}")
        if stray:
            errors.append(f"Undeclared stray {label}: {', '.join(stray)}")

    return errors


def _default_run_pigeon(
    dart_cmd: str,
    app_dir: Path,
    entry: PigeonEntry,
    tmp_root: Path,
) -> None:
    (tmp_root / entry.dart_out_rel).parent.mkdir(parents=True, exist_ok=True)
    (tmp_root / entry.kotlin_out_rel).parent.mkdir(parents=True, exist_ok=True)
    base_path = tmp_root.as_posix().rstrip("/") + "/"
    proc = subprocess.run(
        [
            dart_cmd,
            "run",
            "pigeon",
            "--input",
            entry.input_rel,
            "--base_path",
            base_path,
        ],
        cwd=app_dir,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise RuntimeError(
            f"pigeon generation failed for {entry.input_rel} (exit={proc.returncode}): {detail}"
        )


def _default_format_dart(
    dart_cmd: str,
    app_dir: Path,
    files: Sequence[tuple[str, Path]],
) -> None:
    for rel, tmp_path in files:
        if not tmp_path.is_file():
            continue
        raw = tmp_path.read_text(encoding="utf-8")
        proc = subprocess.run(
            [dart_cmd, "format", "--output=show", "--stdin-name", rel],
            cwd=app_dir,
            input=raw,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout or "").strip()
            raise RuntimeError(
                f"dart format failed for {rel} (exit={proc.returncode}): {detail}"
            )
        tmp_path.write_text(proc.stdout, encoding="utf-8")


def verify_pigeon_freshness(
    app_dir: Path,
    manifest: Sequence[PigeonEntry] = PIGEON_MANIFEST,
    *,
    manifest_only: bool = False,
    dart_cmd: str | None = None,
    run_pigeon_fn: Callable[[str, Path, PigeonEntry, Path], None] | None = None,
    format_dart_fn: Callable[[str, Path, Sequence[tuple[str, Path]]], None] | None = None,
) -> list[str]:
    """Return a list of error strings (empty means PASS)."""
    errors = check_manifest_inventory(app_dir, manifest)
    if errors or manifest_only:
        return errors

    resolved_dart = dart_cmd or _resolve_dart()
    generator = run_pigeon_fn or _default_run_pigeon
    formatter = format_dart_fn or _default_format_dart

    with tempfile.TemporaryDirectory(prefix="pigeon-freshness-") as tmp_root_str:
        tmp_root = Path(tmp_root_str)
        tmp_dart_files: list[tuple[PigeonEntry, Path, Path]] = []
        for entry in manifest:
            tmp_dart = tmp_root / entry.dart_out_rel
            tmp_kotlin = tmp_root / entry.kotlin_out_rel
            generator(resolved_dart, app_dir, entry, tmp_root)
            tmp_dart_files.append((entry, tmp_dart, tmp_kotlin))

        formatter(
            resolved_dart,
            app_dir,
            [(entry.dart_out_rel, d) for entry, d, _ in tmp_dart_files],
        )

        for entry, tmp_dart, tmp_kotlin in tmp_dart_files:
            for rel, tmp_path in (
                (entry.dart_out_rel, tmp_dart),
                (entry.kotlin_out_rel, tmp_kotlin),
            ):
                actual_path = app_dir / rel
                if not tmp_path.is_file():
                    errors.append(f"Regeneration did not produce expected file: {rel}")
                    continue
                if _normalize_text(actual_path.read_bytes()) != _normalize_text(
                    tmp_path.read_bytes()
                ):
                    errors.append(
                        f"Generated Pigeon output is stale: {rel} "
                        "(run `dart run tool/run_pigeon.dart` inside study_assistant-1.1.0/local_app)"
                    )

    return errors


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--app-dir",
        type=Path,
        default=Path(__file__).resolve().parents[1] / "study_assistant-1.1.0" / "local_app",
        help="Path to study_assistant-1.1.0/local_app",
    )
    parser.add_argument(
        "--manifest-only",
        action="store_true",
        help="Only check declared input/output file inventory without invoking dart run pigeon",
    )
    args = parser.parse_args(argv)
    try:
        errors = verify_pigeon_freshness(
            args.app_dir.resolve(),
            manifest_only=args.manifest_only,
        )
    except Exception as exc:
        print(f"[FAIL] Pigeon freshness check errored: {exc}", file=sys.stderr)
        return 1
    if errors:
        for err in errors:
            print(f"[FAIL] {err}", file=sys.stderr)
        return 1
    mode = "manifest-only" if args.manifest_only else "full byte-for-byte"
    print(
        f"[PASS] Pigeon freshness verified ({mode}, {len(PIGEON_MANIFEST)} schemas, "
        f"{len(PIGEON_MANIFEST) * 2} generated outputs)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
