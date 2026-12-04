"""Check published-version references and links in tracked Markdown."""

import argparse
from collections import Counter
from functools import cache
from html import unescape
from pathlib import Path, PurePosixPath
import posixpath
import re
import subprocess
from urllib.parse import unquote


STATE = "docs/ai-workflow/PROJECT_STATE.md"
LEDGER = "docs/待处理体验反馈.md"
ARCH = "docs/architecture/ARCHITECTURE.md"
PUBSPEC = "study_assistant-1.1.0/local_app/pubspec.yaml"
VERSION = r"\d+\.\d+\.\d+"
IDENTITY = rf"{VERSION}\+\d+"
FENCE = re.compile(r"^ {0,3}(\x60{3,}|~{3,})(.*)$")
HEADING = re.compile(r"^ {0,3}#{1,6}\s+(.+?)\s*#*\s*$")
HTML_ANCHOR = re.compile(r'<a\b[^>]*\b(?:id|name)=["\']([^"\']+)["\']')
INLINE_CODE = re.compile(r"(\x60+).*?\1")
LINK_TARGET = r"(<[^>\n]+>|(?:[^\s()<>]|\([^()\n]*\))+)"
INLINE_LINK = re.compile(rf"\]\(\s*{LINK_TARGET}(?=\s|\))")
REFERENCE_LINK = re.compile(rf"^ {{0,3}}\[[^]\n]+\]:\s*{LINK_TARGET}(?=\s|$)")
EXTERNAL_ABSOLUTE = re.compile(r"^(?:[A-Za-z]:[/\\]|[/\\](?!/)|file:)", re.I)
REMOTE = re.compile(r"^(?:[A-Za-z][A-Za-z0-9+.-]*:|//)")
LINE_ANCHOR = re.compile(r"L[1-9]\d*(?:-L[1-9]\d*)?")


def git(root, *args):
    return subprocess.run(
        ["git", *args], cwd=root, capture_output=True, check=False,
    )


def markdown_lines(text):
    fence = ""
    text = re.sub(
        r"<!--.*?-->",
        lambda match: "\n" * match[0].count("\n"),
        text,
        flags=re.S,
    )
    for line_number, line in enumerate(text.splitlines(), 1):
        marker = FENCE.match(line)
        if fence:
            if (
                marker and marker[1].startswith(fence)
                and not marker[2].strip()
            ):
                fence = ""
            continue
        if marker:
            fence = marker[1]
            continue
        yield line_number, line


def check_versions(root, project_state):
    state = re.search(
        rf"^## 当前迭代进度[^\n]*?正式版\s+({IDENTITY})", project_state, re.M,
    )
    ledger = re.search(
        rf"^基线\s+\*\*({IDENTITY})\*\*", (root / LEDGER).read_text(encoding="utf-8"), re.M,
    )
    changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
    versions = [
        f"{entry[1]}+{entry[2]}"
        for entry in re.finditer(
            rf"^##\s+v?({VERSION})\s*[（(](\d+)[）)]([^\n]*)", changelog, re.M,
        )
        if not re.match(r"[\s—–\-（(]*(?:未发布|未公开|冻结草稿|unreleased)", entry[3], re.I)
    ]
    marker = re.search(
        rf"^# formal-release:\s+({IDENTITY})\s*$",
        (root / PUBSPEC).read_text(encoding="utf-8"),
        re.M,
    )
    # Stage 2 freezes the new changelog entry before the published state rolls forward.
    if marker and state and versions[:1] == [marker[1]] and state[1] != marker[1]:
        versions.pop(0)
    published = versions[0] if versions else None
    for path, version in {
        STATE: state[1] if state else None,
        LEDGER: ledger[1] if ledger else None,
        "CHANGELOG.md": published,
    }.items():
        if version is None or version != published:
            print(f"[FAIL] {path} formal baseline {version!r}; CHANGELOG.md expects {published!r}")
            return None
    print(f"[PASS] Published version documents agree: {published}")
    return published


def check_links(root, files):
    directories = {str(parent) for path in files for parent in PurePosixPath(path).parents}
    markdown_files = {path for path in files if path.lower().endswith(".md")}
    broken = absolute = vendored = 0

    @cache
    def content(path):
        return list(markdown_lines((root / path).read_text(encoding="utf-8-sig")))

    @cache
    def anchors(path):
        ids, occurrences = set(), Counter()
        for _, line in content(path):
            ids.update(HTML_ANCHOR.findall(line))
            heading = HEADING.match(line)
            if heading:
                title = re.sub(r"\[([^]]+)\]\([^)]*\)", r"\1", heading[1])
                title = unescape(re.sub(r"<[^>]*>", "", title))
                slug = re.sub(r"[^\w\- ]", "", title.strip().lower()).replace(" ", "-")
                number = occurrences[slug]
                ids.add(f"{slug}-{number}" if number else slug)
                occurrences[slug] += 1
        return ids

    for document in sorted(markdown_files):
        source = root / document
        if not source.is_file():
            print(f"[FAIL] Tracked Markdown missing from working tree: {document}")
            broken += 1
            continue
        for number, line in content(document):
            text = INLINE_CODE.sub(" ", line)
            links = list(INLINE_LINK.finditer(text))
            definition = REFERENCE_LINK.match(text)
            if definition:
                links.append(definition)
            for link in links:
                target = link[1].strip("<>")
                location = f"{document}:{number}"
                if EXTERNAL_ABSOLUTE.match(target):
                    print(f"[INFO] {location} external absolute reference: {target}")
                    absolute += 1
                    continue
                if REMOTE.match(target):
                    continue
                path, _, fragment = target.partition("#")
                path = unquote(path.partition("?")[0])
                dest = posixpath.normpath(
                    posixpath.join(posixpath.dirname(document), path)
                ) if path else document
                found = (dest in files or dest in directories) and (root / dest).exists()
                if (
                    found and fragment and dest in markdown_files
                    and not LINE_ANCHOR.fullmatch(fragment)
                ):
                    found = unquote(fragment) in anchors(dest)
                if found:
                    continue
                if document.startswith("references/"):
                    print(f"[WARN] {location} vendored link target absent: {target}")
                    vendored += 1
                else:
                    print(f"[FAIL] {location} broken repository link: {target}")
                    broken += 1
    print(
        f"[INFO] Markdown links: {len(markdown_files)} tracked documents, "
        f"{absolute} external absolute, {vendored} vendored warnings, {broken} broken"
    )
    return broken == 0


def check_architecture(root, version):
    arch = (root / ARCH).read_text(encoding="utf-8")
    baseline = re.search(r"\*\*基线 Commit\*\*[^\n]*?\x60([0-9a-f]{7,40})\x60", arch)
    tag = f"v{version.split('+', 1)[0]}"
    if not baseline:
        print(f"[WARN] {ARCH}: architecture baseline Commit is missing")
        return
    comparison = git(root, "merge-base", "--is-ancestor", f"refs/tags/{tag}", baseline[1])
    if comparison.returncode == 1:
        print(f"[WARN] {ARCH}: baseline {baseline[1]} does not include {tag}")
    elif comparison.returncode:
        print(f"[WARN] {ARCH}: could not compare baseline {baseline[1]} with {tag} in this checkout")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    root = parser.parse_args().root.resolve()
    tracked = git(root, "ls-files", "--cached", "-z")
    if tracked.returncode:
        print("[FAIL] Could not read the Git index")
        return 1
    files = set(filter(None, tracked.stdout.decode("utf-8").split("\0")))
    state = (root / STATE).read_text(encoding="utf-8")
    agent_lines = len((root / "AGENTS.md").read_text(encoding="utf-8").splitlines())
    state_lines = len(state.splitlines())
    total = agent_lines + state_lines
    plan_count = sum(path.startswith("docs/plans/") and path.endswith(".md") for path in files)
    ok = total <= 80 and plan_count <= 2
    print(
        f"[{'PASS' if total <= 80 else 'FAIL'}] L0 doc line budget: "
        f"{agent_lines} + {state_lines} = {total} {'<=' if total <= 80 else '>'} 80"
    )
    print(
        f"[{'PASS' if plan_count <= 2 else 'FAIL'}] Tracked plans: "
        f"{plan_count} {'<=' if plan_count <= 2 else '>'} 2"
    )
    version = check_versions(root, state)
    if version is not None:
        check_architecture(root, version)
    links_ok = check_links(root, files)
    if ok and version and links_ok:
        print("[PASS] Documentation freshness checks")
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
