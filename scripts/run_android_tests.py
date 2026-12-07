#!/usr/bin/env python3
"""Run Android instrumentation tests in isolated batches with a hard safety guard."""

from __future__ import annotations

import argparse
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time

PACKAGE = "com.example.studyassistant.journal"
TEST_PACKAGE = f"{PACKAGE}.test"
TEST_CLASS_PACKAGE = "com.example.studyassistant"
TEST_RUNNER = "androidx.test.runner.AndroidJUnitRunner"
# Data-preserving devices: MuMu 学习通 instance and Huawei CDY-AN00. Keep in
# sync with the device-roles table in the release runbook.
PROTECTED_SERIALS = {"127.0.0.1:16448", "MKB4C20605047402"}
PROTECTED_FIRST_INSTALL_TIMES = {"2026-11-04 19:05:10", "2026-11-11 22:53:16"}
CRASH_MARKERS = ("FAILURES!!!", "Process crashed")
CRASH_PREFIXES = (
    "INSTRUMENTATION_STATUS: Error=",
    "INSTRUMENTATION_STATUS: shortMsg=",
    "INSTRUMENTATION_RESULT: shortMsg=",
    "INSTRUMENTATION_FAILED:",
)

ANDROID_TEST_BATCHES: dict[str, tuple[str, ...]] = {
    "batch1_channel_and_fresh_install": (
        "AssignmentNotificationPublisherTest",
        "ReminderHistoryControlTest",
    ),
    "batch2_reminder_and_background": (
        "Batch2BAlarmReconcileTest",
        "BackgroundReminderBridgeTest",
        "LegacyAssignmentCacheTest",
        "LegacyAssignmentNotificationMigratorTest",
        "NotificationSignalClaimTest",
        "NotificationWorkSchedulerTest",
        "ReminderAggregateNotificationTest",
        "ReminderClickRoutingTest",
        "ReminderDatabaseAccountTest",
        "ReminderDatabaseMigrationTest",
        "ReminderDatabaseRetentionTest",
        "ReminderHistoryDatabaseTest",
        "ReminderSourceScopeTest",
    ),
    "batch3_widget_and_boundaries": (
        "AssignmentWidgetProviderTest",
        "ExternalUrlBoundaryTest",
        "FeedbackEmailIntentTest",
        "FeedbackEmailLaunchTest",
        "HeadlessFlutterEngineTest",
        "RealAccountHeadlessEntryTest",
    ),
    "batch4_api_matrix_and_doze": (
        "ReminderApiMatrixTest",
    ),
}

LOCAL_FAST_TASKS: tuple[str, ...] = (
    ":app:testDebugUnitTest",
    ":app:compileDebugAndroidTestKotlin",
    ":app:lintDebug",
)

LOCAL_FAST_MIRROR_ENTRIES: tuple[str, ...] = (
    "android",
    "lib",
    "assets",
    "pubspec.yaml",
    "pubspec.lock",
    "analysis_options.yaml",
)

PURE_PACKAGE_MIRROR_ENTRIES: tuple[str, ...] = (
    "pubspec.yaml",
    "lib",
    "test_vectors",
    "analysis_options.yaml",
)

PRESERVED_ROOT_CACHE_ENTRIES: frozenset[str] = frozenset({
    "build",
    ".gradle",
    ".kotlin",
    ".dart_tool",
    ".idea",
    ".flutter-plugins",
    ".flutter-plugins-dependencies",
})

RACY_MTIME_WINDOW_NS = 2_000_000_000

PUB_STAMP_REL_PATH: tuple[str, ...] = (".dart_tool", ".local_fast_pub_stamp")

MIRROR_SKIP_PREFIXES: tuple[tuple[str, ...], ...] = (
    ("artifacts",),
    ("build",),
    (".gradle",),
    (".kotlin",),
    (".dart_tool",),
    (".idea",),
    (".flutter-plugins",),
    (".flutter-plugins-dependencies",),
    ("android", ".gradle"),
    ("android", ".kotlin"),
    ("android", "build"),
    ("android", ".cxx"),
    ("android", "local.properties"),
    ("android", "key.properties"),
    ("android", "app", "build"),
    ("android", "app", ".cxx"),
    ("android", "app", "src", "main", "java", "io", "flutter", "plugins"),
    ("ios", "Flutter", "ephemeral"),
    ("ios", "Flutter", "Generated.xcconfig"),
    ("ios", "Flutter", "flutter_export_environment.sh"),
)

MIRROR_SKIP_NAMES: frozenset[str] = frozenset({
    ".git",
    ".kotlin",
    "__pycache__",
    ".DS_Store",
})

MIRROR_SKIP_SUFFIXES: tuple[str, ...] = (
    ".log",
    ".apk",
    ".aab",
    ".jks",
    ".keystore",
    ".idsig",
)


@dataclass(frozen=True)
class SyncReport:
    copied_files: tuple[str, ...]
    removed_files: tuple[str, ...]
    unchanged_files: int


@dataclass(frozen=True)
class LocalFastToolchain:
    env: dict[str, str]
    flutter_cmd: str
    flutter_sdk: Path | None
    sdk_dir: Path | None
    java_home: Path | None


class ManifestError(RuntimeError):
    pass


@dataclass
class BatchResult:
    name: str
    serial: str = ""
    doze: str = "—"
    passed: int = 0
    failed: int = 0
    skipped: int = 0
    assumption_skipped: int = 0
    execution_error: str | None = None


@dataclass(frozen=True)
class DeviceInfo:
    serial: str
    sdk_int: int | None
    abi: str
    manufacturer: str
    model: str
    timezone: str
    is_emulator: bool
    installed_version: str
    installed_code: str
    first_install_time: str


def repo_root() -> Path:
    return Path(__file__).resolve().parents[1]


def local_app_root() -> Path:
    return repo_root() / "study_assistant-1.1.0" / "local_app"


def default_android_test_dir() -> Path:
    return (
        local_app_root()
        / "android"
        / "app"
        / "src"
        / "androidTest"
        / "kotlin"
        / "com"
        / "example"
        / "studyassistant"
    )


def verify_batch_manifest(
    android_test_dir: Path,
    batches: Mapping[str, Sequence[str]] | None = None,
) -> dict[str, tuple[str, ...]]:
    """Require every on-disk *Test.kt class in exactly one configured batch."""

    configured = {
        name: tuple(classes)
        for name, classes in (batches or ANDROID_TEST_BATCHES).items()
    }
    if not android_test_dir.is_dir():
        raise ManifestError(f"Android test directory not found: {android_test_dir}")
    actual = {path.stem for path in android_test_dir.glob("*Test.kt") if path.is_file()}
    if not actual:
        raise ManifestError(f"No *Test.kt files found in {android_test_dir}")
    registered: list[str] = []
    for name, classes in configured.items():
        if not name or not classes:
            raise ManifestError(f"Batch {name!r} must have a name and at least one class")
        registered.extend(classes)
    duplicates = sorted(
        {name for name in registered if registered.count(name) > 1}
    )
    if duplicates:
        raise ManifestError(f"Classes registered in more than one slot: {duplicates}")
    missing = sorted(actual - set(registered))
    unknown = sorted(set(registered) - actual)
    if missing:
        raise ManifestError(f"Unregistered *Test.kt classes: {missing}")
    if unknown:
        raise ManifestError(f"Configured classes without source files: {unknown}")
    return configured


def parse_instrumentation_output(text: str) -> dict[tuple[str, str], int]:
    """Return the final INSTRUMENTATION_STATUS_CODE for each test."""

    current: dict[str, str] = {}
    results: dict[tuple[str, str], int] = {}
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("INSTRUMENTATION_STATUS: "):
            payload = line[len("INSTRUMENTATION_STATUS: ") :]
            key, sep, value = payload.partition("=")
            if sep and key in {"class", "test"}:
                current[key] = value
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            try:
                code = int(line.split(":", 1)[1].strip())
            except ValueError:
                continue
            test_class = current.get("class")
            test_name = current.get("test")
            if test_class and test_name:
                results[(test_class, test_name)] = code
    return results


def detect_execution_error(output: str) -> str | None:
    """Return the first instrumentation crash marker, if the run did not finish."""

    for line in output.splitlines():
        stripped = line.strip()
        if stripped.startswith(CRASH_PREFIXES):
            return stripped
    for marker in CRASH_MARKERS:
        if marker in output:
            return marker
    return None


def summarize_results(name: str, output: str, returncode: int) -> BatchResult:
    parsed = parse_instrumentation_output(output)
    result = BatchResult(name=name, execution_error=detect_execution_error(output))
    for code in parsed.values():
        if code == 0:
            result.passed += 1
        elif code in {-1, -2}:
            result.failed += 1
        elif code == -4:
            result.skipped += 1
            result.assumption_skipped += 1
        elif code == -3:
            result.skipped += 1
    if not parsed:
        ok_match = re.search(r"OK \((\d+) tests?\)", output)
        if ok_match:
            result.passed = int(ok_match.group(1))
        elif returncode != 0 and result.execution_error is None:
            result.failed = 1
        else:
            result.execution_error = (
                result.execution_error or "instrumentation reported no test results"
            )
    unfinished = next(
        (
            f"{test_class}.{test_name}"
            for (test_class, test_name), code in parsed.items()
            if code == 1
        ),
        None,
    )
    if unfinished is not None and result.execution_error is None:
        result.execution_error = f"instrumentation did not finish {unfinished}"
    if (
        returncode != 0
        and result.failed == 0
        and result.execution_error is None
    ):
        result.execution_error = f"instrumentation exited with {returncode}"
    return result


def _run(cmd: list[str], cwd: Path | None = None, *, check: bool = False) -> subprocess.CompletedProcess[str]:
    print("+ " + " ".join(str(part) for part in cmd), flush=True)
    return subprocess.run(
        cmd,
        cwd=cwd,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=True,
        check=check,
    )


def normalize_serials(values: Sequence[str] | None) -> list[str]:
    serials: list[str] = []
    for value in values or ():
        for part in value.split(","):
            serial = part.strip()
            if serial and serial not in serials:
                serials.append(serial)
    return serials


def _shell(serial: str, adb: str, *args: str) -> str:
    completed = _run([adb, "-s", serial, "shell", *args])
    if completed.returncode != 0:
        raise ManifestError(
            f"adb shell {' '.join(args)} failed for {serial}: "
            f"{completed.stderr.strip() or completed.stdout.strip()}"
        )
    return completed.stdout


def _parse_getprop(text: str) -> dict[str, str]:
    values: dict[str, str] = {}
    for line in text.splitlines():
        match = re.match(r"^\[([^\]]+)\]: \[(.*)\]$", line.strip())
        if match:
            values[match.group(1)] = match.group(2)
    return values


def probe_device(serial: str, adb: str) -> DeviceInfo:
    """Read-only device identity used before any destructive command."""

    properties = _parse_getprop(_shell(serial, adb, "getprop"))
    package_dump = _shell(
        serial,
        adb,
        "dumpsys",
        "package",
        PACKAGE,
    )
    version_name = ""
    version_code = ""
    first_install = ""
    for line in package_dump.splitlines():
        stripped = line.strip()
        if stripped.startswith("versionName=") and not version_name:
            version_name = stripped.split("=", 1)[1]
        elif stripped.startswith("versionCode=") and not version_code:
            version_code = stripped.split("=", 1)[1].split()[0]
        elif stripped.startswith("firstInstallTime=") and not first_install:
            first_install = stripped.split("=", 1)[1].strip()
    characteristics = properties.get("ro.build.characteristics", "")
    is_emulator = (
        serial.startswith(("emulator-", "127.0.0.1:"))
        or properties.get("ro.kernel.qemu") == "1"
        or "emulator" in characteristics
    )
    sdk_raw = properties.get("ro.build.version.sdk", "")
    try:
        sdk_int = int(sdk_raw)
    except ValueError:
        sdk_int = None
    return DeviceInfo(
        serial=serial,
        sdk_int=sdk_int,
        abi=properties.get("ro.product.cpu.abi", ""),
        manufacturer=properties.get("ro.product.manufacturer", ""),
        model=properties.get("ro.product.model", ""),
        timezone=properties.get("persist.sys.timezone", ""),
        is_emulator=is_emulator,
        installed_version=version_name,
        installed_code=version_code,
        first_install_time=first_install,
    )


def validate_destructive_target(
    info: DeviceInfo,
    *,
    allow_wipe_physical: bool,
) -> str | None:
    if info.serial in PROTECTED_SERIALS:
        return (
            f"Refusing protected data-preserving device {info.serial}. "
            "Use a disposable emulator for instrumentation tests."
        )
    if info.first_install_time in PROTECTED_FIRST_INSTALL_TIMES:
        return (
            f"Refusing device {info.serial} with protected "
            f"firstInstallTime={info.first_install_time}."
        )
    if not info.is_emulator and not allow_wipe_physical:
        return (
            f"Refusing unknown or physical device {info.serial}; "
            "use --oem-readonly-audit for a read-only audit or pass "
            "--allow-wipe-physical after confirming the target."
        )
    return None


def qualified_classes(classes: Sequence[str]) -> list[str]:
    return [f"{TEST_CLASS_PACKAGE}.{name}" for name in classes]


def instrument_command(
    serial: str, adb: str, classes: Sequence[str]
) -> list[str]:
    return [
        adb,
        "-s",
        serial,
        "shell",
        "am",
        "instrument",
        "-w",
        "-r",
        "-e",
        "class",
        ",".join(qualified_classes(classes)),
        f"{TEST_PACKAGE}/{TEST_RUNNER}",
    ]


def batch_commands(
    serial: str,
    adb: str,
    app_apk: Path,
    test_apk: Path,
    classes: Sequence[str],
) -> list[list[str]]:
    return [
        [adb, "-s", serial, "uninstall", PACKAGE],
        [adb, "-s", serial, "uninstall", TEST_PACKAGE],
        [adb, "-s", serial, "install", "-r", str(app_apk)],
        [adb, "-s", serial, "install", "-r", str(test_apk)],
        instrument_command(serial, adb, classes),
    ]


def _print_commands(serial: str, adb: str, app_apk: Path, test_apk: Path, batches: Mapping[str, Sequence[str]]) -> None:
    for name, classes in batches.items():
        print(f"[DRY-RUN] {name}")
        for cmd in batch_commands(serial, adb, app_apk, test_apk, classes):
            print("+ " + " ".join(cmd))


_PROPERTIES_UNESCAPE_RE = re.compile(r"\\(?:u([0-9a-fA-F]{4})|(.))")


def _properties_unescape(value: str) -> str:
    def _replace(match: re.Match[str]) -> str:
        hex_digits = match.group(1)
        if hex_digits is not None:
            return chr(int(hex_digits, 16))
        ch = match.group(2)
        return {"t": "\t", "n": "\n", "r": "\r", "f": "\f"}.get(ch, ch)

    return _PROPERTIES_UNESCAPE_RE.sub(_replace, value)


def _properties_escape(value: str) -> str:
    escaped = (
        value.replace("\\", "\\\\")
        .replace("\t", "\\t")
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\f", "\\f")
        .replace(":", "\\:")
        .replace("=", "\\=")
    )
    if escaped.startswith((" ", "#", "!")):
        escaped = "\\" + escaped
    return escaped


def _read_properties(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.is_file():
        return values
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = _properties_unescape(value.strip())
    return values


def _properties_lines(values: Mapping[str, str]) -> list[str]:
    return [f"{key}={_properties_escape(value)}" for key, value in values.items()]


def _read_active_property_lines(path: Path) -> list[str]:
    if not path.is_file():
        return []
    lines: list[str] = []
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        lines.append(line)
    return lines


def _write_properties(path: Path, values: Mapping[str, str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = _properties_lines(values)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def _has_android_36(path: Path) -> bool:
    return (path / "platforms" / "android-36").is_dir()


def _has_flutter_bin(path: Path) -> bool:
    return (path / "bin" / "flutter").exists() or (path / "bin" / "flutter.bat").exists()


def _has_java_bin(path: Path) -> bool:
    exe = "java.exe" if sys.platform == "win32" else "java"
    return (path / "bin" / exe).is_file()


def _is_jdk_17(path: Path) -> bool:
    if not _has_java_bin(path):
        return False
    release_file = path / "release"
    if release_file.is_file():
        text = release_file.read_text(encoding="utf-8", errors="replace")
        if re.search(r'JAVA_VERSION="17\b', text):
            return True
        if "JAVA_VERSION=" in text:
            return False
    return "17" in path.name


def _probe_android_sdk(
    *,
    sdk_dir: Path | None,
    env: Mapping[str, str],
    repo_hints: Mapping[str, str],
    current_sdk: str = "",
) -> Path | None:
    sdk_candidates: list[Path] = []
    if sdk_dir is not None:
        sdk_candidates.append(sdk_dir)
    for key in ("ANDROID_SDK_ROOT", "ANDROID_HOME"):
        value = env.get(key)
        if value:
            sdk_candidates.append(Path(value))
    if current_sdk:
        sdk_candidates.append(Path(current_sdk))
    if repo_hints.get("sdk.dir"):
        sdk_candidates.append(Path(repo_hints["sdk.dir"]))
    campus_sdk = Path("D:/campus-tools/android")
    if campus_sdk.is_dir():
        sdk_candidates.append(campus_sdk)
    sdk_candidates.append(Path.home() / "AppData" / "Local" / "Android" / "Sdk")
    return next(
        (candidate for candidate in sdk_candidates if _has_android_36(candidate)),
        None,
    )


def _probe_flutter_sdk(
    *,
    flutter_sdk: Path | None,
    env: Mapping[str, str],
    repo_hints: Mapping[str, str],
    current_flutter: str = "",
    prefer_current: bool = False,
) -> Path | None:
    flutter_candidates: list[Path] = []
    if flutter_sdk is not None:
        flutter_candidates.append(flutter_sdk)
    if prefer_current and current_flutter:
        flutter_candidates.append(Path(current_flutter))
    if env.get("FLUTTER_ROOT"):
        flutter_candidates.append(Path(env["FLUTTER_ROOT"]))
    for tool_name in ("flutter.bat", "flutter"):
        found = shutil.which(tool_name)
        if found:
            flutter_candidates.append(Path(found).resolve().parents[1])
    if not prefer_current and current_flutter:
        flutter_candidates.append(Path(current_flutter))
    if repo_hints.get("flutter.sdk"):
        flutter_candidates.append(Path(repo_hints["flutter.sdk"]))
    campus_flutter = Path("D:/campus-tools/flutter")
    if campus_flutter.is_dir():
        flutter_candidates.append(campus_flutter)
    return next(
        (candidate for candidate in flutter_candidates if _has_flutter_bin(candidate)),
        None,
    )


def ensure_mirror_local_properties(
    mirror_root: Path,
    *,
    sdk_dir: Path | None,
    flutter_sdk: Path | None,
) -> None:
    """Repair and escape only the mirror copy; the shared worktree is never written."""

    if mirror_root.resolve() == local_app_root().resolve():
        return
    properties_path = mirror_root / "android" / "local.properties"
    if not properties_path.parent.is_dir():
        return
    raw_lines = _read_active_property_lines(properties_path)
    current = _read_properties(properties_path)
    repo_hints = _read_properties(local_app_root() / "android" / "local.properties")

    current_sdk = current.get("sdk.dir", "")
    chosen_sdk = _probe_android_sdk(
        sdk_dir=sdk_dir,
        env=os.environ,
        repo_hints=repo_hints,
        current_sdk=current_sdk,
    )
    changed = False
    if chosen_sdk is not None and (
        not current_sdk
        or Path(current_sdk).resolve() != chosen_sdk.resolve()
    ):
        current["sdk.dir"] = str(chosen_sdk)
        changed = True

    current_flutter = current.get("flutter.sdk", "")
    chosen_flutter = _probe_flutter_sdk(
        flutter_sdk=flutter_sdk,
        env=os.environ,
        repo_hints=repo_hints,
        current_flutter=current_flutter,
        prefer_current=True,
    )
    if chosen_flutter is not None and (
        not current_flutter
        or not _has_flutter_bin(Path(current_flutter))
        or (
            flutter_sdk is not None
            and Path(current_flutter).resolve() != chosen_flutter.resolve()
        )
    ):
        current["flutter.sdk"] = str(chosen_flutter)
        changed = True

    expected_lines = _properties_lines(current)
    if changed or (current and raw_lines != expected_lines):
        _write_properties(properties_path, current)


def _handle_remove_readonly(func, path: str, _exc_info) -> None:  # noqa: ANN001
    try:
        os.chmod(path, stat.S_IWRITE)
    except OSError:
        pass
    func(path)


def _safe_rmtree(path: Path) -> None:
    if not path.exists():
        return
    target: str | Path = path
    if sys.platform == "win32":
        resolved = str(path.resolve())
        if not resolved.startswith("\\\\?\\"):
            target = "\\\\?\\" + resolved
    if sys.version_info >= (3, 12):
        shutil.rmtree(target, onexc=_handle_remove_readonly)
    else:
        shutil.rmtree(target, onerror=_handle_remove_readonly)


def _is_skipped_mirror_path(rel_parts: tuple[str, ...]) -> bool:
    if not rel_parts:
        return False
    if any(part in MIRROR_SKIP_NAMES for part in rel_parts):
        return True
    if rel_parts[-1].lower().endswith(MIRROR_SKIP_SUFFIXES):
        return True
    for prefix in MIRROR_SKIP_PREFIXES:
        if rel_parts[: len(prefix)] == prefix:
            return True
    return False


def _files_equal(first: Path, second: Path) -> bool:
    chunk_size = 65536
    with first.open("rb") as left, second.open("rb") as right:
        while True:
            left_chunk = left.read(chunk_size)
            right_chunk = right.read(chunk_size)
            if left_chunk != right_chunk:
                return False
            if not left_chunk:
                return True


def _filter_kept_dirs(
    dirnames: Sequence[str],
    rel_root_parts: tuple[str, ...],
    *,
    allowed_root: frozenset[str] | None = None,
) -> list[str]:
    kept: list[str] = []
    for dirname in dirnames:
        if not rel_root_parts and allowed_root is not None and dirname not in allowed_root:
            continue
        child_parts = (*rel_root_parts, dirname)
        if not _is_skipped_mirror_path(child_parts):
            kept.append(dirname)
    return kept


def _assert_non_overlapping_paths(source: Path, destination: Path) -> None:
    src_resolved = source.resolve()
    dst_resolved = destination.resolve()
    if (
        src_resolved == dst_resolved
        or src_resolved in dst_resolved.parents
        or dst_resolved in src_resolved.parents
    ):
        raise ManifestError(
            "Refusing overlapping mirror paths: "
            f"source={src_resolved}, destination={dst_resolved}"
        )


def sync_mirror_incremental(
    source: Path,
    destination: Path,
    *,
    clean: bool = False,
    include_entries: Sequence[str] | None = None,
) -> SyncReport:
    """Incrementally mirror source -> destination while preserving Gradle/Flutter caches."""

    _assert_non_overlapping_paths(source, destination)
    allowed_root = frozenset(include_entries) if include_entries is not None else None

    if clean and destination.exists():
        _safe_rmtree(destination)
    destination.mkdir(parents=True, exist_ok=True)

    expected_files: set[str] = set()
    expected_dirs: set[str] = set()
    copied: list[str] = []
    unchanged = 0
    sync_wall_ns = time.time_ns()

    for root, dirnames, filenames in os.walk(source, topdown=True):
        root_path = Path(root)
        rel_root = root_path.relative_to(source)
        rel_root_parts = rel_root.parts
        if rel_root_parts:
            expected_dirs.add("/".join(rel_root_parts))

        dirnames[:] = _filter_kept_dirs(
            dirnames,
            rel_root_parts,
            allowed_root=allowed_root,
        )

        for filename in filenames:
            if not rel_root_parts and allowed_root is not None and filename not in allowed_root:
                continue
            rel_parts = (*rel_root_parts, filename)
            if _is_skipped_mirror_path(rel_parts):
                continue
            rel_posix = "/".join(rel_parts)
            expected_files.add(rel_posix)
            src_file = root_path / filename
            dst_file = destination.joinpath(*rel_parts)
            if dst_file.is_file():
                src_stat = src_file.stat()
                dst_stat = dst_file.stat()
                mtime_trusted = (
                    src_stat.st_mtime_ns == dst_stat.st_mtime_ns
                    and (sync_wall_ns - src_stat.st_mtime_ns) >= RACY_MTIME_WINDOW_NS
                )
                if src_stat.st_size == dst_stat.st_size and (
                    mtime_trusted or _files_equal(src_file, dst_file)
                ):
                    unchanged += 1
                    continue
            dst_file.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src_file, dst_file)
            copied.append(rel_posix)

    removed: list[str] = []
    if allowed_root is not None:
        kept_top_entries = allowed_root | PRESERVED_ROOT_CACHE_ENTRIES
        for top_entry in sorted(destination.iterdir(), key=lambda item: item.name):
            if top_entry.name in kept_top_entries:
                continue
            if top_entry.is_symlink() or top_entry.is_file():
                removed.append(top_entry.name)
                top_entry.unlink(missing_ok=True)
            elif top_entry.is_dir():
                for sub_root, _sub_dirs, sub_files in os.walk(top_entry):
                    rel_sub = Path(sub_root).relative_to(destination).parts
                    for fname in sub_files:
                        removed.append("/".join((*rel_sub, fname)))
                _safe_rmtree(top_entry)

    for root, dirnames, filenames in os.walk(destination, topdown=True):
        root_path = Path(root)
        rel_root_parts = root_path.relative_to(destination).parts
        dirnames[:] = _filter_kept_dirs(dirnames, rel_root_parts)

        for filename in filenames:
            rel_parts = (*rel_root_parts, filename)
            if _is_skipped_mirror_path(rel_parts):
                continue
            rel_posix = "/".join(rel_parts)
            if rel_posix not in expected_files:
                (root_path / filename).unlink(missing_ok=True)
                removed.append(rel_posix)

    for root, dirnames, _filenames in os.walk(destination, topdown=False):
        root_path = Path(root)
        if root_path == destination:
            continue
        rel_parts = root_path.relative_to(destination).parts
        if _is_skipped_mirror_path(rel_parts):
            continue
        if "/".join(rel_parts) not in expected_dirs:
            try:
                if not any(root_path.iterdir()):
                    root_path.rmdir()
            except OSError:
                pass

    return SyncReport(
        copied_files=tuple(sorted(copied)),
        removed_files=tuple(sorted(removed)),
        unchanged_files=unchanged,
    )


def workspace_root() -> Path:
    return local_app_root().parent


def _is_pub_workspace(ws_dir: Path) -> bool:
    pubspec = ws_dir / "pubspec.yaml"
    if not pubspec.is_file():
        return False
    try:
        text = pubspec.read_text(encoding="utf-8")
    except OSError:
        return False
    return bool(re.search(r"^\s*workspace\s*:", text, re.M))


def _sync_single_file(source: Path, destination: Path, rel_label: str) -> tuple[bool, bool]:
    if not source.is_file():
        if destination.is_file():
            destination.unlink(missing_ok=True)
            return False, True
        return False, False
    if destination.is_file():
        src_stat = source.stat()
        dst_stat = destination.stat()
        if src_stat.st_size == dst_stat.st_size and _files_equal(source, destination):
            return False, False
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)
    return True, False


def sync_workspace_mirror_incremental(
    source_ws: Path,
    dest_ws: Path,
    *,
    clean: bool = False,
) -> SyncReport:
    """Incrementally mirror a Dart pub workspace (root lock, packages/*, local_app)."""
    _assert_non_overlapping_paths(source_ws, dest_ws)
    if clean and dest_ws.exists():
        _safe_rmtree(dest_ws)
    dest_ws.mkdir(parents=True, exist_ok=True)

    copied: list[str] = []
    removed: list[str] = []
    unchanged = 0

    for root_file in ("pubspec.yaml", "pubspec.lock"):
        did_copy, did_remove = _sync_single_file(
            source_ws / root_file, dest_ws / root_file, root_file
        )
        if did_copy:
            copied.append(root_file)
        elif did_remove:
            removed.append(root_file)
        elif (source_ws / root_file).is_file():
            unchanged += 1

    app_report = sync_mirror_incremental(
        source_ws / "local_app",
        dest_ws / "local_app",
        clean=False,
        include_entries=LOCAL_FAST_MIRROR_ENTRIES,
    )
    copied.extend(f"local_app/{f}" for f in app_report.copied_files)
    removed.extend(f"local_app/{f}" for f in app_report.removed_files)
    unchanged += app_report.unchanged_files

    src_packages = source_ws / "packages"
    dst_packages = dest_ws / "packages"
    expected_pkg_names: set[str] = set()
    if src_packages.is_dir():
        dst_packages.mkdir(parents=True, exist_ok=True)
        for pkg in sorted(src_packages.iterdir(), key=lambda p: p.name):
            if not pkg.is_dir() or not (pkg / "pubspec.yaml").is_file():
                continue
            expected_pkg_names.add(pkg.name)
            pkg_report = sync_mirror_incremental(
                pkg,
                dst_packages / pkg.name,
                clean=False,
                include_entries=PURE_PACKAGE_MIRROR_ENTRIES,
            )
            copied.extend(f"packages/{pkg.name}/{f}" for f in pkg_report.copied_files)
            removed.extend(f"packages/{pkg.name}/{f}" for f in pkg_report.removed_files)
            unchanged += pkg_report.unchanged_files
    if dst_packages.is_dir():
        for existing in sorted(dst_packages.iterdir(), key=lambda p: p.name):
            if existing.name not in expected_pkg_names:
                removed.append(f"packages/{existing.name}")
                if existing.is_dir():
                    _safe_rmtree(existing)
                else:
                    existing.unlink(missing_ok=True)

    return SyncReport(
        copied_files=tuple(sorted(copied)),
        removed_files=tuple(sorted(removed)),
        unchanged_files=unchanged,
    )


def _resolve_skip_build_root(
    work_dir: Path | None,
    app_root: Path,
    *,
    force_ascii_mirror: bool = False,
) -> Path:
    source_ws = app_root.parent
    is_workspace = _is_pub_workspace(source_ws)
    if work_dir is None:
        if not force_ascii_mirror and str(source_ws if is_workspace else app_root).isascii():
            return app_root
        effective_work_dir = _default_work_dir()
    else:
        effective_work_dir = work_dir
    if is_workspace:
        ws_candidate = effective_work_dir / source_ws.name / "local_app"
        legacy_candidate = effective_work_dir / "local_app"
        if ws_candidate.exists() or not legacy_candidate.exists():
            return ws_candidate
    return effective_work_dir / "local_app"


def _build_root(
    work_dir: Path | None,
    *,
    sdk_dir: Path | None = None,
    flutter_sdk: Path | None = None,
    force_ascii_mirror: bool = False,
) -> Path:
    source = local_app_root()
    source_ws = source.parent
    is_workspace = _is_pub_workspace(source_ws)
    if (
        work_dir is None
        and not force_ascii_mirror
        and str(source_ws if is_workspace else source).isascii()
    ):
        return source
    effective_work_dir = work_dir if work_dir is not None else _default_work_dir()
    if not str(effective_work_dir).isascii():
        raise ManifestError(f"--work-dir must be ASCII: {effective_work_dir}")
    if is_workspace:
        dest_ws = effective_work_dir / source_ws.name
        _assert_non_overlapping_paths(source_ws, dest_ws)
        dest_ws.parent.mkdir(parents=True, exist_ok=True)
        sync_workspace_mirror_incremental(source_ws, dest_ws, clean=True)
        destination = dest_ws / "local_app"
        ensure_mirror_local_properties(
            destination,
            sdk_dir=sdk_dir,
            flutter_sdk=flutter_sdk,
        )
        toolchain = _resolve_local_fast_toolchain(
            sdk_dir=sdk_dir,
            flutter_sdk=flutter_sdk,
        )
        pub_cmd = [
            toolchain.flutter_cmd,
            "--no-version-check",
            "pub",
            "get",
            "--offline",
            "--enforce-lockfile",
        ]
        pub_rc = _run_streaming(pub_cmd, cwd=destination, env=toolchain.env)
        if pub_rc != 0:
            raise ManifestError(
                f"Workspace mirror pub get failed with exit code {pub_rc}: {destination}"
            )
    else:
        destination = effective_work_dir / "local_app"
        _assert_non_overlapping_paths(source, destination)
        if destination.exists():
            _safe_rmtree(destination)
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(
            source,
            destination,
            ignore=shutil.ignore_patterns("build", ".gradle"),
        )
    ensure_mirror_local_properties(
        destination,
        sdk_dir=sdk_dir,
        flutter_sdk=flutter_sdk,
    )
    package_config = destination / "pubspec.yaml"
    if not package_config.is_file():
        raise ManifestError(f"Mirror is incomplete: {package_config} missing")
    return destination


def _gradle_command(
    app_root: Path,
    tasks: Sequence[str] = (":app:assembleDebug", ":app:assembleDebugAndroidTest"),
    *,
    use_daemon: bool = False,
) -> list[str]:
    if sys.platform == "win32":
        cmd = ["cmd", "/c", str(app_root / "android" / "gradlew.bat"), *tasks]
    else:
        cmd = [str(app_root / "android" / "gradlew"), *tasks]
    if not use_daemon:
        cmd.append("--no-daemon")
    return cmd


def _resolve_local_fast_toolchain(
    *,
    sdk_dir: Path | None = None,
    flutter_sdk: Path | None = None,
    java_home: Path | None = None,
) -> LocalFastToolchain:
    env = os.environ.copy()
    repo_hints = _read_properties(local_app_root() / "android" / "local.properties")

    # 1. Flutter SDK & executable
    chosen_flutter = _probe_flutter_sdk(
        flutter_sdk=flutter_sdk,
        env=env,
        repo_hints=repo_hints,
    )
    if chosen_flutter is not None:
        bin_name = "flutter.bat" if sys.platform == "win32" else "flutter"
        candidate_bin = chosen_flutter / "bin" / bin_name
        flutter_cmd = (
            str(candidate_bin)
            if candidate_bin.is_file()
            else str(chosen_flutter / "bin" / "flutter")
        )
    else:
        flutter_cmd = shutil.which("flutter.bat") or shutil.which("flutter") or "flutter"

    # 2. Android SDK (requires platforms/android-36)
    chosen_sdk = _probe_android_sdk(
        sdk_dir=sdk_dir,
        env=env,
        repo_hints=repo_hints,
    )
    if chosen_sdk is not None:
        env["ANDROID_HOME"] = str(chosen_sdk)
        env["ANDROID_SDK_ROOT"] = str(chosen_sdk)

    # 3. JDK 17 (prefer explicit --java-home, else env JAVA_HOME if JDK 17, else probe sibling jdk17*)
    chosen_java: Path | None = None
    if java_home is not None:
        if not _has_java_bin(java_home):
            raise ManifestError(f"--java-home does not contain bin/java: {java_home}")
        chosen_java = java_home
    else:
        env_java = Path(env["JAVA_HOME"]) if env.get("JAVA_HOME") else None
        if env_java is not None and _is_jdk_17(env_java):
            chosen_java = env_java
        else:
            jdk_roots: list[Path] = []
            for anchor in (chosen_sdk, chosen_flutter):
                if anchor is not None and anchor.parent.is_dir():
                    jdk_roots.append(anchor.parent)
            campus_tools = Path("D:/campus-tools")
            if campus_tools.is_dir() and campus_tools not in jdk_roots:
                jdk_roots.append(campus_tools)
            jdk_candidates: list[Path] = []
            for root in jdk_roots:
                for pattern in ("jdk17*", "jdk-17*"):
                    jdk_candidates.extend(sorted(root.glob(pattern)))
            chosen_java = next(
                (candidate for candidate in jdk_candidates if _is_jdk_17(candidate)),
                None,
            )
    if chosen_java is not None:
        env["JAVA_HOME"] = str(chosen_java)
        java_bin = str(chosen_java / "bin")
        existing_path = env.get("PATH", "")
        if java_bin not in existing_path.split(os.pathsep):
            env["PATH"] = f"{java_bin}{os.pathsep}{existing_path}" if existing_path else java_bin

    return LocalFastToolchain(
        env=env,
        flutter_cmd=flutter_cmd,
        flutter_sdk=chosen_flutter,
        sdk_dir=chosen_sdk,
        java_home=chosen_java,
    )


def _run_streaming(
    cmd: list[str],
    *,
    cwd: Path,
    env: Mapping[str, str] | None = None,
) -> int:
    print("+ " + " ".join(str(part) for part in cmd), flush=True)
    completed = subprocess.run(cmd, cwd=cwd, env=env)
    return completed.returncode


def _default_campus_build_dir(subdir: str) -> Path:
    campus_tools = Path("D:/campus-tools")
    if campus_tools.is_dir():
        return campus_tools / "build-work" / subdir
    return Path(tempfile.gettempdir()) / subdir


def _default_local_fast_dir() -> Path:
    return _default_campus_build_dir("cx-android-cache")


def _compute_pub_stamp(
    mirror_root: Path,
    flutter_sdk: Path | None,
    flutter_cmd: str,
    *,
    workspace_root: Path | None = None,
) -> str:
    digest = hashlib.sha256()
    sdk_identity = str(flutter_sdk.resolve()) if flutter_sdk is not None else flutter_cmd
    digest.update(f"sdk={sdk_identity}\n".encode("utf-8"))
    if flutter_sdk is not None:
        for rel in (("version",), ("bin", "cache", "engine.stamp")):
            stamp_file = flutter_sdk.joinpath(*rel)
            if stamp_file.is_file():
                digest.update(f"sdk_meta={'/'.join(rel)}\n".encode("utf-8"))
                digest.update(stamp_file.read_bytes())
    if workspace_root is not None and _is_pub_workspace(workspace_root):
        stamp_paths: list[tuple[str, Path]] = [
            ("ws:pubspec.yaml", workspace_root / "pubspec.yaml"),
            ("ws:pubspec.lock", workspace_root / "pubspec.lock"),
            ("local_app:pubspec.yaml", mirror_root / "pubspec.yaml"),
        ]
        packages_dir = workspace_root / "packages"
        if packages_dir.is_dir():
            for pkg in sorted(packages_dir.iterdir(), key=lambda p: p.name):
                pkg_pubspec = pkg / "pubspec.yaml"
                if pkg.is_dir() and pkg_pubspec.is_file():
                    stamp_paths.append((f"pkg:{pkg.name}:pubspec.yaml", pkg_pubspec))
        for label, path in stamp_paths:
            digest.update(f"file={label}\n".encode("utf-8"))
            digest.update(path.read_bytes() if path.is_file() else b"<missing>")
    else:
        for filename in ("pubspec.yaml", "pubspec.lock"):
            path = mirror_root / filename
            digest.update(f"file={filename}\n".encode("utf-8"))
            if path.is_file():
                digest.update(path.read_bytes())
            else:
                digest.update(b"<missing>")
    return digest.hexdigest()


def _has_required_plugin_registrant(mirror_root: Path) -> bool:
    registrant = (
        mirror_root
        / "android"
        / "app"
        / "src"
        / "main"
        / "java"
        / "io"
        / "flutter"
        / "plugins"
        / "GeneratedPluginRegistrant.java"
    )
    if registrant.is_file():
        return True
    plugins_deps = mirror_root / ".flutter-plugins-dependencies"
    if not plugins_deps.is_file():
        return False
    try:
        payload = json.loads(plugins_deps.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    if not isinstance(payload, dict):
        return False
    plugins = payload.get("plugins")
    if isinstance(plugins, dict):
        android_plugins = plugins.get("android")
        if isinstance(android_plugins, list) and android_plugins:
            return False
    return True


def run_local_fast(
    *,
    cache_dir: Path | None = None,
    tasks: Sequence[str] | None = None,
    sdk_dir: Path | None = None,
    flutter_sdk: Path | None = None,
    java_home: Path | None = None,
    clean_cache: bool = False,
    force_pub_get: bool = False,
    force_ascii_mirror: bool = False,
    use_daemon: bool = False,
    dry_run: bool = False,
) -> int:
    """Incrementally sync to persistent ASCII cache (or run in-place when ASCII) and run local Gradle checks."""

    selected_tasks = tuple(tasks) if tasks else LOCAL_FAST_TASKS
    source_app = local_app_root()
    source_ws = source_app.parent
    is_workspace = _is_pub_workspace(source_ws)
    ascii_source_root = source_ws if is_workspace else source_app
    run_in_place = (
        not force_ascii_mirror
        and cache_dir is None
        and str(ascii_source_root).isascii()
    )

    if run_in_place:
        mirror_ws: Path | None = source_ws if is_workspace else None
        mirror_root = source_app
    else:
        target_cache = cache_dir or _default_local_fast_dir()
        if not str(target_cache).isascii():
            raise ManifestError(f"--cache-dir must be ASCII: {target_cache}")
        if is_workspace:
            mirror_ws = target_cache / source_ws.name
            mirror_root = mirror_ws / "local_app"
            _assert_non_overlapping_paths(source_ws, mirror_ws)
        else:
            mirror_ws = None
            mirror_root = target_cache / "local_app"
            _assert_non_overlapping_paths(source_app, mirror_root)

    toolchain = _resolve_local_fast_toolchain(
        sdk_dir=sdk_dir,
        flutter_sdk=flutter_sdk,
        java_home=java_home,
    )
    gradle_cmd = _gradle_command(
        mirror_root,
        tasks=selected_tasks,
        use_daemon=use_daemon,
    )

    if dry_run:
        mode = "in-place ASCII" if run_in_place else "mirror cache"
        print(f"[DRY-RUN] local-fast ({mode}): {mirror_root}")
        print(f"[DRY-RUN] JAVA_HOME={toolchain.java_home or toolchain.env.get('JAVA_HOME', '')}")
        print(f"[DRY-RUN] ANDROID_SDK_ROOT={toolchain.sdk_dir or toolchain.env.get('ANDROID_SDK_ROOT', '')}")
        print(f"[DRY-RUN] FLUTTER_SDK={toolchain.flutter_sdk or ''}")
        print(
            f"+ {toolchain.flutter_cmd} --no-version-check pub get --offline --enforce-lockfile (if needed)"
        )
        print("+ " + " ".join(gradle_cmd))
        return 0

    started_total = time.monotonic()
    if not run_in_place:
        sync_started = time.monotonic()
        if is_workspace and mirror_ws is not None:
            report = sync_workspace_mirror_incremental(
                source_ws,
                mirror_ws,
                clean=clean_cache,
            )
            sync_target_label = mirror_ws
        else:
            report = sync_mirror_incremental(
                source_app,
                mirror_root,
                clean=clean_cache,
                include_entries=LOCAL_FAST_MIRROR_ENTRIES,
            )
            sync_target_label = mirror_root
        print(
            f"[SYNC] {sync_target_label} "
            f"(copied={len(report.copied_files)}, removed={len(report.removed_files)}, "
            f"unchanged={report.unchanged_files}, {time.monotonic() - sync_started:.1f}s)",
            flush=True,
        )

    package_config = (
        (mirror_ws / ".dart_tool" / "package_config.json")
        if is_workspace and mirror_ws is not None
        else (mirror_root / ".dart_tool" / "package_config.json")
    )
    plugins_deps = mirror_root / ".flutter-plugins-dependencies"
    local_props = mirror_root / "android" / "local.properties"
    pub_stamp_path = mirror_root.joinpath(*PUB_STAMP_REL_PATH)
    expected_stamp = _compute_pub_stamp(
        mirror_root,
        toolchain.flutter_sdk,
        toolchain.flutter_cmd,
        workspace_root=mirror_ws,
    )
    current_stamp = (
        pub_stamp_path.read_text(encoding="utf-8").strip()
        if pub_stamp_path.is_file()
        else ""
    )
    needs_pub_get = (
        force_pub_get
        or clean_cache
        or not package_config.is_file()
        or not plugins_deps.is_file()
        or not local_props.is_file()
        or not _has_required_plugin_registrant(mirror_root)
        or current_stamp != expected_stamp
    )
    if needs_pub_get:
        pub_stamp_path.unlink(missing_ok=True)
        ensure_mirror_local_properties(
            mirror_root,
            sdk_dir=toolchain.sdk_dir,
            flutter_sdk=toolchain.flutter_sdk,
        )
        pub_started = time.monotonic()
        pub_code = _run_streaming(
            [
                toolchain.flutter_cmd,
                "--no-version-check",
                "pub",
                "get",
                "--offline",
                "--enforce-lockfile",
            ],
            cwd=mirror_root,
            env=toolchain.env,
        )
        if pub_code != 0:
            print(
                f"[FAIL] flutter pub get --offline --enforce-lockfile failed (exit={pub_code}).",
                file=sys.stderr,
            )
            return 1
        pub_stamp_path.parent.mkdir(parents=True, exist_ok=True)
        pub_stamp_path.write_text(expected_stamp + "\n", encoding="utf-8")
        print(
            f"[PASS] flutter pub get --offline --enforce-lockfile ({time.monotonic() - pub_started:.1f}s)",
            flush=True,
        )
    else:
        print(
            "[SKIP] flutter pub get --offline --enforce-lockfile (pubspec, sdk & plugin metadata unchanged)",
            flush=True,
        )

    # Always normalize and escape local.properties AFTER pub get to prevent [PropertyEscape] lint failures.
    ensure_mirror_local_properties(
        mirror_root,
        sdk_dir=toolchain.sdk_dir,
        flutter_sdk=toolchain.flutter_sdk,
    )

    gradle_started = time.monotonic()
    gradle_code = _run_streaming(
        gradle_cmd,
        cwd=mirror_root / "android",
        env=toolchain.env,
    )
    if gradle_code != 0:
        print(
            f"[FAIL] Local Android fast check failed (exit={gradle_code}, "
            f"{time.monotonic() - gradle_started:.1f}s).",
            file=sys.stderr,
        )
        return 1
    print(
        f"[PASS] Local Android fast check ({' '.join(selected_tasks)}) "
        f"succeeded (gradle={time.monotonic() - gradle_started:.1f}s, "
        f"total={time.monotonic() - started_total:.1f}s).",
        flush=True,
    )
    return 0


def _find_apk(app_root: Path, name: str) -> Path:
    matches = sorted(app_root.glob(f"build/**/{name}"))
    if not matches:
        raise ManifestError(f"APK not found after build: {name}")
    return matches[0]


def enter_doze(serial: str, adb: str) -> str:
    baseline = _deep_state(
        _shell(serial, adb, "dumpsys", "deviceidle", "get", "deep")
    )
    _shell(serial, adb, "dumpsys", "battery", "unplug")
    _shell(serial, adb, "dumpsys", "deviceidle", "force-idle")
    entered = _deep_state(
        _shell(serial, adb, "dumpsys", "deviceidle", "get", "deep")
    )
    if entered == "IDLE":
        return f"IDLE (from {baseline})"
    return f"unsupported ({' '.join(entered.split())})"


def _deep_state(text: str) -> str:
    text = text.replace("|", "/")
    match = re.search(r"deep state:\s*([A-Z-]+)", text, re.IGNORECASE)
    if match:
        return match.group(1).upper()
    stripped = text.strip().upper()
    if stripped == "IDLE" or stripped.endswith(" IDLE"):
        return "IDLE"
    if stripped == "ACTIVE" or stripped.endswith(" ACTIVE"):
        return "ACTIVE"
    return " ".join(stripped.splitlines()[0].split()) if stripped else "unknown"


def exit_doze(serial: str, adb: str) -> None:
    errors: list[str] = []
    for args in (
        ("dumpsys", "deviceidle", "unforce"),
        ("dumpsys", "battery", "reset"),
    ):
        completed = _run([adb, "-s", serial, "shell", *args])
        if completed.returncode != 0:
            errors.append(
                completed.stderr.strip()
                or completed.stdout.strip()
                or " ".join(args)
            )
    if errors:
        raise ManifestError(
            f"Doze reset failed for {serial}: {'; '.join(errors)}"
        )


def run_with_doze(
    serial: str,
    adb: str,
    action,
) -> tuple[list[BatchResult], str]:
    try:
        doze_state = enter_doze(serial, adb)
        return action(), f"{doze_state} → reset"
    finally:
        exit_doze(serial, adb)


def _notification_channel_summary(text: str) -> str:
    if PACKAGE not in text:
        return "unknown"
    lines = text.splitlines()
    start = next(
        (index for index, line in enumerate(lines) if PACKAGE in line),
        0,
    )
    channel_id = ""
    importance = ""
    for line in lines[start : start + 80]:
        if not channel_id:
            match = re.search(
                r"(?:mChannelId|channelId|mId)=([^\s,}]+)",
                line,
            )
            if match:
                channel_id = match.group(1).strip().strip("'\"")
        if not importance:
            match = re.search(r"(?:mImportance|importance)=(\d+)", line)
            if match:
                importance = match.group(1)
        if channel_id and importance:
            break
    details = []
    if channel_id:
        details.append(f"id={channel_id}")
    if importance:
        details.append(f"importance={importance}")
    return "present " + " ".join(details) if details else "present"


def run_oem_readonly_audit(serial: str, adb: str) -> tuple[int, str]:
    """Read-only OEM diagnostics; never uninstalls, installs or instruments."""

    try:
        info = probe_device(serial, adb)
    except ManifestError as error:
        return 1, f"[FAIL] {error}"
    appops = _run(
        [adb, "-s", serial, "shell", "appops", "get", PACKAGE,
         "SCHEDULE_EXACT_ALARM"]
    )
    whitelist = _run(
        [adb, "-s", serial, "shell", "dumpsys", "deviceidle", "whitelist"]
    )
    alarms = _run([adb, "-s", serial, "shell", "dumpsys", "alarm"])
    notifications = _run(
        [adb, "-s", serial, "shell", "dumpsys", "notification"]
    )
    appops_text = appops.stdout if appops.returncode == 0 else "unknown"
    whitelist_text = whitelist.stdout if whitelist.returncode == 0 else ""
    alarm_text = alarms.stdout if alarms.returncode == 0 else ""
    notification_text = (
        notifications.stdout if notifications.returncode == 0 else ""
    )
    alarm_lines = [
        line for line in alarm_text.splitlines() if PACKAGE in line
    ]
    rows = [
        ("Serial", info.serial),
        ("API", str(info.sdk_int or "unknown")),
        ("ABI", info.abi or "unknown"),
        ("Device", f"{info.manufacturer} {info.model}".strip() or "unknown"),
        ("Timezone", info.timezone or "unknown"),
        ("Installed", f"{info.installed_version} ({info.installed_code})"),
        ("First install", info.first_install_time or "unknown"),
        (
            "Exact alarm app-op",
            "allow" if re.search(r"\ballow\b", appops_text) else "deny/unknown",
        ),
        (
            "Battery whitelist",
            "yes" if PACKAGE in whitelist_text else "no",
        ),
        (
            "Alarm entries",
            f"{len(alarm_lines)} "
            f"(deadline={any('ASSIGNMENT_DEADLINE' in line or 'ScheduledNotificationReceiver' in line for line in alarm_lines)})",
        ),
        ("Reminder channel", _notification_channel_summary(notification_text)),
    ]
    lines = ["| Field | Value |", "| --- | --- |"]
    lines.extend(f"| {key} | {value} |" for key, value in rows)
    return 0, "\n".join(lines)


def _run_batch(
    serial: str,
    adb: str,
    app_apk: Path,
    test_apk: Path,
    name: str,
    classes: Sequence[str],
) -> list[BatchResult]:
    for cmd in batch_commands(serial, adb, app_apk, test_apk, classes):
        completed = _run(cmd)
        if "install" in cmd and completed.returncode != 0:
            print(completed.stdout)
            print(completed.stderr, file=sys.stderr)
            return [
                BatchResult(
                    name=name,
                    serial=serial,
                    execution_error="APK install failed",
                )
            ]
        if "instrument" in cmd:
            print(completed.stdout)
            if completed.stderr.strip():
                print(completed.stderr, file=sys.stderr)
            result = summarize_results(
                name, completed.stdout, completed.returncode
            )
            result.serial = serial
            return [result]
    return [
        BatchResult(
            name=name,
            serial=serial,
            execution_error="instrumentation command was not executed",
        )
    ]


def _default_work_dir() -> Path:
    return _default_campus_build_dir("androidtest-run")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-manifest-only", action="store_true")
    parser.add_argument(
        "--local-fast",
        action="store_true",
        help=(
            "Incrementally mirror local_app to a persistent ASCII cache, repair "
            "local.properties escaping, and run unit tests + androidTest compile + lint "
            "without needing a device."
        ),
    )
    parser.add_argument("--cache-dir", type=Path)
    parser.add_argument("--gradle-tasks", nargs="+")
    parser.add_argument("--clean-cache", action="store_true")
    parser.add_argument("--force-pub-get", action="store_true")
    parser.add_argument(
        "--force-ascii-mirror",
        action="store_true",
        help="Force mirroring into an ASCII cache directory even when the workspace path is already ASCII.",
    )
    parser.add_argument("--use-daemon", action="store_true")
    parser.add_argument("--java-home", type=Path)
    parser.add_argument("--serial", action="append")
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--work-dir", type=Path)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--sdk-dir", type=Path)
    parser.add_argument("--flutter-sdk", type=Path)
    parser.add_argument("--allow-wipe-physical", action="store_true")
    parser.add_argument("--doze-probe", action="store_true")
    parser.add_argument("--oem-readonly-audit", action="store_true")
    args = parser.parse_args(argv)

    try:
        batches = verify_batch_manifest(default_android_test_dir())
        total = sum(len(items) for items in batches.values())
        print(f"[PASS] Android test manifest covers {total} classes in {len(batches)} batches.")
        if args.verify_manifest_only:
            return 0
        if args.local_fast:
            if args.oem_readonly_audit or args.doze_probe or args.allow_wipe_physical or args.serial:
                print(
                    "[FAIL] --local-fast runs host Gradle checks only and cannot be "
                    "combined with --serial, --oem-readonly-audit, --doze-probe, or "
                    "--allow-wipe-physical.",
                    file=sys.stderr,
                )
                return 2
            return run_local_fast(
                cache_dir=args.cache_dir or args.work_dir,
                tasks=args.gradle_tasks,
                sdk_dir=args.sdk_dir,
                flutter_sdk=args.flutter_sdk,
                java_home=args.java_home,
                clean_cache=args.clean_cache,
                force_pub_get=args.force_pub_get,
                force_ascii_mirror=args.force_ascii_mirror,
                use_daemon=args.use_daemon,
                dry_run=args.dry_run,
            )

        serials = normalize_serials(args.serial)
        if not serials:
            print(
                "[FAIL] --serial is required unless --verify-manifest-only or --local-fast is used.",
                file=sys.stderr,
            )
            return 2
        if args.oem_readonly_audit:
            if args.doze_probe or args.allow_wipe_physical or args.dry_run:
                print(
                    "[FAIL] --oem-readonly-audit cannot be combined with "
                    "--doze-probe, --allow-wipe-physical or --dry-run.",
                    file=sys.stderr,
                )
                return 2
            results = 0
            for serial in serials:
                code, report = run_oem_readonly_audit(serial, args.adb)
                print(f"\n### OEM read-only audit · {serial}\n")
                print(report)
                results = max(results, code)
            return results
        for serial in serials:
            if serial in PROTECTED_SERIALS:
                print(
                    f"[FAIL] Refusing protected data-preserving device {serial}. "
                    "Use a disposable emulator for instrumentation tests.",
                    file=sys.stderr,
                )
                return 2

        app_root = local_app_root()
        if args.dry_run:
            print(f"[DRY-RUN] project root: {app_root}")
            if not args.skip_build:
                print("+ " + " ".join(_gradle_command(app_root)))
            for serial in serials:
                _print_commands(
                    serial,
                    args.adb,
                    app_root / "build/app/outputs/flutter-apk/app-debug.apk",
                    app_root / "build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk",
                    batches,
                )
            if args.doze_probe:
                print("[DRY-RUN] batch4 will enter and reset Doze")
            return 0

        if not args.skip_build:
            build_root = _build_root(
                args.work_dir,
                sdk_dir=args.sdk_dir,
                flutter_sdk=args.flutter_sdk,
                force_ascii_mirror=args.force_ascii_mirror,
            )
            build = _run(
                _gradle_command(build_root),
                cwd=build_root / "android",
            )
            if build.returncode != 0:
                print(build.stdout)
                print(build.stderr, file=sys.stderr)
                print("[FAIL] Gradle build failed.", file=sys.stderr)
                return 1
        else:
            build_root = _resolve_skip_build_root(
                args.work_dir,
                app_root,
                force_ascii_mirror=args.force_ascii_mirror,
            )

        app_apk = _find_apk(build_root, "app-debug.apk")
        test_apk = _find_apk(build_root, "app-debug-androidTest.apk")
        devices: list[DeviceInfo] = []
        for serial in serials:
            info = probe_device(serial, args.adb)
            refusal = validate_destructive_target(
                info,
                allow_wipe_physical=args.allow_wipe_physical,
            )
            if refusal is not None:
                print(f"[FAIL] {refusal}", file=sys.stderr)
                return 2
            devices.append(info)

        results: list[BatchResult] = []
        for info in devices:
            serial = info.serial
            install_failed = False
            for name, classes in batches.items():
                print(
                    f"\n=== {serial} · {name} ({len(classes)} classes) ===",
                    flush=True,
                )
                try:
                    if args.doze_probe and name == "batch4_api_matrix_and_doze":
                        batch_results, doze_state = run_with_doze(
                            serial,
                            args.adb,
                            lambda: _run_batch(
                                serial,
                                args.adb,
                                app_apk,
                                test_apk,
                                name,
                                classes,
                            ),
                        )
                        for result in batch_results:
                            result.doze = doze_state
                        results.extend(batch_results)
                    else:
                        batch_results = _run_batch(
                            serial,
                            args.adb,
                            app_apk,
                            test_apk,
                            name,
                            classes,
                        )
                        results.extend(batch_results)
                except ManifestError as error:
                    results.append(
                        BatchResult(
                            name=name,
                            serial=serial,
                            execution_error=str(error),
                        )
                    )
                if any(
                    result.execution_error == "APK install failed"
                    for result in results
                    if result.serial == serial and result.name == name
                ):
                    install_failed = True
                    break
            if install_failed:
                continue

        print("\n### Android instrumentation summary\n")
        print(
            "| Serial | API | ABI | Device | Batch | Passed | Failed | "
            "Skipped | Assumption skip | Doze | Error |"
        )
        print(
            "| --- | ---: | --- | --- | --- | ---: | ---: | ---: | "
            "---: | --- | --- |"
        )
        by_serial = {info.serial: info for info in devices}
        for result in results:
            info = by_serial.get(result.serial)
            print(
                f"| {result.serial} | {(info.sdk_int if info else None) or '?'} | "
                f"{info.abi if info else '?'} | "
                f"{(info.manufacturer + ' ' + info.model).strip() if info else '?'} | "
                f"{result.name} | {result.passed} | {result.failed} | "
                f"{result.skipped} | {result.assumption_skipped} | "
                f"{result.doze} | "
                f"{result.execution_error or ''} |"
            )
        failed = any(
            result.failed > 0 or result.execution_error is not None
            for result in results
        )
        if len(results) != len(devices) * len(batches):
            failed = True
        if failed:
            print("\n[FAIL] One or more Android instrumentation batches failed.", file=sys.stderr)
            return 1
        print("\n[PASS] All Android instrumentation batches completed.")
        return 0
    except ManifestError as error:
        print(f"[FAIL] {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
