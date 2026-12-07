#!/usr/bin/env python3
"""Select affected Dart/Flutter tests by reverse import/export/part closure."""

from __future__ import annotations

import argparse
from collections import deque
from dataclasses import dataclass, field
import json
from pathlib import Path
import re
import subprocess
import sys

_LINE_COMMENT_RE = re.compile(r"//.*$", re.MULTILINE)
_BLOCK_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)

# Match import/export (with optional conditional `if (...) '...'`) and part / part of.
_DIRECTIVE_STMT_RE = re.compile(
    r"^\s*(import|export|part\s+of|part)\b([^;]*);",
    re.MULTILINE,
)
_URI_LITERAL_RE = re.compile(r"""['"]([^'"]+)['"]""")
_PUBSPEC_NAME_RE = re.compile(r"^\s*name\s*:\s*([A-Za-z_][A-Za-z0-9_]*)\s*$", re.MULTILINE)


@dataclass(frozen=True)
class WorkspaceMember:
    name: str
    root: Path
    is_local_app: bool


@dataclass(frozen=True)
class AffectedSelection:
    pure_package_tests: dict[str, list[str]] = field(default_factory=dict)
    local_app_tests: list[str] = field(default_factory=list)
    requires_full: bool = False
    reasons: list[str] = field(default_factory=list)
    changed_files: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, object]:
        return {
            "pure_package_tests": self.pure_package_tests,
            "local_app_tests": self.local_app_tests,
            "requires_full": self.requires_full,
            "reasons": self.reasons,
            "changed_files": self.changed_files,
        }


def _strip_comments(source: str) -> str:
    return _LINE_COMMENT_RE.sub("", _BLOCK_COMMENT_RE.sub("", source))


def discover_workspace_members(repo: Path) -> list[WorkspaceMember]:
    ws = (repo / "study_assistant-1.1.0").resolve()
    members: list[WorkspaceMember] = []

    def _read_pkg_name(pkg_dir: Path, fallback: str) -> str:
        pubspec = pkg_dir / "pubspec.yaml"
        if pubspec.is_file():
            m = _PUBSPEC_NAME_RE.search(pubspec.read_text(encoding="utf-8", errors="replace"))
            if m:
                return m.group(1)
        return fallback

    app_dir = ws / "local_app"
    if app_dir.is_dir():
        members.append(
            WorkspaceMember(
                name=_read_pkg_name(app_dir, "study_assistant_mobile"),
                root=app_dir.resolve(),
                is_local_app=True,
            )
        )

    pkgs_dir = ws / "packages"
    if pkgs_dir.is_dir():
        for pkg in sorted(pkgs_dir.iterdir(), key=lambda p: p.name):
            if pkg.is_dir() and (pkg / "pubspec.yaml").is_file():
                members.append(
                    WorkspaceMember(
                        name=_read_pkg_name(pkg, pkg.name),
                        root=pkg.resolve(),
                        is_local_app=False,
                    )
                )
    return members


def _extract_directives(source: str) -> list[tuple[str, list[str]]]:
    """Return list of (kind, [uri, ...]) where kind is import|export|part|part of."""
    cleaned = _strip_comments(source)
    results: list[tuple[str, list[str]]] = []
    for match in _DIRECTIVE_STMT_RE.finditer(cleaned):
        raw_kind = " ".join(match.group(1).split())
        body = match.group(2)
        uris = _URI_LITERAL_RE.findall(body)
        if uris:
            results.append((raw_kind, uris))
    return results


def _resolve_uri(
    source_file: Path,
    uri: str,
    pkg_lib_by_name: dict[str, Path],
) -> Path | None:
    if uri.startswith("dart:"):
        return None
    if uri.startswith("package:"):
        rest = uri[len("package:") :]
        if "/" not in rest:
            return None
        pkg_name, rel = rest.split("/", 1)
        lib_dir = pkg_lib_by_name.get(pkg_name)
        if lib_dir is None:
            return None
        return (lib_dir / rel).resolve()
    return (source_file.parent / uri).resolve()


def build_reverse_dependency_graph(
    repo: Path,
) -> tuple[list[WorkspaceMember], dict[Path, set[Path]], dict[Path, WorkspaceMember]]:
    """Build reverse dependency graph: target_file -> set of files that depend on it."""
    members = discover_workspace_members(repo)
    pkg_lib_by_name = {m.name: (m.root / "lib").resolve() for m in members}
    reverse_edges: dict[Path, set[Path]] = {}
    file_to_member: dict[Path, WorkspaceMember] = {}

    for member in members:
        for sub in ("lib", "test"):
            sub_dir = member.root / sub
            if not sub_dir.is_dir():
                continue
            for dart_file in sorted(sub_dir.rglob("*.dart")):
                resolved = dart_file.resolve()
                file_to_member[resolved] = member
                reverse_edges.setdefault(resolved, set())

    for dart_file in list(file_to_member):
        try:
            source = dart_file.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for kind, uris in _extract_directives(source):
            for uri in uris:
                target = _resolve_uri(dart_file, uri, pkg_lib_by_name)
                if target is None:
                    continue
                if kind in ("import", "export"):
                    reverse_edges.setdefault(target, set()).add(dart_file)
                elif kind in ("part", "part of"):
                    # Bidirectional coupling between library and part files so editing
                    # either propagates to all importers of the owning library.
                    reverse_edges.setdefault(target, set()).add(dart_file)
                    reverse_edges.setdefault(dart_file, set()).add(target)

    return members, reverse_edges, file_to_member


def _git_changed_files(repo: Path, base: str | None = None) -> list[str]:
    paths: set[str] = set()
    commands: list[tuple[list[str], bool]] = [
        (["git", "-c", "core.quotePath=false", "diff", "--name-only", "-z", "HEAD"], False),
        (["git", "-c", "core.quotePath=false", "diff", "--cached", "--name-only", "-z"], False),
        (
            [
                "git",
                "-c",
                "core.quotePath=false",
                "ls-files",
                "--others",
                "--exclude-standard",
                "-z",
            ],
            False,
        ),
    ]
    if base is not None:
        resolved = subprocess.run(
            ["git", "rev-parse", "--verify", "--end-of-options", f"{base}^{{commit}}"],
            cwd=repo,
            capture_output=True,
            text=True,
        )
        if resolved.returncode != 0:
            raise RuntimeError(f"[FAIL] Invalid git baseline for --affected: {base}")
        commands.append(
            (
                [
                    "git",
                    "-c",
                    "core.quotePath=false",
                    "diff",
                    "--name-only",
                    "-z",
                    resolved.stdout.strip(),
                    "HEAD",
                    "--",
                ],
                False,
            )
        )
    for cmd, allow_fail in commands:
        proc = subprocess.run(cmd, cwd=repo, capture_output=True)
        if proc.returncode != 0:
            if allow_fail:
                continue
            raise RuntimeError(f"[FAIL] Failed to collect changed files: {' '.join(cmd)}")
        for raw in proc.stdout.split(b"\x00"):
            if raw:
                paths.add(raw.decode("utf-8", errors="replace").replace("\\", "/"))

    if not paths and base is None:
        # Clean worktree with no explicit base: inspect the latest commit (HEAD^..HEAD).
        proc = subprocess.run(
            ["git", "-c", "core.quotePath=false", "diff", "--name-only", "-z", "HEAD^", "HEAD"],
            cwd=repo,
            capture_output=True,
        )
        if proc.returncode == 0:
            for raw in proc.stdout.split(b"\x00"):
                if raw:
                    paths.add(raw.decode("utf-8", errors="replace").replace("\\", "/"))

    return sorted(paths)


def _norm_rel(path: Path, root: Path) -> str:
    return path.resolve().relative_to(root.resolve()).as_posix()


_DOCS_OR_META_ROOT_FILES = frozenset(
    {
        "AGENTS.md",
        "CLAUDE.md",
        "README.md",
        "CHANGELOG.md",
        "CONTRIBUTING.md",
        "SECURITY.md",
        "LICENSE",
        ".ignore",
        ".gitignore",
        ".gitattributes",
        "study_assistant-1.1.0/README.md",
        "study_assistant-1.1.0/LICENSE",
        "study_assistant-1.1.0/.gitignore",
    }
)
_DOCS_OR_META_PREFIXES = (
    "docs/",
    ".agents/",
    ".github/",
    ".githooks/",
    "scripts/",
    "references/",
)


def _is_non_app_meta_path(rel: str) -> bool:
    return rel in _DOCS_OR_META_ROOT_FILES or rel.startswith(_DOCS_OR_META_PREFIXES)


def select_affected_tests(
    repo: Path,
    changed_files: list[str],
) -> AffectedSelection:
    repo = repo.resolve()
    ws = (repo / "study_assistant-1.1.0").resolve()
    members, reverse_edges, file_to_member = build_reverse_dependency_graph(repo)
    local_app = next((m for m in members if m.is_local_app), None)
    member_by_dir = {m.root: m for m in members}

    normalized_changed = sorted({p.replace("\\", "/").lstrip("./") for p in changed_files if p.strip()})
    reasons: list[str] = []
    requires_full = False
    seeds: set[Path] = set()
    extra_tests: set[Path] = set()

    arch_guard = (
        (local_app.root / "test/guards/architecture_guard_test.dart").resolve()
        if local_app is not None
        else None
    )
    manifest_guard = (
        (local_app.root / "test/guards/android_manifest_test.dart").resolve()
        if local_app is not None
        else None
    )
    ui_guard = (
        (local_app.root / "test/guards/ui_design_system_guard_test.dart").resolve()
        if local_app is not None
        else None
    )

    for rel in normalized_changed:
        full = (repo / rel).resolve()
        lower = rel.lower()

        # Workspace-wide dependency/analyzer/asset/top-level Gradle config -> fail-closed to full suite.
        if (
            rel in ("study_assistant-1.1.0/pubspec.yaml", "study_assistant-1.1.0/pubspec.lock")
            or rel.endswith("/pubspec.yaml")
            or rel.endswith("/pubspec.lock")
            or rel.endswith("/analysis_options.yaml")
            or lower.startswith("study_assistant-1.1.0/local_app/assets/")
            or rel
            in (
                "study_assistant-1.1.0/local_app/android/build.gradle",
                "study_assistant-1.1.0/local_app/android/settings.gradle",
                "study_assistant-1.1.0/local_app/android/gradle.properties",
            )
            or lower.startswith("study_assistant-1.1.0/local_app/android/gradle/")
        ):
            requires_full = True
            reasons.append(f"workspace/package config changed: {rel}")
            continue

        # Android app files (Manifest, res/* including dimens.xml/colors.xml/layouts/raw,
        # Kotlin sources, app/build.gradle, etc.) -> run both Android manifest & architecture guards.
        if rel.startswith("study_assistant-1.1.0/local_app/android/"):
            added_guard = False
            if manifest_guard is not None and manifest_guard.is_file():
                extra_tests.add(manifest_guard)
                added_guard = True
            if arch_guard is not None and arch_guard.is_file():
                extra_tests.add(arch_guard)
                added_guard = True
            if not added_guard:
                requires_full = True
                reasons.append(f"android file changed without local guard tests: {rel}")
            continue

        # Supabase migrations/functions -> architecture guard verifies SQL contracts.
        if rel.startswith("supabase/"):
            if arch_guard is not None and arch_guard.is_file():
                extra_tests.add(arch_guard)
            continue

        if rel.endswith(".dart"):
            if full in file_to_member:
                seeds.add(full)
                if arch_guard is not None and arch_guard.is_file():
                    extra_tests.add(arch_guard)
                if (
                    local_app is not None
                    and full.is_relative_to(local_app.root / "lib")
                ):
                    if ui_guard is not None and ui_guard.is_file():
                        extra_tests.add(ui_guard)
                    if (
                        manifest_guard is not None
                        and manifest_guard.is_file()
                        and (
                            "local_notification_" in full.name
                            or full.name == "permission_settings_service.dart"
                        )
                    ):
                        extra_tests.add(manifest_guard)
            elif full.is_relative_to(ws):
                # Deleted Dart file or Dart file outside lib/test (e.g., local_app/tool/):
                # include any reverse-edge dependents and fail-closed if untracked.
                if full in reverse_edges:
                    seeds.add(full)
                    if arch_guard is not None and arch_guard.is_file():
                        extra_tests.add(arch_guard)
                else:
                    requires_full = True
                    reasons.append(f"unmapped or deleted workspace Dart file: {rel}")
            continue

        # Non-Dart fixtures or test vectors inside a workspace member:
        # match tests in that member referencing the filename, or fall back to all tests in that member.
        if full.is_relative_to(ws):
            owner_member = next(
                (m for m in members if full.is_relative_to(m.root)),
                None,
            )
            if owner_member is not None and (
                full.is_relative_to(owner_member.root / "test")
                or full.is_relative_to(owner_member.root / "test_vectors")
            ):
                basename = full.name
                member_tests = [
                    p
                    for p, m in file_to_member.items()
                    if m == owner_member and p.name.endswith("_test.dart") and p.is_file()
                ]
                matched: list[Path] = []
                for test_file in member_tests:
                    try:
                        if basename in test_file.read_text(encoding="utf-8", errors="replace"):
                            matched.append(test_file)
                    except OSError:
                        continue
                extra_tests.update(matched if matched else member_tests)
                continue

            if not _is_non_app_meta_path(rel):
                requires_full = True
                reasons.append(f"unmapped workspace file changed (fail-closed): {rel}")
            continue

        if not _is_non_app_meta_path(rel):
            requires_full = True
            reasons.append(f"unmapped repository file changed (fail-closed): {rel}")

    # BFS over reverse dependency graph from all changed Dart seeds.
    visited: set[Path] = set()
    queue: deque[Path] = deque(seeds)
    while queue:
        current = queue.popleft()
        if current in visited:
            continue
        visited.add(current)
        for dependent in reverse_edges.get(current, ()):
            if dependent not in visited:
                queue.append(dependent)

    selected_test_paths = {
        p
        for p in (visited | extra_tests)
        if p.name.endswith("_test.dart") and p.is_file() and p in file_to_member
    }

    pure_tests: dict[str, list[str]] = {}
    app_tests: list[str] = []
    for test_file in sorted(selected_test_paths):
        member = file_to_member[test_file]
        rel_to_member = _norm_rel(test_file, member.root)
        if member.is_local_app:
            app_tests.append(rel_to_member)
        else:
            pure_tests.setdefault(member.root.name, []).append(rel_to_member)

    for pkg_name in pure_tests:
        pure_tests[pkg_name].sort()
    app_tests.sort()
    del member_by_dir

    return AffectedSelection(
        pure_package_tests=dict(sorted(pure_tests.items())),
        local_app_tests=app_tests,
        requires_full=requires_full,
        reasons=reasons,
        changed_files=normalized_changed,
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="Repository root directory",
    )
    parser.add_argument(
        "--base",
        default=None,
        help="Git baseline commit/ref to diff against (combined with working tree changes)",
    )
    parser.add_argument(
        "--files",
        nargs="*",
        default=None,
        help="Explicit repo-relative changed file paths (bypasses git diff discovery)",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit selection result as JSON",
    )
    args = parser.parse_args(argv)
    repo = args.repo.resolve()
    try:
        changed = (
            list(args.files)
            if args.files is not None
            else _git_changed_files(repo, args.base)
        )
        selection = select_affected_tests(repo, changed)
    except RuntimeError as err:
        print(str(err), file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps(selection.to_dict(), indent=2, ensure_ascii=False))
        return 0

    if selection.requires_full:
        print("REQUIRES_FULL=true")
        for reason in selection.reasons:
            print(f"reason: {reason}")
        return 0

    for pkg_name, tests in selection.pure_package_tests.items():
        for test_path in tests:
            print(f"packages/{pkg_name}/{test_path}")
    for test_path in selection.local_app_tests:
        print(f"local_app/{test_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
