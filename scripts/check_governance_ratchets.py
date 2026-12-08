#!/usr/bin/env python3
"""Enforce non-increasing engineering governance ratchets across the workspace.

UI scale literal counters (`ui_spacing_literals`, `ui_radius_literals`,
`ui_duration_literals`) use a balanced-parenthesis regex scanner rather than a
full Dart AST parser. Known non-tracked forms (accepted against current repo
baseline):
- Dynamic/arithmetic/conditional expressions inside spacing/radius/duration
  arguments (e.g. `bottom: pad + 16`, `vertical: compact ? 3 : 7`,
  `Duration(milliseconds: _pressed ? 120 : 180)`, `Radius.circular(s * 0.18)`).
- Indirect variables/constants or helper return values (e.g. `const g = 14.0;
  EdgeInsets.all(g)`).
- `SizedBox` with `child:` and `SizedBox.square(...)` (fixed widget sizing, not
  spacing gaps).
- Non-millisecond `Duration` units (`days`/`hours`/`minutes`/`seconds`/
  `microseconds`).
- Scientific-notation literals (`1e2`), `Radius.elliptical(...)`, or constructor
  tear-offs not used in this repository.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any


SNAPSHOT_TEST_RE = re.compile(
    r"(?:^v\d|^batch\d|^pr\d|^phase\d|^aud\d|^nov_|_nov_|_v\d{2,}|_pilot_v\d|_\d{3,4}_test\.dart$|^review_.*remediation)"
)

_DART_STRING_OR_COMMENT_RE = re.compile(
    r"r?'''[\s\S]*?'''"
    + "|"
    + r'r?"""[\s\S]*?"""'
    + "|"
    + r"r?'(?:\\.|[^'\\\n])*'"
    + "|"
    + r'r?"(?:\\.|[^"\\\n])*"'
    + "|"
    + r"//[^\n]*"
    + "|"
    + r"/\*[\s\S]*?\*/"
)

_UI_NUM_LIT = r"(?:(?:\d[\d_]*(?:\.(?:\d[\d_]*)?)?)|(?:\.\d[\d_]*))"
_UI_INT_LIT = r"\d[\d_]*"
_UI_CALL_START_RE = re.compile(
    r"\b(?:EdgeInsets(?:Directional)?\.(all|symmetric|only|fromLTRB|fromSTEB)"
    r"|SizedBox|(?:BorderRadius|Radius)\.circular|Duration)\s*\("
)
_UI_ALL_NUMERIC_RE = re.compile(rf"^{_UI_NUM_LIT}$")
_UI_NAMED_SPACING_RE = re.compile(
    rf"^(?:horizontal|vertical|left|top|right|bottom|start|end)\s*:\s*{_UI_NUM_LIT}$"
)
_UI_SIZED_DIM_RE = re.compile(rf"^(?:width|height)\s*:\s*{_UI_NUM_LIT}$")
_UI_SIZED_CHILD_RE = re.compile(r"^child\s*:")
_UI_RADIUS_VAL_RE = re.compile(rf"^{_UI_NUM_LIT}$")
_UI_DURATION_MS_RE = re.compile(rf"^milliseconds\s*:\s*{_UI_INT_LIT}$")


def _iter_balanced_call_args(
    code: str,
    call_start_re: re.Pattern[str],
):
    for match in call_start_re.finditer(code):
        open_idx = match.end() - 1
        depth = 1
        i = open_idx + 1
        n = len(code)
        while i < n and depth > 0:
            ch = code[i]
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            i += 1
        if depth == 0:
            yield match, code[open_idx + 1 : i - 1]


def _split_top_level_args(args_str: str) -> list[str]:
    parts: list[str] = []
    cur: list[str] = []
    paren = 0
    bracket = 0
    brace = 0
    for ch in args_str:
        if ch == "(":
            paren += 1
        elif ch == ")":
            paren = max(0, paren - 1)
        elif ch == "[":
            bracket += 1
        elif ch == "]":
            bracket = max(0, bracket - 1)
        elif ch == "{":
            brace += 1
        elif ch == "}":
            brace = max(0, brace - 1)
        elif ch == "," and paren == 0 and bracket == 0 and brace == 0:
            item = "".join(cur).strip()
            if item:
                parts.append(item)
            cur = []
            continue
        cur.append(ch)
    tail = "".join(cur).strip()
    if tail:
        parts.append(tail)
    return parts


def count_ui_scale_literals(source: str) -> tuple[int, int, int]:
    """Count raw spacing, radius, and millisecond duration literals in Dart code."""
    code_only = _strip_comments_and_strings(source)
    spacing = 0
    radius = 0
    duration = 0
    for match, args_str in _iter_balanced_call_args(code_only, _UI_CALL_START_RE):
        head = match.group(0)
        args = _split_top_level_args(args_str)
        if head.startswith("EdgeInsets"):
            kind = match.group(1)
            if kind == "all":
                if len(args) == 1 and _UI_ALL_NUMERIC_RE.match(args[0]):
                    spacing += 1
            elif kind in ("symmetric", "only"):
                for arg in args:
                    if _UI_NAMED_SPACING_RE.match(arg):
                        spacing += 1
            elif kind in ("fromLTRB", "fromSTEB"):
                for arg in args:
                    if _UI_ALL_NUMERIC_RE.match(arg):
                        spacing += 1
        elif head.startswith("SizedBox"):
            if not any(_UI_SIZED_CHILD_RE.match(arg) for arg in args):
                for arg in args:
                    if _UI_SIZED_DIM_RE.match(arg):
                        spacing += 1
        elif head.startswith(("BorderRadius.circular", "Radius.circular")):
            if len(args) == 1 and _UI_RADIUS_VAL_RE.match(args[0]):
                radius += 1
        elif head.startswith("Duration"):
            for arg in args:
                if _UI_DURATION_MS_RE.match(arg):
                    duration += 1
    return spacing, radius, duration


def _strip_comments(source: str) -> str:
    def _replace(match: re.Match[str]) -> str:
        token = match.group(0)
        return "" if token.startswith(("//", "/*")) else token

    return _DART_STRING_OR_COMMENT_RE.sub(_replace, source)


def _strip_comments_and_strings(source: str) -> str:
    def _replace(match: re.Match[str]) -> str:
        token = match.group(0)
        return "" if token.startswith(("//", "/*")) else '""'

    return _DART_STRING_OR_COMMENT_RE.sub(_replace, source)


def _discover_workspace_dirs(repo: Path) -> tuple[list[Path], list[Path]]:
    ws = repo / "study_assistant-1.1.0"
    lib_dirs: list[Path] = []
    test_dirs: list[Path] = []
    candidates = [ws / "local_app"]
    pkgs_dir = ws / "packages"
    if pkgs_dir.is_dir():
        candidates.extend(
            sorted(p for p in pkgs_dir.iterdir() if p.is_dir() and (p / "pubspec.yaml").is_file())
        )
    for member in candidates:
        if (member / "lib").is_dir():
            lib_dirs.append(member / "lib")
        if (member / "test").is_dir():
            test_dirs.append(member / "test")
    return lib_dirs, test_dirs


def _extract_class_body(source: str, class_name: str) -> str:
    match = re.search(rf"\bclass\s+{re.escape(class_name)}\b[^{{]*\{{", source)
    if not match:
        return ""
    idx = match.end() - 1
    depth = 0
    in_single = False
    in_double = False
    escape = False
    for pos in range(idx, len(source)):
        ch = source[pos]
        if escape:
            escape = False
            continue
        if in_single:
            if ch == "\\":
                escape = True
            elif ch == "'":
                in_single = False
            continue
        if in_double:
            if ch == "\\":
                escape = True
            elif ch == '"':
                in_double = False
            continue
        if ch == "'":
            in_single = True
        elif ch == '"':
            in_double = True
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return source[idx + 1 : pos]
    return ""


def _split_top_level_members(body: str) -> list[str]:
    members: list[str] = []
    buf: list[str] = []
    brace = paren = bracket = 0
    in_single = in_double = escape = False
    for ch in body:
        buf.append(ch)
        if escape:
            escape = False
            continue
        if in_single:
            if ch == "\\":
                escape = True
            elif ch == "'":
                in_single = False
            continue
        if in_double:
            if ch == "\\":
                escape = True
            elif ch == '"':
                in_double = False
            continue
        if ch == "'":
            in_single = True
        elif ch == '"':
            in_double = True
        elif ch == "{":
            brace += 1
        elif ch == "}":
            brace -= 1
            if brace == 0 and paren == 0 and bracket == 0:
                text = "".join(buf).strip()
                if text:
                    members.append(text)
                buf.clear()
        elif ch == "(":
            paren += 1
        elif ch == ")":
            paren -= 1
        elif ch == "[":
            bracket += 1
        elif ch == "]":
            bracket -= 1
        elif ch == ";" and brace == 0 and paren == 0 and bracket == 0:
            text = "".join(buf).strip()
            if text:
                members.append(text)
            buf.clear()
    return members


def _count_declared_vars_in_field_stmt(stmt: str) -> int:
    """Count comma-separated variable declarations in a field statement."""
    depth_paren = depth_angle = depth_brace = depth_bracket = 0
    in_single = in_double = escape = False
    commas = 0
    for ch in stmt:
        if escape:
            escape = False
            continue
        if in_single:
            if ch == "\\":
                escape = True
            elif ch == "'":
                in_single = False
            continue
        if in_double:
            if ch == "\\":
                escape = True
            elif ch == '"':
                in_double = False
            continue
        if ch == "'":
            in_single = True
        elif ch == '"':
            in_double = True
        elif ch == "(":
            depth_paren += 1
        elif ch == ")":
            depth_paren -= 1
        elif ch == "<":
            depth_angle += 1
        elif ch == ">":
            if depth_angle > 0:
                depth_angle -= 1
        elif ch == "{":
            depth_brace += 1
        elif ch == "}":
            depth_brace -= 1
        elif ch == "[":
            depth_bracket += 1
        elif ch == "]":
            depth_bracket -= 1
        elif (
            ch == ","
            and depth_paren == 0
            and depth_angle == 0
            and depth_brace == 0
            and depth_bracket == 0
        ):
            commas += 1
    return commas + 1


def count_class_fields(source: str, class_name: str) -> int:
    cleaned = _strip_comments(source)
    body = _extract_class_body(cleaned, class_name)
    if not body:
        return 0
    count = 0
    for raw_member in _split_top_level_members(body):
        # Strip leading annotations like @override
        member = re.sub(r"^(?:@\w+(?:\([^)]*\))?\s+)+", "", raw_member).strip()
        if not member or not member.endswith(";"):
            continue
        # Exclude constructors
        if re.match(rf"^(?:const\s+|factory\s+)?{re.escape(class_name)}(?:\.\w+)?\s*\(", member):
            continue
        # Exclude expression-bodied getters/setters/methods (`=>`)
        if "=>" in member:
            # Check if `=>` appears before `=` (not `=>` inside a closure assigned to a field)
            # Find top-level `=` (not `==`, `!=`, `<=`, `>=`, `=>`)
            has_assignment = False
            has_arrow = False
            d_p = d_b = d_k = 0
            for i, ch in enumerate(member):
                if ch == "(":
                    d_p += 1
                elif ch == ")":
                    d_p -= 1
                elif ch == "{":
                    d_b += 1
                elif ch == "}":
                    d_b -= 1
                elif ch == "[":
                    d_k += 1
                elif ch == "]":
                    d_k -= 1
                elif d_p == 0 and d_b == 0 and d_k == 0 and ch == "=":
                    nxt = member[i + 1] if i + 1 < len(member) else ""
                    prev = member[i - 1] if i > 0 else ""
                    if nxt == ">":
                        has_arrow = True
                        break
                    if nxt != "=" and prev not in ("!", "<", ">", "="):
                        has_assignment = True
                        break
            if has_arrow and not has_assignment:
                continue
        # Exclude abstract/external methods ending with `);` (no top-level `=`)
        if re.search(r"\)\s*;$", member) and "=" not in member:
            continue
        # Exclude `get name;` / `set name(...)`
        if re.search(r"\b(?:get|set)\s+[A-Za-z_]\w*\s*(?:\(|=>|;)", member):
            continue
        count += _count_declared_vars_in_field_stmt(member)
    return count


def measure_metrics(
    repo: Path,
    *,
    mock_initial_values_allowlist: set[str] | None = None,
    shared_preferences_lib_files_allowlist: set[str] | None = None,
) -> dict[str, int]:
    ws = repo / "study_assistant-1.1.0"
    app_lib = ws / "local_app" / "lib"
    lib_dirs, test_dirs = _discover_workspace_dirs(repo)
    allowlist = {
        p.replace("\\", "/").lstrip("./")
        for p in (mock_initial_values_allowlist or ())
    }
    sp_allowlist = {
        p.replace("\\", "/").lstrip("./")
        for p in (shared_preferences_lib_files_allowlist or ())
    }
    repo_resolved = repo.resolve()

    store_path = app_lib / "src" / "services" / "assignment_store.dart"
    store_fields = (
        count_class_fields(store_path.read_text(encoding="utf-8"), "AssignmentStore")
        if store_path.is_file()
        else 0
    )

    store_importers = 0
    if app_lib.is_dir():
        for f in app_lib.rglob("*.dart"):
            if f.name.startswith("assignment_store"):
                continue
            text = f.read_text(encoding="utf-8")
            if re.search(
                r"""^\s*(?:import|export)\s+['"][^'"]*assignment_store\.dart['"]""",
                text,
                re.MULTILINE,
            ):
                store_importers += 1

    repo_path = app_lib / "src" / "local" / "local_assignment_repository.dart"
    local_repo_lines = (
        len(repo_path.read_text(encoding="utf-8").splitlines())
        if repo_path.is_file()
        else 0
    )

    shared_prefs_files = 0
    prefs_reload_calls = 0
    method_channel_ctors = 0
    method_channel_invokes = 0
    silent_catch_underscore = 0
    raw_from_env = 0

    for d in lib_dirs:
        for f in d.rglob("*.dart"):
            text = f.read_text(encoding="utf-8")
            code_only = _strip_comments_and_strings(text)
            if (
                "package:shared_preferences/" in _strip_comments(text)
                or re.search(r"\bSharedPreferences\b", code_only)
            ):
                rel_lib = f.resolve().relative_to(repo_resolved).as_posix()
                if rel_lib not in sp_allowlist:
                    shared_prefs_files += 1
            prefs_reload_calls += len(re.findall(r"\.reload\s*\(\s*\)", text))
            method_channel_ctors += len(re.findall(r"\bMethodChannel\s*\(", text))
            method_channel_invokes += len(
                re.findall(r"\.invoke(?:Method|ListMethod|MapMethod)\s*(?:<[^>]+>)?\s*\(", text)
            )
            silent_catch_underscore += len(
                re.findall(r"\bcatch\s*\(\s*_\s*(?:,\s*_\s*)?\)", text)
            )
            if f.name != "build_env_config.dart":
                raw_from_env += len(re.findall(r"\bfromEnvironment\s*\(", text))

    mock_initial_values = 0
    business_ui_mock_initial_values = 0
    business_ui_seed_raw = 0
    snapshot_tests = 0
    for d in test_dirs:
        for f in d.rglob("*.dart"):
            text = f.read_text(encoding="utf-8")
            code_only = _strip_comments_and_strings(text)
            calls = len(re.findall(r"\bsetMockInitialValues\s*\(", text))
            mock_initial_values += calls
            seed_raw_calls = len(re.findall(r"\bseedRaw\s*\(", code_only))
            if calls or seed_raw_calls:
                rel = f.resolve().relative_to(repo_resolved).as_posix()
                if rel not in allowlist:
                    business_ui_mock_initial_values += calls
                    business_ui_seed_raw += seed_raw_calls
            if f.name.endswith("_test.dart") and SNAPSHOT_TEST_RE.search(f.name):
                snapshot_tests += 1

    ui_spacing_literals = 0
    ui_radius_literals = 0
    ui_duration_literals = 0
    for ui_subdir in ("app", "features"):
        ui_dir = app_lib / "src" / ui_subdir
        if not ui_dir.is_dir():
            continue
        for f in ui_dir.rglob("*.dart"):
            if f.name == "journal_tokens.dart":
                continue
            sp, rad, dur = count_ui_scale_literals(f.read_text(encoding="utf-8"))
            ui_spacing_literals += sp
            ui_radius_literals += rad
            ui_duration_literals += dur

    return {
        "assignment_store_fields": store_fields,
        "assignment_store_lib_importers": store_importers,
        "local_repository_lines": local_repo_lines,
        "shared_preferences_lib_files": shared_prefs_files,
        "prefs_reload_calls": prefs_reload_calls,
        "method_channel_ctors": method_channel_ctors,
        "method_channel_invokes": method_channel_invokes,
        "mock_initial_values_calls": mock_initial_values,
        "business_ui_mock_initial_values_calls": business_ui_mock_initial_values,
        "business_ui_seed_raw_calls": business_ui_seed_raw,
        "silent_catch_underscore": silent_catch_underscore,
        "raw_from_environment_outside_config": raw_from_env,
        "snapshot_named_tests": snapshot_tests,
        "ui_spacing_literals": ui_spacing_literals,
        "ui_radius_literals": ui_radius_literals,
        "ui_duration_literals": ui_duration_literals,
    }


def evaluate_ratchets(
    metrics: dict[str, int],
    config: dict[str, Any],
) -> list[str]:
    failures: list[str] = []
    max_rules = [
        ("assignment_store_fields", "assignment_store_fields_max"),
        ("assignment_store_lib_importers", "assignment_store_lib_importers_max"),
        ("local_repository_lines", "local_repository_lines_max"),
        ("shared_preferences_lib_files", "shared_preferences_lib_files_max"),
        ("prefs_reload_calls", "prefs_reload_calls_max"),
        ("method_channel_ctors", "method_channel_ctors_max"),
        ("method_channel_invokes", "method_channel_invokes_max"),
        ("mock_initial_values_calls", "mock_initial_values_calls_max"),
        ("silent_catch_underscore", "silent_catch_underscore_max"),
        ("raw_from_environment_outside_config", "raw_from_environment_outside_config"),
        ("snapshot_named_tests", "snapshot_named_tests"),
        ("ui_spacing_literals", "ui_spacing_literals_max"),
        ("ui_radius_literals", "ui_radius_literals_max"),
        ("ui_duration_literals", "ui_duration_literals_max"),
    ]
    for metric_key, limit_key in max_rules:
        if limit_key not in config:
            failures.append(f"Missing ratchet threshold: {limit_key}")
            continue
        actual = metrics[metric_key]
        limit = int(config[limit_key])
        if actual > limit:
            failures.append(f"{metric_key}: actual {actual} > max {limit} ({limit_key})")

    if "business_ui_mock_initial_values_calls_max" not in config:
        failures.append(
            "Missing ratchet threshold: business_ui_mock_initial_values_calls_max"
        )
    else:
        actual_biz = metrics.get("business_ui_mock_initial_values_calls", 0)
        limit_biz = int(config["business_ui_mock_initial_values_calls_max"])
        if actual_biz > limit_biz:
            failures.append(
                f"business_ui_mock_initial_values_calls: actual {actual_biz} > max {limit_biz} "
                "(business_ui_mock_initial_values_calls_max; use TestStorageSeeder instead of raw setMockInitialValues)"
            )

    if "business_ui_seed_raw_calls_max" not in config:
        failures.append(
            "Missing ratchet threshold: business_ui_seed_raw_calls_max"
        )
    else:
        actual_seed_raw = metrics.get("business_ui_seed_raw_calls", 0)
        limit_seed_raw = int(config["business_ui_seed_raw_calls_max"])
        if actual_seed_raw > limit_seed_raw:
            failures.append(
                f"business_ui_seed_raw_calls: actual {actual_seed_raw} > max {limit_seed_raw} "
                "(business_ui_seed_raw_calls_max; replace seedRaw with semantic seeding once P2 repository interfaces land)"
            )

    if "prefs_reload_calls_min" in config:
        min_reloads = int(config["prefs_reload_calls_min"])
        actual_reloads = metrics["prefs_reload_calls"]
        if actual_reloads < min_reloads:
            failures.append(
                f"prefs_reload_calls: actual {actual_reloads} < min {min_reloads} "
                "(prefs_reload_calls_min; Route A preserves all 30 cross-engine .reload() calls)"
            )
    return failures


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="Repository root directory",
    )
    parser.add_argument(
        "--config",
        type=Path,
        default=None,
        help="Path to governance_ratchets.json (defaults to <repo>/scripts/governance_ratchets.json)",
    )
    parser.add_argument(
        "--print-json",
        action="store_true",
        help="Print measured metrics as JSON",
    )
    args = parser.parse_args(argv)
    repo = args.repo.resolve()
    config_path = (args.config or (repo / "scripts" / "governance_ratchets.json")).resolve()
    if not config_path.is_file():
        print(f"[FAIL] Missing ratchet config: {config_path}", file=sys.stderr)
        return 1
    config = json.loads(config_path.read_text(encoding="utf-8"))
    raw_allowlist = config.get("mock_initial_values_allowlist") or []
    raw_sp_allowlist = config.get("shared_preferences_lib_files_allowlist") or []
    metrics = measure_metrics(
        repo,
        mock_initial_values_allowlist={str(p) for p in raw_allowlist},
        shared_preferences_lib_files_allowlist={str(p) for p in raw_sp_allowlist},
    )
    if args.print_json:
        print(json.dumps(metrics, indent=2, sort_keys=True))
    failures = evaluate_ratchets(metrics, config)
    if failures:
        for item in failures:
            print(f"[FAIL] {item}", file=sys.stderr)
        return 1
    summary = ", ".join(f"{k}={v}" for k, v in sorted(metrics.items()))
    print(f"[PASS] Governance ratchets within bounds ({summary})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
