"""Local task journal. Run at the repository root."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import check_repo_safety as safety


ROOT = Path.cwd().resolve()
TASKS = ROOT / ".ai/tasks"
SECTIONS = ("原始需求", "约束", "范围与非目标", "前置条件", "交付", "验收")
NOTES = ("done", "doing", "todo", "fact", "assumption", "decision", "excluded",
         "change", "test", "risk", "next", "request", "reconcile")
SENSITIVE = re.compile(
    r"(?i)\b(?:authorization|cookie|password|secret|token|api[_-]?key)\s*[:=]\s*\S"
    r"|\bbearer\s+\S+|\bsk-[\w-]{16,}"
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(*args, env=None):
    result = subprocess.run(
        ["git", "--no-optional-locks", *args],
        env=env, capture_output=True,
    )
    require(result.returncode == 0, f"git {args[0]} 失败，请核对仓库、门禁及当前操作")
    return result.stdout.decode("utf-8")


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


EMPTY_INDEX = digest("")


def screen(text):
    require(not SENSITIVE.search(text) and not safety.check_lines("task", [(1, text)]),
            "内容疑似含敏感信息，请先脱敏")


def task_dir(task):
    require(re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", task), "任务 ID 须为小写英文、数字、_ 或 -")
    folder = TASKS / task
    require(folder.resolve() == folder, "任务目录不能经链接重定向")
    return folder


def read_brief(folder):
    path = folder / "brief.md"
    require(path.resolve() == path and path.is_file(), "请先在任务目录创建脱敏的 brief.md")
    text = path.read_text(encoding="utf-8-sig")
    screen(text)
    parts = re.split(r"^## (" + "|".join(SECTIONS) + r")[ \t]*$", text, flags=re.M)
    require(tuple(parts[1::2]) == SECTIONS and all(part.strip() for part in parts[2::2]),
            "brief.md 须依次填写六个二级标题 " + " / ".join(SECTIONS))
    checks = [line.split(maxsplit=1) for line in parts[-1].splitlines() if line.strip()]
    require(all(len(row) == 2 and re.fullmatch(r"A[1-9]\d*", row[0]) for row in checks)
            and len(dict(checks)) == len(checks), "每条验收独占一行，以唯一的 A1、A2 等编号开头")
    return text, dict(checks)


def fingerprint(path):
    target = Path(path)
    if target.is_symlink():
        return digest(os.readlink(target))
    if not target.is_file():
        return "absent" if not target.exists() else "directory"
    checksum = hashlib.sha256()
    with target.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def parse_staged(raw):
    staged = {}
    parts = raw.split("\0")
    for offset in range(0, len(parts) - 1, 2):
        meta = parts[offset]
        path = parts[offset + 1]
        staged[path] = f"{staged[path]}\n{meta}" if path in staged else meta
    return staged


def snapshot():
    branch = git("branch", "--show-current").strip()
    head = git("rev-parse", "HEAD").strip()
    dirty = {}
    for entry in git("status", "--porcelain=v1", "-z", "--no-renames", "-uall").split("\0"):
        if entry:
            path = entry[3:]
            code = dirty[path][0] + entry[:2] if path in dirty else entry[:2]
            dirty[path] = [code, fingerprint(path)]
    raw_index = git("diff", "--raw", "--no-abbrev", "--no-renames", "-z", "--cached", "--")
    return {"branch": branch or "(detached)", "head": head, "dirty": dirty,
            "index": digest(raw_index), "staged": parse_staged(raw_index)}


def changed(before, after):
    return sorted(path for path in before.keys() | after.keys() if before.get(path) != after.get(path))


def append(folder, events, current, kind, **fields):
    previous = events[-1] if events else {}
    before = previous.get("git", {}).get("dirty", {})
    delta = {path: current["dirty"].get(path) for path in changed(before, current["dirty"])}
    before_staged = previous.get("git", {}).get("staged") or {}
    staged_delta = {path: current["staged"].get(path) for path in changed(before_staged, current["staged"])}
    number = len(events) + 1
    event = {"id": f"{folder.name}/{number:05d}", "time": datetime.now(timezone.utc).isoformat(),
             "kind": kind, "parent": previous.get("hash"), **fields,
             "git": {**current, "dirty": delta, "staged": staged_delta}}
    event["checksum"] = digest(json.dumps(event, sort_keys=True))
    data = json.dumps(event, ensure_ascii=False, indent=2) + "\n"
    screen(data)
    temporary = tempfile.NamedTemporaryFile(dir=folder, delete=False)
    try:
        with temporary as stream:
            stream.write(data.encode("utf-8"))
            stream.flush()
            os.fsync(stream.fileno())
        os.link(temporary.name, folder / f"{number:05d}.json")
    finally:
        Path(temporary.name).unlink()
    print(event["id"], kind, current["head"], flush=True)


def read_event(path, *, allow_legacy=False):
    require(path.is_file() and not path.is_symlink(), "事件必须是本地文件")
    data = path.read_text(encoding="utf-8")
    event = json.loads(data)
    require(isinstance(event, dict), "事件格式异常")
    if "checksum" in event or not allow_legacy:
        checksum = event.pop("checksum", None)
        require(checksum == digest(json.dumps(event, sort_keys=True)), "事件链校验失败，请核对该事件")
        event["checksum"] = checksum
    event["hash"] = digest(data)
    return event


def load(folder):
    events = []
    previous = None
    dirty = {}
    staged = None
    files = sorted(folder.glob("*.json"))
    for number, path in enumerate(files, 1):
        require(path.name == f"{number:05d}.json", "事件缺号或路径异常")
        legacy_prefix = number < len(files) and (not events or "checksum" not in events[-1])
        event = read_event(path, allow_legacy=legacy_prefix)
        require(event["id"] == f"{folder.name}/{number:05d}" and event["parent"] == previous,
                "事件链不一致，请核实前一版记录")
        for name, value in event["git"]["dirty"].items():
            if value is None:
                dirty.pop(name)
            else:
                dirty[name] = value
        event["git"]["dirty"] = dirty.copy()
        if "staged" in event["git"]:
            if staged is None:
                staged = {}
            for name, value in event["git"]["staged"].items():
                if value is None:
                    staged.pop(name)
                else:
                    staged[name] = value
            event["git"]["staged"] = staged.copy()
        elif event["git"]["index"] == EMPTY_INDEX:
            staged = {}
            event["git"]["staged"] = {}
        else:
            staged = None
        previous = event["hash"]
        events.append(event)
    require(events and events[0]["kind"] == "init", "缺少初始化记录")
    return events


def scope_paths(paths):
    for path in paths:
        require(path and Path(path).as_posix() == path and not Path(path).is_absolute()
                and ".." not in Path(path).parts and not Path(path).drive
                and ".git" not in path.lower().split("/") and not safety.check_path(path)
                and not Path(path).is_dir(), "范围只接受安全的仓内相对文件路径")
    return sorted(set(paths))


def path_keys(paths):
    return {os.path.normcase(path) for path in paths}


def initialize(args, folder, brief, current):
    require(not list(folder.glob("*.json")), "任务已存在，请 recover")
    append(folder, [], current, "init", brief=digest(brief), scope=scope_paths(args.path),
           phase="启动", test=args.test, next=args.next)


def summarize(events):
    linked = {event["checkpoint"] for event in events if event["kind"] == "commit" and "checkpoint" in event}
    summary = {}
    for event in events:
        if event["kind"] == "pending" and event["id"] not in linked:
            continue
        for key in NOTES:
            if key in event:
                if key in ("decision", "excluded", "request"):
                    summary.setdefault(key, []).append(event[key])
                else:
                    summary[key] = event[key]
    return summary


def pending_commit(pending, current):
    base = pending["git"]["head"]
    tip = current["head"]
    require(current["branch"] == pending["git"]["branch"], "分支已变化，回原工作树核实")
    if base == tip:
        return None
    git("merge-base", "--is-ancestor", base, tip)
    marker = f"Task-Checkpoint: {pending['id']}"
    matches = git("log", "--no-notes", "--format=%H", "--basic-regexp", f"--grep=^{marker}$",
                  f"{base}..{tip}", "--").splitlines()
    if not matches:
        return None
    require(len(matches) == 1, "检查点编号重复，请人工核对提交")
    commit = matches[0]
    require(git("show", "-s", "--format=%P", commit).strip() == base
            and git("rev-parse", f"{commit}^{{tree}}").strip() == pending["tree"]
            and marker in git("show", "-s", "--format=%B", commit).splitlines(),
            "检查点的父提交、文件树或编号不匹配，请人工核对")
    return commit


def link_reconcile_reason(pending, current, commit):
    if commit != current["head"]:
        return "检查点后分支已快进，核对后用 link --reconcile 登记"
    expected = {path: item for path, item in pending["git"]["dirty"].items() if path not in pending["paths"]}
    if expected != current["dirty"]:
        return "提交后工作区又有改动，核对后用 link --reconcile 登记"
    if current["index"] != EMPTY_INDEX:
        return "提交后暂存区又有改动，核对后用 link --reconcile 登记"
    return None


def link(folder, events, current, reconcile=None):
    pending = events[-1]
    commit = pending_commit(pending, current) if pending["kind"] == "pending" else None
    require(commit, "未找到匹配的待登记提交，请核对父提交、文件树、分支及任务编号")
    reason = link_reconcile_reason(pending, current, commit)
    require(not reason or reconcile, reason)
    append(folder, events, current, "commit", checkpoint=pending["id"], checkpoint_head=commit,
           paths=pending["paths"],
           phase=pending["phase"], scope=pending["scope"], test=pending["test"], next=pending["next"],
           **({"reconcile": reconcile} if reconcile else {}))


def commit_tree(tree, message, current):
    with tempfile.TemporaryDirectory() as directory:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(directory) / "index"))
        git("read-tree", tree, env=env)
        require(snapshot() == current, "待提交输入变化，核实后 save --reconcile")
        git("commit", "-m", message, env=env)


def checkpoint(folder, events, current, scope, args, fields):
    paths = scope_paths(args.path)
    tree = git("write-tree").strip()
    staged = sorted(git("diff", "--name-only", "--no-renames", "-z",
                        current["head"], tree, "--").split("\0")[:-1])
    require(staged == paths and set(paths) <= scope, "暂存区必须精确匹配本任务已声明的文件清单")
    require(not path_keys(paths) & path_keys(events[0]["git"]["dirty"]), "不能提交基线已有修改")
    require(all(current["dirty"].get(path, [""])[0] in ("A ", "M ", "D ", "T ") for path in paths),
            "存在部分暂存、冲突或未核实的改动")
    require(current["branch"] not in ("main", "(detached)"), "不在开发分支")
    for marker in ("MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-apply", "rebase-merge"):
        require(not Path(git("rev-parse", "--git-path", marker).strip()).exists(), "请先核实进行中的 Git 操作")
    git("diff", "--cached", "--check")
    require(not safety.scan_staged(ROOT), "暂存安全门禁失败，请运行 check_repo_safety.py --staged 核实")
    require(current == snapshot() and tree == git("write-tree").strip(), "检查中输入变化，请重新核对")
    identifier = f"{folder.name}/{len(events) + 1:05d}"
    message = (f"{args.commit}\n\nTask-Checkpoint: {identifier}\n"
               f"Phase: {args.phase}\nVerification: {args.test}")
    append(folder, events, current, "pending", paths=paths, tree=tree, **fields)
    commit_tree(tree, message, current)
    link(folder, load(folder), snapshot())


def recover(folder, events, current, drift, history):
    initial, latest = events[0], events[-1]
    print((folder / "brief.md").read_text(encoding="utf-8-sig"))
    print("任务", latest["id"], latest["kind"], latest["phase"], latest["time"])
    print("基线", initial["git"]["branch"], initial["git"]["head"])
    print("当前", current["branch"], current["head"])
    print("范围", *latest["scope"])
    initial_dirty = initial["git"]["dirty"]
    baseline = path_keys(initial_dirty)
    print("原有改动", len(initial_dirty), "项，明细见 00001.json")
    for path, (code, _) in current["dirty"].items():
        if path in initial_dirty:
            continue
        if os.path.normcase(path) in baseline:
            print("基线原有", code, path)
        else:
            print("范围内待核" if path in latest["scope"] else "范围外", code, path)
    for key, value in summarize(events).items():
        print(key, value)
    if latest["kind"] == "finish":
        print("验收证据", latest["passed"], "仅记录" if latest["state_only"] else "含版本快照")
    issues = []
    commits = [event for event in events if event["kind"] == "commit"]
    if commits:
        last = commits[-1]
        commit = last.get("checkpoint_head", last["git"]["head"])
        print("最近提交", last["checkpoint"], commit, last["phase"], last["paths"], last["test"])
        try:
            body = git("show", "-s", "--format=%B", commit)
        except ValueError:
            issues.append(f"最近提交 {commit} 无法读取")
        else:
            if f"Task-Checkpoint: {last['checkpoint']}" not in body.splitlines():
                issues.append(f"最近提交 {commit} 检查点标识不匹配")
            try:
                git("merge-base", "--is-ancestor", commit, current["head"])
            except ValueError:
                issues.append(f"最近提交 {commit} 不在当前 HEAD 祖先链")
    else:
        print("仅进度记录，无本任务版本快照")
    if history:
        for event in events:
            print(event["id"], event["time"], event["kind"], event["phase"], event["git"]["head"],
                  {key: event[key] for key in (*NOTES, "passed", "paths", "checkpoint_head") if key in event})
    if latest["kind"] == "pending":
        try:
            commit = pending_commit(latest, current)
        except ValueError as error:
            reason = str(error)
            if reason.startswith("git merge-base "):
                reason = f"基线提交 {latest['git']['head']} 不在当前 HEAD 祖先链"
            print("提交待登记", latest["id"], "不可核实，请保留现场并人工核对：", reason)
            issues.append(reason)
        else:
            if commit:
                reason = link_reconcile_reason(latest, current, commit)
                command = "link --reconcile" if reason else "link"
                print("提交待登记", latest["id"], commit, "匹配，可", command)
            else:
                print("提交待登记", latest["id"], "须人工对账，确认未提交后用 save --reconcile")
        drift.append("pending")
    for message in issues:
        print("校验异常", message)
    details = []
    if drift:
        details.append("记录与实况不一致，请先对账 " + ", ".join(drift))
    details.extend(issues)
    require(not details, "；".join(details))


def update(args, folder, checks, events, current):
    latest = events[-1]
    saved = latest["git"]
    differences = changed(saved["dirty"], current["dirty"])
    drift = [key for key in ("branch", "head", "index") if saved[key] != current[key]] + differences
    if args.command == "recover":
        recover(folder, events, current, drift, args.history)
        return
    require(latest["kind"] != "finish", "任务已归档")
    if args.command == "link":
        link(folder, events, current, args.reconcile)
        return
    scope = set(latest["scope"])
    require(current["branch"] == saved["branch"], "分支已变化，回原工作树核实")
    if args.command == "save":
        if latest["kind"] == "pending":
            require(args.reconcile and not pending_commit(latest, current), "先 link 或核实未提交原因")
        saved_staged = saved.get("staged")
        staged_differences = [] if saved_staged is None else changed(saved_staged, current["staged"])
        unknown_index_drift = saved_staged is None and saved["index"] != current["index"]
        changed_paths = set(differences) | set(staged_differences)
        if (current["head"] != saved["head"] or unknown_index_drift
                or changed_paths - scope
                or path_keys(changed_paths) & path_keys(events[0]["git"]["dirty"])):
            require(args.reconcile, "外部改动需核实归属后 --reconcile 记账")
            git("merge-base", "--is-ancestor", saved["head"], "HEAD")
        extra = set(scope_paths(args.path)) - scope
        require(not path_keys(extra) & path_keys(current["dirty"]), "扩展范围须在改动前声明")
        scope.update(extra)
    else:
        require(not drift and latest["kind"] != "pending", "请先核对变化并 save 或 link")
        require(latest["kind"] not in ("blocked", "paused"), "暂停或阻塞尚未解除，请先 save")
    fields = {key: getattr(args, key) for key in NOTES if getattr(args, key, None)}
    fields.update(phase=args.phase, scope=sorted(scope))
    if args.command == "checkpoint":
        checkpoint(folder, events, current, scope, args, fields)
    elif args.command == "finish":
        passed = [value.split(maxsplit=1) for value in args.passed]
        require(all(len(row) == 2 for row in passed) and len(passed) == len(checks)
                and dict(passed).keys() == checks.keys(), "逐条填写 --pass 'A1 证据'，不得遗漏或重复")
        require(args.state_only or not path_keys(scope) & path_keys(current["dirty"]), "仍有未提交任务改动")
        require(args.state_only or any(event["kind"] == "commit" for event in events),
                "未创建提交时须明确 --state-only")
        require(not args.doing and not args.todo, "未完成事项不能随验收清空")
        fields.update(doing="无", todo="无", passed=dict(passed), state_only=args.state_only)
        append(folder, events, current, "finish", **fields)
    else:
        append(folder, events, current, args.status, **fields)


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    listing = commands.add_parser("list")
    listing.add_argument("--all", action="store_true")
    for name in ("init", "save", "checkpoint", "link", "recover", "finish"):
        command = commands.add_parser(name)
        command.add_argument("task")
        if name == "recover":
            command.add_argument("--history", action="store_true")
        if name == "link":
            command.add_argument("--reconcile")
        if name in ("recover", "link"):
            continue
        if name == "init":
            command.add_argument("--path", action="append", required=True)
            command.add_argument("--test", required=True)
            command.add_argument("--next", required=True)
            continue
        command.add_argument("--phase", required=True)
        for note in NOTES:
            if note in ("request", "reconcile") and name != "save":
                continue
            command.add_argument("--" + note, required=note == "next" or
                                 (name != "save" and note in ("test", "risk", "done")))
        if name == "save":
            command.add_argument("--status", choices=["active", "paused", "blocked"], default="active")
            command.add_argument("--path", action="append", default=[])
        if name == "checkpoint":
            command.add_argument("--path", action="append", required=True)
            command.add_argument("--commit", required=True)
        if name == "finish":
            command.add_argument("--pass", dest="passed", action="append", required=True)
            command.add_argument("--state-only", action="store_true")
    args = parser.parse_args()
    for value in vars(args).values():
        for item in value if isinstance(value, list) else [value]:
            if not isinstance(item, str):
                continue
            require(item.strip() and "\n" not in item and "\r" not in item and len(item) <= 800,
                    "每项须为非空单行摘要，最长 800 字")
            screen(item)
    return args


def list_tasks(include_finished):
    broken = []
    for entry in sorted(TASKS.iterdir()) if TASKS.is_dir() else []:
        if not entry.is_dir():
            continue
        try:
            folder = task_dir(entry.name)
            require((folder / "brief.md").is_file(), "缺少原文")
            files = sorted(folder.glob("*.json"))
            if not files:
                print(folder.name, "未初始化")
                continue
            latest = read_event(files[-1])
            if include_finished or latest["kind"] != "finish":
                print(folder.name, latest["kind"], latest["phase"], latest["git"]["branch"])
        except (ValueError, OSError, KeyError, TypeError):
            broken.append(entry.name)
    require(not broken, "请核实异常任务目录 " + ", ".join(broken))


def main():
    args = parse_args()
    require(Path(git("rev-parse", "--show-toplevel").strip()).resolve() == ROOT, "请在仓库根目录运行")
    require(not os.environ.get("GIT_INDEX_FILE"), "请直接在工作树运行，禁止从其他暂存区启动")
    require(git("check-ignore", "--", ".ai/tasks/").strip()
            and not git("ls-files", "--", ".ai/tasks"), "任务目录必须被忽略且未被跟踪")
    if args.command == "list":
        list_tasks(args.all)
        return
    folder = task_dir(args.task)
    brief, checks = read_brief(folder)
    current = snapshot()
    if args.command == "init":
        initialize(args, folder, brief, current)
        return
    events = load(folder)
    require(digest(brief) == events[0]["brief"], "原始需求或验收已变化，请核实原文并用 --request 追加")
    update(args, folder, checks, events, current)


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8")
    if isinstance(sys.stderr, io.TextIOWrapper):
        sys.stderr.reconfigure(encoding="utf-8")
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        print(f"[FAIL] {error}", file=sys.stderr)
        sys.exit(2)
