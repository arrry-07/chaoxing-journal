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
DEV_STATE = "docs/ai-workflow/DEV_STATE.md"
SKILL_ROUTING = ".agents/rules/skill-routing.md"
VALIDATION = "docs/ai-workflow/VALIDATION.md"
LEDGER = "docs/待处理体验反馈.md"
ARCH = "docs/architecture/ARCHITECTURE.md"
PUBSPEC = "study_assistant-1.1.0/local_app/pubspec.yaml"
SITE_DISPATCH_WORKFLOW = ".github/workflows/site-release-dispatch.yml"
IOS_GENERATED_REGISTRANT_SUFFIXES = (
    "ios/Runner/GeneratedPluginRegistrant.h",
    "ios/Runner/GeneratedPluginRegistrant.m",
)
L0_MAX_LINES = 80
L0_MAX_BYTES = 9000
SKILL_ROUTING_MAX_LINES = 25
SKILL_ROUTING_MAX_BYTES = 3200
DEV_STATE_MAX_ENTRIES = 5
DEV_STATE_MAX_LINES = 55
MAX_TRACKED_PLANS = 2
MAX_TRACKED_HANDOFFS = 1
MAX_REVIEW_VERSIONS = 2
MAX_MINOR_VERSION = 99
VERSION = r"\d+\.\d+\.\d+"
CANONICAL_VERSION = r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)"
IDENTITY = rf"{VERSION}\+\d+"
CANONICAL_IDENTITY = rf"{CANONICAL_VERSION}\+[1-9]\d*"
DATED_DOC_NAME = re.compile(
    rf"^\d{{4}}-\d{{2}}-\d{{2}}-v({CANONICAL_VERSION})-.+(?i:\.md)$"
)
NESTED_VERSION_RE = re.compile(rf"(?:^|[^A-Za-z0-9])v({CANONICAL_VERSION})(?=$|[^0-9])")
FENCE = re.compile(r"^ {0,3}(\x60{3,}|~{3,})(.*)$")
HEADING = re.compile(r"^ {0,3}#{1,6}\s+(.+?)\s*#*\s*$")
H2_HEADING = re.compile(r"^ {0,3}##\s+(.+?)\s*#*\s*$")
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


def is_markdown(path):
    return path.lower().endswith(".md")


def read_required_text(root, rel_path):
    target = root / rel_path
    if not target.is_file():
        print(f"[FAIL] Required document missing from working tree: {rel_path}")
        return None
    return target.read_text(encoding="utf-8")


def normalized_utf8_bytes(text):
    return len(text.replace("\r\n", "\n").encode("utf-8"))


def version_tuple(version_str):
    major, minor, patch = version_str.split(".", 2)
    return int(major), int(minor), int(patch)


def read_formal_release_marker(root):
    pubspec_text = read_required_text(root, PUBSPEC)
    if pubspec_text is None:
        return None, False
    version_match = re.search(
        rf"^version:[ \t]+({CANONICAL_IDENTITY})[ \t]*\r?$", pubspec_text, re.M
    )
    pubspec_ver = version_match[1] if version_match else None
    marks = [
        mark.strip()
        for mark in re.findall(r"^# formal-release:([^\r\n]*)", pubspec_text, re.M)
    ]
    if not marks:
        return None, True
    if pubspec_ver is None or marks != [pubspec_ver]:
        print(
            f"[FAIL] {PUBSPEC}: formal-release marker {marks!r} must match "
            f"pubspec version {pubspec_ver!r}"
        )
        return None, False
    return marks[0], True


def check_versions(root, project_state, formal_marker, pubspec_ok):
    if not pubspec_ok:
        return None, []
    state = re.search(
        rf"^## 当前迭代进度[^\n]*?正式版\s+({IDENTITY})", project_state, re.M,
    )
    ledger_text = read_required_text(root, LEDGER)
    changelog = read_required_text(root, "CHANGELOG.md")
    if ledger_text is None or changelog is None:
        return None, []
    ledger = re.search(rf"^基线\s+\*\*({IDENTITY})\*\*", ledger_text, re.M)
    versions = [
        f"{entry[1]}+{entry[2]}"
        for entry in re.finditer(
            rf"^##\s+v?({VERSION})\s*[（(](\d+)[）)]([^\n]*)", changelog, re.M,
        )
        if not re.match(r"[\s—–\-（(]*(?:未发布|未公开|冻结草稿|unreleased)", entry[3], re.I)
    ]
    # Stage 2 freezes the new changelog entry before the published state rolls forward.
    if formal_marker and state and versions[:1] == [formal_marker] and state[1] != formal_marker:
        versions.pop(0)
    published = versions[0] if versions else None
    recent_formal = [entry.split("+", 1)[0] for entry in versions[:MAX_REVIEW_VERSIONS]]
    for path, version in {
        STATE: state[1] if state else None,
        LEDGER: ledger[1] if ledger else None,
        "CHANGELOG.md": published,
    }.items():
        if version is None or version != published:
            print(f"[FAIL] {path} formal baseline {version!r}; CHANGELOG.md expects {published!r}")
            return None, []
    print(f"[PASS] Published version documents agree: {published}")
    return published, recent_formal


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
    arch_path = root / ARCH
    if not arch_path.is_file():
        print(f"[WARN] {ARCH}: architecture navigation file is missing")
        return
    arch = arch_path.read_text(encoding="utf-8")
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


def check_workflow_docs(root, files, published, recent_formal, formal_marker):
    ok = True
    plans = sorted(
        path for path in files if path.startswith("docs/plans/") and is_markdown(path)
    )
    handoffs = sorted(
        path
        for path in files
        if path.startswith("docs/ai-workflow/handoffs/") and is_markdown(path)
    )
    plans_ok = len(plans) <= MAX_TRACKED_PLANS
    handoffs_ok = len(handoffs) <= MAX_TRACKED_HANDOFFS
    ok &= plans_ok and handoffs_ok
    print(
        f"[{'PASS' if plans_ok else 'FAIL'}] Tracked plans: "
        f"{len(plans)} {'<=' if plans_ok else '>'} {MAX_TRACKED_PLANS}"
    )
    print(
        f"[{'PASS' if handoffs_ok else 'FAIL'}] Tracked handoffs: "
        f"{len(handoffs)} {'<=' if handoffs_ok else '>'} {MAX_TRACKED_HANDOFFS}"
    )

    formal_target = formal_marker.split("+", 1)[0] if formal_marker else None
    published_base = published.split("+", 1)[0] if published else None

    naming_ok = True
    for path in [*plans, *handoffs]:
        name = PurePosixPath(path).name
        match = DATED_DOC_NAME.fullmatch(name)
        if not match:
            print(
                f"[FAIL] {path}: filename must match YYYY-MM-DD-vX.Y.Z-<topic>.md "
                "(no leading zeros)"
            )
            naming_ok = False
            continue
        doc_ver = match[1]
        _, minor, patch = version_tuple(doc_ver)
        if minor > MAX_MINOR_VERSION:
            print(
                f"[FAIL] {path}: minor version Y in v{doc_ver} exceeds {MAX_MINOR_VERSION}"
            )
            naming_ok = False
            continue
        if patch == 0:
            allowed_formal = formal_target == doc_ver or (
                published_base is not None
                and version_tuple(doc_ver) <= version_tuple(published_base)
            )
            if not allowed_formal:
                print(
                    f"[FAIL] {path}: dev workflow doc must not pre-claim unreleased "
                    f"formal version v{doc_ver} (use Z > 0 until Stage 2 freeze)"
                )
                naming_ok = False
    if plans or handoffs:
        print(f"[{'PASS' if naming_ok else 'FAIL'}] Active plan/handoff naming & dev version policy")
    ok &= naming_ok

    all_reviews = sorted(
        path for path in files if path.startswith("docs/reviews/") and is_markdown(path)
    )
    if all_reviews:
        allowed_review_versions = set(recent_formal)
        if formal_target:
            allowed_review_versions.add(formal_target)
        review_versions = set()
        reviews_valid = True
        for path in all_reviews:
            parts = PurePosixPath(path).parts
            name = parts[-1]
            dated_match = DATED_DOC_NAME.fullmatch(name)
            if len(parts) == 3:
                if not dated_match:
                    print(
                        f"[FAIL] {path}: review filename must match "
                        "YYYY-MM-DD-vX.Y.Z-<topic>.md (no leading zeros)"
                    )
                    reviews_valid = False
                    continue
                doc_versions = [dated_match[1]]
            else:
                doc_versions = list(dict.fromkeys(NESTED_VERSION_RE.findall(name)))
            for doc_ver in doc_versions:
                if version_tuple(doc_ver)[1] > MAX_MINOR_VERSION:
                    print(
                        f"[FAIL] {path}: minor version Y in v{doc_ver} exceeds {MAX_MINOR_VERSION}"
                    )
                    reviews_valid = False
                    continue
                review_versions.add(doc_ver)
                if allowed_review_versions and doc_ver not in allowed_review_versions:
                    print(
                        f"[FAIL] {path}: review version v{doc_ver} is outside recent formal "
                        f"versions ({', '.join(sorted(allowed_review_versions))})"
                    )
                    reviews_valid = False
        published_review_versions = (
            review_versions - {formal_target} if formal_target else review_versions
        )
        reviews_ok = reviews_valid and len(published_review_versions) <= MAX_REVIEW_VERSIONS
        ok &= reviews_ok
        print(
            f"[{'PASS' if reviews_ok else 'FAIL'}] Active docs/reviews/ formal versions: "
            f"{len(published_review_versions)} "
            f"{'<=' if len(published_review_versions) <= MAX_REVIEW_VERSIONS else '>'} "
            f"{MAX_REVIEW_VERSIONS} ({', '.join(sorted(review_versions)) or 'none'})"
        )
    return ok


def check_dev_state(root, files):
    if DEV_STATE not in files:
        return True
    dev_path = root / DEV_STATE
    if not dev_path.is_file():
        print(f"[FAIL] Tracked dev state missing from working tree: {DEV_STATE}")
        return False
    text = dev_path.read_text(encoding="utf-8")
    lines = len(text.splitlines())
    entries = 0
    for _, line in markdown_lines(text):
        heading = H2_HEADING.match(line)
        if not heading:
            continue
        if heading[1].strip() == "工作流成效观察":
            continue
        entries += 1
    entries_ok = entries <= DEV_STATE_MAX_ENTRIES
    lines_ok = lines <= DEV_STATE_MAX_LINES
    ok = entries_ok and lines_ok
    print(
        f"[{'PASS' if ok else 'FAIL'}] DEV_STATE budget: "
        f"{entries}/{DEV_STATE_MAX_ENTRIES} entries, {lines}/{DEV_STATE_MAX_LINES} lines"
    )
    return ok


def check_skill_routing_budget(root, files):
    if SKILL_ROUTING not in files:
        return True
    routing_path = root / SKILL_ROUTING
    if not routing_path.is_file():
        print(f"[FAIL] Tracked skill routing missing from working tree: {SKILL_ROUTING}")
        return False
    text = routing_path.read_text(encoding="utf-8")
    lines = len(text.splitlines())
    size_bytes = normalized_utf8_bytes(text)
    ok = lines <= SKILL_ROUTING_MAX_LINES and size_bytes <= SKILL_ROUTING_MAX_BYTES
    print(
        f"[{'PASS' if ok else 'FAIL'}] Skill routing budget: "
        f"{lines}/{SKILL_ROUTING_MAX_LINES} lines, {size_bytes}/{SKILL_ROUTING_MAX_BYTES} bytes"
    )
    return ok


def check_agent_skills(root, files):
    tracked_skills = []
    for path in sorted(files):
        parts = PurePosixPath(path).parts
        if (
            len(parts) == 4
            and parts[0] in {".agents", ".claude"}
            and parts[1] == "skills"
            and parts[3].lower() == "skill.md"
        ):
            tracked_skills.append((path, parts[2]))
        elif (
            len(parts) == 3
            and parts[0] in {".agents", ".claude"}
            and parts[1] == "agents"
            and is_markdown(path)
        ):
            tracked_skills.append((path, PurePosixPath(path).stem))

    ok = True
    if tracked_skills:
        corpus_lines = []
        for ref_path in ("AGENTS.md", SKILL_ROUTING, VALIDATION):
            if ref_path in files and (root / ref_path).is_file():
                ref_text = (root / ref_path).read_text(encoding="utf-8")
                corpus_lines.extend(line for _, line in markdown_lines(ref_text))
        corpus = "\n".join(corpus_lines)
        orphans = []
        for path, name in tracked_skills:
            pattern = rf"(?<![A-Za-z0-9_-]){re.escape(name)}(?![A-Za-z0-9_-])"
            if not re.search(pattern, corpus):
                orphans.append(path)
                print(
                    f"[FAIL] Unreferenced tracked agent/skill: {path} "
                    "(not mentioned in AGENTS.md, skill-routing.md, or VALIDATION.md)"
                )
        ok = not orphans
        print(
            f"[{'PASS' if ok else 'FAIL'}] Tracked local skills/agents: "
            f"{len(tracked_skills)} checked, {len(orphans)} unreferenced"
        )

    tracked_lower = {path.lower() for path in files}
    for base in (".agents/skills", ".claude/skills"):
        base_dir = root / base
        if not base_dir.is_dir():
            continue
        for child in sorted(base_dir.iterdir()):
            if not child.is_dir():
                continue
            for entry in sorted(child.iterdir()):
                if entry.is_file() and entry.name.lower() == "skill.md":
                    rel = f"{base}/{child.name}/{entry.name}"
                    if rel.lower() not in tracked_lower:
                        print(
                            f"[WARN] Untracked/ignored skill still discoverable by host: {rel}"
                        )
    for base in (".agents/agents", ".claude/agents"):
        base_dir = root / base
        if not base_dir.is_dir():
            continue
        for entry in sorted(base_dir.iterdir()):
            if entry.is_file() and is_markdown(entry.name):
                rel = f"{base}/{entry.name}"
                if rel.lower() not in tracked_lower:
                    print(
                        f"[WARN] Untracked/ignored agent still discoverable by host: {rel}"
                    )
    return ok


def find_unintended_ios_registrant_changes(changed_paths):
    normalized = sorted({p.replace("\\", "/") for p in changed_paths if p})
    registrant_hits = [
        p for p in normalized if p.endswith(IOS_GENERATED_REGISTRANT_SUFFIXES)
    ]
    if not registrant_hits:
        return []
    legitimate_ios_or_dep = any(
        p.endswith(("pubspec.yaml", "pubspec.lock", "Podfile", "Podfile.lock"))
        or (
            "/ios/" in f"/{p}"
            and not p.endswith(IOS_GENERATED_REGISTRANT_SUFFIXES)
        )
        for p in normalized
    )
    return [] if legitimate_ios_or_dep else registrant_hits


def check_unintended_ios_registrant(root):
    changed = set()
    for args in (
        ("diff", "--name-only", "-z", "HEAD"),
        ("diff", "--cached", "--name-only", "-z"),
        ("ls-files", "--others", "--exclude-standard", "-z"),
    ):
        proc = git(root, "-c", "core.quotePath=false", *args)
        if proc.returncode == 0 and proc.stdout:
            changed.update(
                part.decode("utf-8", errors="replace")
                for part in proc.stdout.split(b"\x00")
                if part
            )
    unintended = find_unintended_ios_registrant_changes(changed)
    if unintended:
        print(
            "[FAIL] Unintended ios/Runner/GeneratedPluginRegistrant change(s) detected "
            f"without pubspec/iOS changes: {', '.join(unintended)} "
            "(revert `flutter pub get` side effect)"
        )
        return False
    print("[PASS] No unintended iOS GeneratedPluginRegistrant changes")
    return True


def check_site_release_dispatch_contract(root, files):
    if SITE_DISPATCH_WORKFLOW not in files:
        return True
    wf_path = root / SITE_DISPATCH_WORKFLOW
    if not wf_path.is_file():
        print(f"[FAIL] Tracked workflow missing from working tree: {SITE_DISPATCH_WORKFLOW}")
        return False
    text = wf_path.read_text(encoding="utf-8")
    has_expected = '"event_type": "app-release-published"' in text
    has_legacy = "chaoxing-release-published" in text
    if not has_expected or has_legacy:
        print(
            f"[FAIL] {SITE_DISPATCH_WORKFLOW}: event_type must be "
            '"app-release-published" (never "chaoxing-release-published")'
        )
        return False
    print("[PASS] Site release dispatch event_type contract (app-release-published)")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    root = parser.parse_args().root.resolve()
    tracked = git(root, "ls-files", "--cached", "-z")
    if tracked.returncode:
        print("[FAIL] Could not read the Git index")
        return 1
    files = set(filter(None, tracked.stdout.decode("utf-8").split("\0")))
    agents_text = read_required_text(root, "AGENTS.md")
    state = read_required_text(root, STATE)
    if agents_text is None or state is None:
        return 1
    agent_lines = len(agents_text.splitlines())
    state_lines = len(state.splitlines())
    total_lines = agent_lines + state_lines
    agent_bytes = normalized_utf8_bytes(agents_text)
    state_bytes = normalized_utf8_bytes(state)
    total_bytes = agent_bytes + state_bytes
    l0_lines_ok = total_lines <= L0_MAX_LINES
    l0_bytes_ok = total_bytes <= L0_MAX_BYTES
    print(
        f"[{'PASS' if l0_lines_ok else 'FAIL'}] L0 doc line budget: "
        f"{agent_lines} + {state_lines} = {total_lines} "
        f"{'<=' if l0_lines_ok else '>'} {L0_MAX_LINES}"
    )
    print(
        f"[{'PASS' if l0_bytes_ok else 'FAIL'}] L0 doc byte budget: "
        f"{agent_bytes} + {state_bytes} = {total_bytes} "
        f"{'<=' if l0_bytes_ok else '>'} {L0_MAX_BYTES}"
    )
    formal_marker, pubspec_ok = read_formal_release_marker(root)
    version, recent_formal = check_versions(root, state, formal_marker, pubspec_ok)
    workflow_ok = check_workflow_docs(root, files, version, recent_formal, formal_marker)
    dev_state_ok = check_dev_state(root, files)
    routing_ok = check_skill_routing_budget(root, files)
    skills_ok = check_agent_skills(root, files)
    ios_registrant_ok = check_unintended_ios_registrant(root)
    site_dispatch_ok = check_site_release_dispatch_contract(root, files)
    if version is not None:
        check_architecture(root, version)
    links_ok = check_links(root, files)
    if (
        l0_lines_ok
        and l0_bytes_ok
        and pubspec_ok
        and version
        and workflow_ok
        and dev_state_ok
        and routing_ok
        and skills_ok
        and ios_registrant_ok
        and site_dispatch_ok
        and links_ok
    ):
        print("[PASS] Documentation freshness checks")
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
