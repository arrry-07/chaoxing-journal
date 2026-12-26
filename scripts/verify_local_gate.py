#!/usr/bin/env python3
"""Unified local verification gate matching repository AGENTS & VALIDATION rules."""

from __future__ import annotations

import argparse
import codecs
from collections import deque
from collections.abc import Mapping, Sequence
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from typing import Any

DEFAULT_TEST_CASE_TIMEOUT = "30s"
DEFAULT_QUICK_FLUTTER_TIMEOUT_SECONDS = 300
DEFAULT_FULL_FLUTTER_TIMEOUT_SECONDS = 900
DEFAULT_WINDOWS_FULL_FLUTTER_CONCURRENCY = 2
MIN_RELEASE_FREE_DISK_BYTES = 4 * 1024 * 1024 * 1024
FORMAT_BATCH_SIZE = 40
_FLUTTER_PROGRESS_RE = re.compile(r"^\d+:\d{2}(?::\d{2})?\s+[+\-~]")
_ANSI_ESCAPE_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
_KNOWN_TZ_OFFSETS_MINUTES: dict[str, set[int]] = {
    "UTC": {0},
    "UTC0": {0},
    "Etc/UTC": {0},
    "GMT": {0},
    "Asia/Shanghai": {480},
    "America/Los_Angeles": {-480, -420},
}


def _resolve_tool(*names: str) -> str:
    for name in names:
        found = shutil.which(name)
        if found:
            return found
    raise FileNotFoundError(f"Tool not found in PATH: {', '.join(names)}")


def _python_utf8_env(base_env: Mapping[str, str] | None = None) -> dict[str, str]:
    """Return a copy of the environment forcing UTF-8 I/O for Python subprocesses."""
    env = dict(os.environ if base_env is None else base_env)
    env["PYTHONUTF8"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def _resolve_flutter_concurrency(
    requested: int | None,
    *,
    is_full_suite: bool,
    platform: str = sys.platform,
) -> int | None:
    """Resolve `flutter test --concurrency`, capping Windows full-suite runs to avoid OOM."""
    if requested is not None:
        return requested if requested > 0 else None
    if is_full_suite and platform == "win32":
        return DEFAULT_WINDOWS_FULL_FLUTTER_CONCURRENCY
    return None


def _check_disk_space(
    path: Path,
    *,
    min_free_bytes: int = MIN_RELEASE_FREE_DISK_BYTES,
) -> tuple[bool, str]:
    usage = shutil.disk_usage(path)
    free_gb = usage.free / (1024**3)
    min_gb = min_free_bytes / (1024**3)
    ok = usage.free >= min_free_bytes
    detail = f"{path.drive or str(path)} free={free_gb:.2f} GiB (required >= {min_gb:.1f} GiB)"
    return ok, detail


def _probe_dart_tz_offset_minutes(
    dart_cmd: str,
    env: Mapping[str, str],
) -> int:
    with tempfile.TemporaryDirectory() as tmp:
        probe = Path(tmp) / "tz_probe.dart"
        probe.write_text(
            "void main() => print(DateTime.now().timeZoneOffset.inMinutes);\n",
            encoding="utf-8",
        )
        proc = subprocess.run(
            [dart_cmd, "run", str(probe)],
            env=dict(env),
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
    if proc.returncode != 0:
        raise RuntimeError(
            f"[FAIL] Dart TZ sanity probe failed (exit={proc.returncode}): {(proc.stderr or proc.stdout).strip()}"
        )
    lines = [line.strip() for line in proc.stdout.splitlines() if line.strip()]
    if not lines:
        raise RuntimeError("[FAIL] Dart TZ sanity probe produced no output")
    return int(lines[-1])


def _verify_tz_override(
    tz_value: str | None,
    *,
    dart_cmd: str,
    platform: str = sys.platform,
    env: Mapping[str, str] | None = None,
    probe_fn=None,
) -> str | None:
    """Fail closed when TZ override (e.g. IANA zone on Windows UCRT) silently falls back to UTC."""
    normalized = (tz_value or "").strip()
    if not normalized:
        return None
    effective_env = dict(os.environ if env is None else env)
    effective_env["TZ"] = normalized
    actual_minutes = (probe_fn or _probe_dart_tz_offset_minutes)(dart_cmd, effective_env)
    expected = _KNOWN_TZ_OFFSETS_MINUTES.get(normalized)
    if expected is not None and actual_minutes not in expected:
        hint = (
            " Windows UCRT ignores IANA Area/Location TZ names and silently falls back to UTC; "
            "use POSIX TZ (e.g. CST-8 / PST8PDT) or run multi-timezone verification on Linux/CI."
            if platform == "win32"
            else ""
        )
        raise RuntimeError(
            f"[FAIL] TZ override sanity failed: TZ={normalized!r} produced Dart offset "
            f"{actual_minutes:+d}m (expected {sorted(expected)}m).{hint}"
        )
    if expected is None and platform == "win32" and "/" in normalized and actual_minutes == 0:
        raise RuntimeError(
            f"[FAIL] TZ override sanity failed on Windows: IANA TZ={normalized!r} silently fell back "
            "to UTC (+0m) under UCRT; use a POSIX TZ string or run multi-timezone checks on Linux/CI."
        )
    return f"TZ={normalized} -> Dart offset {actual_minutes:+d}m"


def _run_step(
    label: str,
    cmd: list[str],
    cwd: Path,
    *,
    env: Mapping[str, str] | None = None,
) -> None:
    print(f"==> {label}")
    proc = subprocess.run(cmd, cwd=cwd, env=env)
    if proc.returncode != 0:
        raise RuntimeError(f"[FAIL] {label} (exit={proc.returncode})")
    print(f"[PASS] {label}")


def _build_dart_analyze_cmd(
    dart_cmd: str,
    targets: Sequence[str],
    *,
    fatal_infos: bool = False,
) -> list[str]:
    cmd = [dart_cmd, "analyze"]
    if fatal_infos:
        cmd.append("--fatal-infos")
    cmd.extend(targets)
    return cmd


def _build_analyze_steps(
    dart_cmd: str,
    pure_packages: Sequence[Path],
    app_dir: Path,
) -> list[tuple[str, list[str], Path]]:
    steps: list[tuple[str, list[str], Path]] = []
    for pkg_dir in pure_packages:
        pkg_targets = [
            sub for sub in ("lib", "test") if (pkg_dir / sub).is_dir()
        ]
        if pkg_targets:
            steps.append(
                (
                    f"Dart static analysis ({pkg_dir.name}: {', '.join(pkg_targets)})",
                    _build_dart_analyze_cmd(dart_cmd, pkg_targets, fatal_infos=True),
                    pkg_dir,
                )
            )
    analyze_targets = ["lib", "test"]
    if any((app_dir / "tool").rglob("*.dart")):
        analyze_targets.append("tool")
    if any((app_dir / "pigeons").rglob("*.dart")):
        analyze_targets.append("pigeons")
    # CI runs `flutter analyze --no-pub` for local_app, which treats infos as fatal.
    steps.append(
        (
            f"Dart static analysis (local_app: {', '.join(analyze_targets)})",
            _build_dart_analyze_cmd(dart_cmd, analyze_targets, fatal_infos=True),
            app_dir,
        )
    )
    return steps


def _build_flutter_test_cmd(
    flutter_cmd: str,
    tests: Sequence[str],
    *,
    test_case_timeout: str | None = DEFAULT_TEST_CASE_TIMEOUT,
    concurrency: int | None = None,
) -> list[str]:
    cmd = [flutter_cmd, "--no-version-check", "test", "--no-pub"]
    normalized = (test_case_timeout or "").strip()
    if normalized:
        cmd.extend(
            [
                "--timeout",
                "none" if normalized.lower() == "none" else normalized,
            ]
        )
    if concurrency is not None and concurrency > 0:
        cmd.extend(["--concurrency", str(concurrency)])
    if tests:
        cmd.extend(tests)
    return cmd


def _terminate_process_tree(proc: subprocess.Popen[Any]) -> None:
    if proc.poll() is not None:
        return
    if sys.platform == "win32":
        subprocess.run(
            ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
    else:
        try:
            os.killpg(proc.pid, 9)
        except OSError:
            pass
    try:
        proc.kill()
    except OSError:
        pass
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass


def _run_flutter_step(
    label: str,
    cmd: list[str],
    cwd: Path,
    *,
    timeout_seconds: int | None,
) -> None:
    suffix = f" (hard timeout: {timeout_seconds}s)" if timeout_seconds and timeout_seconds > 0 else ""
    print(f"==> {label}{suffix}", flush=True)
    started = time.monotonic()
    proc: subprocess.Popen[bytes] = subprocess.Popen(
        cmd,
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=(sys.platform != "win32"),
    )

    state_lock = threading.Lock()
    recent_lines: deque[str] = deque(maxlen=10)
    last_test_line: str | None = None
    partial_line = ""

    def _record_segment(segment: str) -> None:
        nonlocal last_test_line
        cleaned = _ANSI_ESCAPE_RE.sub("", segment).strip()
        if not cleaned:
            return
        with state_lock:
            recent_lines.append(cleaned)
            if _FLUTTER_PROGRESS_RE.match(cleaned):
                last_test_line = cleaned

    def _drain_output() -> None:
        nonlocal partial_line
        if proc.stdout is None:
            return
        decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
        fd = proc.stdout.fileno()
        buffer = ""
        try:
            while True:
                chunk = os.read(fd, 4096)
                if not chunk:
                    tail = decoder.decode(b"", final=True)
                    if tail:
                        sys.stdout.write(tail)
                        sys.stdout.flush()
                        buffer += tail
                    break
                text = decoder.decode(chunk, final=False)
                if not text:
                    continue
                sys.stdout.write(text)
                sys.stdout.flush()
                buffer += text
                parts = re.split(r"[\r\n]+", buffer)
                if buffer.endswith(("\r", "\n")):
                    for seg in parts:
                        _record_segment(seg)
                    buffer = ""
                else:
                    for seg in parts[:-1]:
                        _record_segment(seg)
                    buffer = parts[-1]
                with state_lock:
                    partial_line = _ANSI_ESCAPE_RE.sub("", buffer).strip()
            if buffer:
                _record_segment(buffer)
                with state_lock:
                    partial_line = ""
        except (OSError, ValueError):
            pass

    reader = threading.Thread(target=_drain_output, daemon=True)
    reader.start()
    effective_timeout = timeout_seconds if timeout_seconds and timeout_seconds > 0 else None
    try:
        returncode = proc.wait(timeout=effective_timeout)
    except subprocess.TimeoutExpired:
        _terminate_process_tree(proc)
        reader.join(timeout=2)
        with state_lock:
            candidate_partial = (
                partial_line
                if partial_line and _FLUTTER_PROGRESS_RE.match(partial_line)
                else None
            )
            last_seen = (
                candidate_partial
                or last_test_line
                or partial_line
                or (recent_lines[-1] if recent_lines else "<no output captured>")
            )
        raise RuntimeError(
            f"[FAIL] {label} (timed out after {effective_timeout}s; "
            f"last output: {last_seen})"
        ) from None
    except BaseException:
        _terminate_process_tree(proc)
        raise
    finally:
        if proc.poll() is None:
            _terminate_process_tree(proc)
        reader.join(timeout=2)
        if proc.stdout is not None and not reader.is_alive():
            try:
                proc.stdout.close()
            except (OSError, ValueError):
                pass
    elapsed = time.monotonic() - started
    if returncode != 0:
        raise RuntimeError(f"[FAIL] {label} (exit={returncode}, elapsed={elapsed:.1f}s)")
    print(f"[PASS] {label} ({elapsed:.1f}s)")


def _discover_pure_packages(workspace_dir: Path) -> list[Path]:
    packages_dir = workspace_dir / "packages"
    if not packages_dir.is_dir():
        return []
    return sorted(
        pkg
        for pkg in packages_dir.iterdir()
        if pkg.is_dir() and (pkg / "pubspec.yaml").is_file()
    )


def _changed_dart_files(repo: Path, scope_dir: Path, base: str | None = None) -> list[str]:
    paths: set[str] = set()
    if base is None:
        common = subprocess.run(
            ["git", "merge-base", "refs/remotes/origin/main", "HEAD"],
            cwd=repo, capture_output=True, text=True,
        )
        base = common.stdout.strip() if common.returncode == 0 else None
        if base is None and subprocess.run(
            ["git", "show-ref", "--verify", "--quiet", "refs/remotes/origin/main"], cwd=repo,
        ).returncode == 0:
            raise RuntimeError("[FAIL] No merge base with origin/main; fetch history or pass --format-base")
    else:
        resolved = subprocess.run(
            ["git", "rev-parse", "--verify", "--end-of-options", f"{base}^{{commit}}"],
            cwd=repo, capture_output=True, text=True,
        )
        if resolved.returncode != 0:
            raise RuntimeError(f"[FAIL] Invalid Dart format baseline: {base}")
        base = resolved.stdout.strip()
    commands = [
        (["git", "diff", "--name-only", "--diff-filter=ACMR", "-z", "HEAD"], False),
        (["git", "diff", "--name-only", "--diff-filter=ACMR", "-z", "HEAD^", "HEAD"], True),
        (["git", "ls-files", "--others", "--exclude-standard", "-z"], False),
    ]
    if base:
        commands.append((["git", "diff", "--name-only", "--diff-filter=ACMR", "-z", base, "HEAD", "--"], False))
    for command, allow_missing_parent in commands:
        proc = subprocess.run(command, cwd=repo, capture_output=True)
        if proc.returncode != 0:
            if allow_missing_parent:
                continue
            raise RuntimeError(f"[FAIL] Cannot determine changed Dart files: {' '.join(command[1:])}")
        for raw in proc.stdout.split(b"\x00"):
            if not raw:
                continue
            rel = raw.decode("utf-8", errors="replace")
            if rel.endswith(".dart"):
                full = (repo / rel).resolve()
                if full.is_file() and full.is_relative_to(scope_dir.resolve()):
                    paths.add(str(full.relative_to(scope_dir.resolve())).replace("\\", "/"))
    return sorted(paths)


def _should_allow_dev_metadata(repo: Path, release_flag: bool) -> bool:
    # Continuous-integration PRs can merge Z > 0 commits into main before formal
    # release freeze; the validator still enforces docs for marked candidates
    # and Z == 0. Explicit --release also checks unmarked versions strictly.
    del repo
    return not release_flag


def _chunk_dart_format_batches(
    dart_cmd: str,
    files: Sequence[str],
    *,
    batch_size: int = FORMAT_BATCH_SIZE,
) -> list[list[str]]:
    if batch_size <= 0:
        raise ValueError("batch_size must be positive")
    return [
        [
            dart_cmd,
            "format",
            "--output=none",
            "--set-exit-if-changed",
            *files[i : i + batch_size],
        ]
        for i in range(0, len(files), batch_size)
    ]


def _discover_python_test_scripts(repo: Path) -> list[Path]:
    scripts_dir = repo / "scripts"
    discovered = sorted(p for p in scripts_dir.glob("test_*.py") if p.is_file())
    if not discovered:
        raise RuntimeError(f"[FAIL] No Python test scripts found under {scripts_dir}")
    return discovered


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode",
        choices=("quick", "full"),
        default="quick",
        help="Quick directional checks (default) or full Flutter suite",
    )
    parser.add_argument(
        "--tests",
        nargs="*",
        default=[],
        help="Specific Flutter test files relative to local_app",
    )
    parser.add_argument(
        "--skip-flutter-tests",
        action="store_true",
        help="Skip running flutter test (useful for docs/tooling-only commits)",
    )
    parser.add_argument(
        "--release",
        action="store_true",
        help="Enforce formal release version metadata (never pass --allow-dev) and >=4 GiB disk preflight",
    )
    parser.add_argument(
        "--check-disk-space",
        action="store_true",
        help="Fail closed if the build drive has less than 4 GiB free space",
    )
    parser.add_argument(
        "--format-base", help="Explicit Git baseline for Dart formatting; defaults to the origin/main merge base",
    )
    parser.add_argument(
        "--test-case-timeout",
        default=DEFAULT_TEST_CASE_TIMEOUT,
        help=(
            "Per-test timeout forwarded to `flutter test --timeout` "
            f"(default: {DEFAULT_TEST_CASE_TIMEOUT}; pass 'none' to disable)"
        ),
    )
    parser.add_argument(
        "--flutter-timeout",
        type=int,
        default=None,
        help=(
            "Outer hard wall-clock timeout in seconds for the flutter test process "
            f"(default: {DEFAULT_QUICK_FLUTTER_TIMEOUT_SECONDS}s quick / "
            f"{DEFAULT_FULL_FLUTTER_TIMEOUT_SECONDS}s full; <=0 disables)"
        ),
    )
    parser.add_argument(
        "--concurrency",
        type=int,
        default=None,
        help=(
            "Concurrency forwarded to `flutter test --concurrency` "
            f"(defaults to {DEFAULT_WINDOWS_FULL_FLUTTER_CONCURRENCY} on Windows --mode full; <=0 disables)"
        ),
    )
    args = parser.parse_args(argv)
    if args.mode == "quick" and not args.tests and not args.skip_flutter_tests:
        print(
            "[FAIL] Quick mode requires --tests <files>, --mode full, or explicit "
            "--skip-flutter-tests (refusing to silently skip Flutter tests and pass).",
            file=sys.stderr,
        )
        return 2

    repo = Path(__file__).resolve().parents[1]
    workspace_dir = repo / "study_assistant-1.1.0"
    app_dir = workspace_dir / "local_app"
    pure_packages = _discover_pure_packages(workspace_dir)
    py = sys.executable
    dart_cmd = _resolve_tool("dart.bat", "dart")
    flutter_cmd = _resolve_tool("flutter.bat", "flutter")

    py_env = _python_utf8_env()
    try:
        # -2. Disk space preflight (fail-closed for --release / --check-disk-space; warn-only otherwise)
        disk_ok, disk_detail = _check_disk_space(repo)
        if not disk_ok:
            if args.release or args.check_disk_space:
                raise RuntimeError(f"[FAIL] Disk space preflight failed: {disk_detail}")
            print(f"[WARN] Low disk space on build drive: {disk_detail}")
        elif args.release or args.check_disk_space:
            print(f"[PASS] Disk space preflight ({disk_detail})")

        # -1. TZ override sanity check (LS-002: prevent silent Windows UCRT UTC fallback)
        tz_summary = _verify_tz_override(os.environ.get("TZ"), dart_cmd=dart_cmd)
        if tz_summary:
            print(f"[PASS] TZ override sanity ({tz_summary})")

        # 0. Git hooks activation check (local developer machines)
        if os.environ.get("CI", "").lower() != "true":
            hooks_proc = subprocess.run(
                ["git", "config", "--get", "core.hooksPath"],
                cwd=repo,
                capture_output=True,
                text=True,
            )
            hooks_path = hooks_proc.stdout.strip().replace("\\", "/")
            if hooks_path != ".githooks":
                raise RuntimeError(
                    "[FAIL] Git hooks not configured: expected core.hooksPath=.githooks "
                    f"(got {hooks_path!r}). Run: git config core.hooksPath .githooks"
                )
            print("[PASS] Git hooksPath (.githooks)")

        # 1. Repo safety check
        _run_step(
            "Repo safety scan (--worktree)",
            [py, str(repo / "scripts" / "check_repo_safety.py"), "--worktree"],
            repo,
            env=py_env,
        )

        # 2. Shared documentation freshness and L0 budget gate.
        _run_step(
            "Documentation freshness",
            [py, str(repo / "scripts" / "check_docs_freshness.py")],
            repo,
            env=py_env,
        )

        # 2.5. Engineering governance ratchets (explicitly executed per P0-2).
        _run_step(
            "Governance ratchets",
            [py, str(repo / "scripts" / "check_governance_ratchets.py")],
            repo,
            env=py_env,
        )

        # 2.6. Pigeon generated output manifest & byte-for-byte freshness (Ruling P4-2).
        _run_step(
            "Pigeon freshness check",
            [py, str(repo / "scripts" / "verify_pigeon_freshness.py")],
            repo,
            env=py_env,
        )

        # 3. Release metadata check
        meta_cmd = [py, str(app_dir / "tool" / "check_release_metadata.py")]
        if _should_allow_dev_metadata(repo, args.release):
            meta_cmd.append("--allow-dev")
        _run_step("Release metadata check", meta_cmd, app_dir, env=py_env)

        # 4. Changed Dart formatting across workspace (chunked for Windows 8191-char limit)
        format_root = workspace_dir if pure_packages else app_dir
        changed_dart = _changed_dart_files(repo, format_root, args.format_base)
        if changed_dart:
            batches = _chunk_dart_format_batches(dart_cmd, changed_dart)
            for idx, fmt_cmd in enumerate(batches, 1):
                suffix = f" [batch {idx}/{len(batches)}]" if len(batches) > 1 else ""
                _run_step(
                    f"Changed Dart format ({len(changed_dart)} files){suffix}",
                    fmt_cmd,
                    format_root,
                )
        else:
            print("[SKIP] Changed Dart format (no changed .dart files)")

        # 5. Dart static analysis across pure packages + local_app (never run flutter analyze in Chinese path)
        for label, analyze_cmd, analyze_cwd in _build_analyze_steps(
            dart_cmd, pure_packages, app_dir
        ):
            _run_step(label, analyze_cmd, analyze_cwd)

        # 6. Python scripts compile + auto-discovered unit tests
        py_files = sorted(
            str(p)
            for p in [
                *(repo / "scripts").glob("*.py"),
                *(app_dir / "tool").glob("*.py"),
            ]
        )
        _run_step("Python syntax compile", [py, "-m", "py_compile", *py_files], repo, env=py_env)
        for test_script in _discover_python_test_scripts(repo):
            _run_step(f"Python tests ({test_script.name})", [py, str(test_script)], repo, env=py_env)

        # 7. Pure Dart package tests + Flutter tests
        if args.skip_flutter_tests:
            print("[SKIP] Dart & Flutter tests (--skip-flutter-tests)")
        elif args.tests or args.mode == "full":
            if pure_packages and (
                args.mode == "full"
                or any(p.startswith("packages/") for p in changed_dart)
            ):
                for pkg_dir in pure_packages:
                    if not (pkg_dir / "test").is_dir():
                        continue
                    if not any((pkg_dir / "test").rglob("*_test.dart")):
                        continue
                    _run_step(
                        f"Pure Dart tests ({pkg_dir.name})",
                        [dart_cmd, "test"],
                        pkg_dir,
                    )
            is_targeted = bool(args.tests)
            default_timeout = (
                DEFAULT_QUICK_FLUTTER_TIMEOUT_SECONDS
                if is_targeted
                else DEFAULT_FULL_FLUTTER_TIMEOUT_SECONDS
            )
            flutter_timeout = (
                args.flutter_timeout
                if args.flutter_timeout is not None
                else default_timeout
            )
            flutter_concurrency = _resolve_flutter_concurrency(
                args.concurrency,
                is_full_suite=not is_targeted,
            )
            label = (
                f"Targeted Flutter tests ({len(args.tests)} files)"
                if is_targeted
                else "Full Flutter test suite"
            )
            _run_flutter_step(
                label,
                _build_flutter_test_cmd(
                    flutter_cmd,
                    args.tests if is_targeted else (),
                    test_case_timeout=args.test_case_timeout,
                    concurrency=flutter_concurrency,
                ),
                app_dir,
                timeout_seconds=flutter_timeout,
            )
        else:
            print("[SKIP] Flutter tests (quick mode without --tests; pass --tests or --mode full)")
    except RuntimeError as err:
        print(str(err), file=sys.stderr)
        return 1

    print("[PASS] All selected local gate checks succeeded.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
