from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


TOOL = Path(__file__).with_name("task_state.py").resolve()
BRIEF = """## 原始需求
在新进程接续，保留原文和全部约束。
## 约束
仅本地，保留用户修改。
## 范围与非目标
只改笔记，不动用户文件。
## 前置条件
已有 Git 仓库。
## 交付
笔记和证据。
## 验收
A1 首段有依据
A2 末段可接续
"""
STAGE = ("--phase", "第一阶段", "--done", "笔记落地", "--risk", "未做设备验收",
         "--test", "读取笔记通过", "--next", "按 A2 复核第二段")


class TaskStateTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        self.env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
        self.git("init", "-b", "dev")
        self.git("config", "user.name", "Task Test")
        self.git("config", "user.email", "test@example.invalid")
        self.write(".gitignore", "/.ai/\n")
        self.write("existing", "original")
        self.write("notes", "base")
        self.git("add", "--", ".gitignore", "existing", "notes")
        self.git("commit", "-m", "base")
        self.base = self.git("rev-parse", "HEAD")
        self.write("existing", "user edits")
        self.write("用户 文件.md", "keep")
        self.brief = ".ai/tasks/probe/brief.md"
        self.write(self.brief, BRIEF)

    def write(self, name, text):
        target = self.root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")

    def run_command(self, *args, success=True):
        result = subprocess.run(args, cwd=self.root, env=self.env, capture_output=True,
                                encoding="utf-8", errors="replace")
        self.assertEqual(result.returncode, 0 if success else 2, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def git(self, *args):
        return self.run_command("git", *args).strip()

    def tool(self, *args, success=True):
        return self.run_command(sys.executable, "-X", "utf8", str(TOOL), *args, success=success)

    def start(self, *extra, success=True):
        return self.tool("init", "probe", "--path", "notes", "--test", "基线通过", "--next",
                         "核实已有修改", *extra, success=success)

    def save(self, *extra, success=True):
        return self.tool("save", "probe", "--phase", "调查", "--next", "写入笔记",
                         *extra, success=success)

    def checkpoint(self, *extra, success=True):
        return self.tool("checkpoint", "probe", *STAGE, "--path", "notes", "--commit",
                         "docs: record the evidence", *extra, success=success)

    def test_fresh_process_recovers_and_closes_only_after_all_checks(self):
        self.start()
        self.save("--done", "基线已存", "--doing", "核对调用方", "--todo", "补完 A2",
                  "--fact", "notes 第一行是 base", "--assumption", "后续可能有冲突",
                  "--decision", "只写 notes，便于核对", "--excluded", "不覆盖 existing，已有修改",
                  "--test", "第一次验证失败", "--status", "paused")
        self.assertIn("probe paused", self.tool("list"))
        recovered = self.tool("recover", "probe")
        for item in (BRIEF, "基线已存", "核对调用方", "补完 A2", "写入笔记", "不覆盖 existing",
                     "notes 第一行", "第一次验证失败", "可能有冲突", "只写 notes", self.base):
            self.assertIn(item, recovered)
        self.write("notes", "passed")
        self.git("add", "--", "notes")
        self.save("--change", "笔记补入依据")
        self.checkpoint()
        commit = self.git("rev-parse", "HEAD")
        self.assertNotEqual(commit, self.base)
        self.assertEqual(self.git("diff", "--name-only", self.base, commit), "notes")
        message = self.git("show", "-s", "--format=%B")
        for item in ("Task-Checkpoint: probe/00004", "第一阶段", "读取笔记通过"):
            self.assertIn(item, message)
        view = self.tool("recover", "probe", "--history")
        for item in (commit, "probe/00004", "不覆盖 existing", "按 A2 复核第二段", "第一次验证失败"):
            self.assertIn(item, view)
        self.assertEqual((self.root / "existing").read_text(), "user edits")
        self.assertEqual((self.root / "用户 文件.md").read_text(), "keep")
        finish = ("finish", "probe", *STAGE, "--pass", "A1 笔记首段核对通过")
        self.assertIn("逐条", self.tool(*finish, success=False))
        self.tool(*finish, "--pass", "A2 新进程回读通过")
        self.assertNotIn("probe", self.tool("list"))
        self.assertIn("probe finish", self.tool("list", "--all"))
        self.assertIn("新进程回读通过", self.tool("recover", "probe"))
        self.assertIn("已归档", self.save(success=False))

    def test_detects_same_status_content_and_index_drift(self):
        self.start()
        self.write("notes", "first")
        self.git("add", "--", "notes")
        self.write("notes", "second")
        self.save()
        self.write("notes", "third")
        self.assertIn("notes", self.tool("recover", "probe", success=False))
        self.save()
        self.assertIn("部分暂存", self.checkpoint(success=False))
        self.write("notes", "fourth")
        self.git("add", "--", "notes")
        self.write("notes", "third")
        self.assertIn("index", self.tool("recover", "probe", success=False))
        self.assertIn("先核对", self.checkpoint(success=False))
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))

    def test_protects_preexisting_untracked_staged_and_unrelated_files(self):
        self.git("add", "--", "existing")
        self.start("--path", "existing", "--path", "用户 文件.md")
        self.write("notes", "new")
        self.git("add", "--", "notes", "用户 文件.md")
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "用户变化仍须保留")
        tree = self.git("write-tree")
        self.assertIn("精确匹配", self.checkpoint(success=False))
        self.assertIn("基线已有", self.checkpoint("--path", "existing", "--path", "用户 文件.md", success=False))
        self.assertEqual(tree, self.git("write-tree"))
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))

    def interrupt_checkpoint(self, before_commit=False):
        self.start()
        self.write("notes", "current")
        self.git("add", "--", "notes")
        self.save()
        stop_at = "commit_tree" if before_commit else "link"
        code = ("import sys; sys.path.insert(0, sys.argv.pop(1)); import task_state; "
                f"task_state.{stop_at} = lambda *args: sys.exit(2); task_state.main()")
        self.run_command(sys.executable, "-X", "utf8", "-c", code, str(TOOL.parent),
                         "checkpoint", "probe", *STAGE, "--path", "notes", "--commit",
                         "docs: first stage", success=False)

    def test_interruption_after_real_commit_before_link_can_resume(self):
        self.interrupt_checkpoint()
        commit = self.git("rev-parse", "HEAD")
        self.assertNotEqual(commit, self.base)
        self.assertIn("可 link", self.tool("recover", "probe", success=False))
        self.write("notes", "next change")
        self.assertIn("核对后", self.tool("link", "probe", success=False))
        self.tool("link", "probe", "--reconcile", "已确认笔记续写尚未提交")
        self.assertIn(commit, self.tool("recover", "probe"))
        self.assertEqual((self.root / "notes").read_text(), "next change")
        self.assertEqual(commit, self.git("rev-parse", "HEAD"))
        self.assertIn("未找到", self.tool("link", "probe", success=False))

    def test_no_commit_and_task_isolation(self):
        self.start()
        self.write(".ai/tasks/other/brief.md", BRIEF.replace("笔记", "计划"))
        self.tool("init", "other", "--path", "plan", "--test", "未测", "--next", "核实计划")
        self.save("--decision", "保留本任务决定")
        self.assertNotIn("保留本任务决定", self.tool("recover", "other"))
        self.assertIn("已存在", self.start(success=False))
        self.assertIn("任务 ID", self.tool("recover", "../probe", success=False))
        self.tool("finish", "probe", *STAGE, "--pass", "A1 已查", "--pass", "A2 已查", "--state-only")
        self.assertIn("仅进度记录", self.tool("recover", "probe"))
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))
        self.assertIn("other", self.tool("list"))

    def test_rejects_unsafe_scope_sensitive_input_and_changed_requirements(self):
        for path in ("../outside", ".ai/tasks/probe/brief.md", "docs/feedback/report.md", "scripts/demo-video/a"):
            self.assertIn("相对文件", self.start("--path", path, success=False))
        self.write(self.brief, BRIEF.replace("## 约束", "## 缺失"))
        self.assertIn("六个", self.start(success=False))
        self.write(self.brief, BRIEF)
        self.start()
        self.assertIn("脱敏", self.save("--fact", "token=" + "example", success=False))
        self.write(self.brief, BRIEF.replace("A2 末段可接续", ""))
        self.assertIn("原始需求", self.tool("recover", "probe", success=False))
        self.write(self.brief, BRIEF)
        self.save("--request", "用户补充说明，保持两项验收")
        baseline = self.root / ".ai/tasks/probe/00001.json"
        event = json.loads(baseline.read_text(encoding="utf-8"))
        event["phase"] = "changed"
        self.write(baseline, json.dumps(event))
        self.assertIn("事件链", self.tool("recover", "probe", success=False))

    def test_drift_reconciliation_and_failed_gate_do_not_modify_git(self):
        self.start()
        self.write("unrelated", "user")
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "新增 unrelated 经核对归用户")
        self.write("notes", "gh" + "p_" + "a" * 24)
        self.git("add", "--", "notes")
        self.save()
        index = self.git("write-tree")
        self.assertIn("安全门禁", self.checkpoint(success=False))
        self.assertEqual(index, self.git("write-tree"))
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))

    def test_interrupted_before_commit_can_retry_after_reconciliation(self):
        self.interrupt_checkpoint(before_commit=True)
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))
        self.assertIn("须人工对账", self.tool("recover", "probe", success=False))
        self.assertIn("先 link", self.save(success=False))
        self.save("--reconcile", "提交前中断，核实 HEAD 和已审暂存区未变")
        self.checkpoint()
        self.assertEqual(self.git("rev-parse", "HEAD^"), self.base)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "")

    def test_link_after_fast_forward_keeps_checkpoint_separate_from_tip(self):
        self.interrupt_checkpoint()
        checkpoint = self.git("rev-parse", "HEAD")
        self.write("notes", "another change")
        self.git("commit", "-m", "later work", "--", "notes")
        self.git("commit", "--allow-empty", "-m", "other task")
        tip = self.git("rev-parse", "HEAD")
        self.git("add", "--", "existing")
        index = self.git("write-tree")
        self.assertIn(checkpoint, self.tool("recover", "probe", success=False))
        self.assertIn("--reconcile", self.tool("link", "probe", success=False))
        self.assertIn("link", self.save("--reconcile", "不能跳过待登记提交", success=False))
        self.tool("link", "probe", "--reconcile", "已检查后续两笔提交与现有暂存")
        recovered = self.tool("recover", "probe", "--history")
        self.assertIn(f"最近提交 probe/00003 {checkpoint}", recovered)
        self.assertIn(f"当前 dev {tip}", recovered)
        self.save("--done", "可继续")
        self.assertIn(checkpoint, self.tool("recover", "probe"))
        self.assertEqual(self.git("rev-parse", "HEAD"), tip)
        self.assertEqual(self.git("write-tree"), index)
        self.assertEqual((self.root / "notes").read_text(), "another change")

    def test_fixed_grep_config_cannot_hide_or_partially_match_a_checkpoint(self):
        self.git("config", "grep.patternType", "fixed")
        self.interrupt_checkpoint()
        checkpoint = self.git("rev-parse", "HEAD")
        self.git("commit", "--allow-empty", "-m", "other", "-m", "Task-Checkpoint: probe/000030")
        tip = self.git("rev-parse", "HEAD")
        self.assertIn(f"提交待登记 probe/00003 {checkpoint}", self.tool("recover", "probe", success=False))
        self.assertIn("先 link", self.save("--reconcile", "不应跳过实际提交", success=False))
        self.tool("link", "probe", "--reconcile", "已核对后续相似编号")
        self.assertIn(f"最近提交 probe/00003 {checkpoint}", self.tool("recover", "probe"))
        self.assertEqual(self.git("rev-parse", "HEAD"), tip)
        self.assertEqual(self.git("config", "--get", "grep.patternType"), "fixed")

    def test_fast_forward_without_checkpoint_allows_explicit_retry(self):
        self.interrupt_checkpoint(before_commit=True)
        self.write("independent", "other")
        self.git("add", "--", "independent")
        self.git("commit", "-m", "unrelated change", "--", "independent")
        tip = self.git("rev-parse", "HEAD")
        index = self.git("write-tree")
        self.assertIn("未找到", self.tool("link", "probe", "--reconcile", "核实外部提交", success=False))
        self.assertIn("先 link", self.save(success=False))
        self.save("--reconcile", "外部提交只含 independent，原暂存未提交")
        self.assertIn("仅进度记录", self.tool("recover", "probe"))
        self.assertEqual(index, self.git("write-tree"))
        self.checkpoint()
        self.assertEqual(tip, self.git("rev-parse", "HEAD^"))
        self.assertEqual("notes", self.git("diff", "--name-only", tip, "HEAD"))

    def test_pending_mismatched_tree_cannot_be_linked_or_silently_abandoned(self):
        self.interrupt_checkpoint(before_commit=True)
        self.write("notes", "different")
        self.git("add", "--", "notes")
        self.git("commit", "-m", "other", "-m", "Task-Checkpoint: probe/00003")
        self.git("commit", "--allow-empty", "-m", "later")
        for action in ("link", "save"):
            extra = ("--phase", "核对", "--next", "保留现场") if action == "save" else ()
            result = self.tool(action, "probe", "--reconcile", "核对版本", *extra, success=False)
            self.assertIn("文件树", result)
        self.assertFalse((self.root / ".ai/tasks/probe/00004.json").exists())

    def test_pending_different_marker_and_wrong_parent_do_not_match(self):
        self.interrupt_checkpoint(before_commit=True)
        self.git("commit", "-m", "other", "-m", "Task-Checkpoint: probe/000030")
        self.assertIn("未找到", self.tool("link", "probe", "--reconcile", "编号不符", success=False))
        self.git("commit", "--allow-empty", "-m", "other", "-m", "Task-Checkpoint: probe/00003")
        self.assertIn("父提交", self.tool("link", "probe", "--reconcile", "父提交不符", success=False))

    def test_duplicate_checkpoint_marker_prevents_both_recovery_paths(self):
        self.interrupt_checkpoint()
        self.git("commit", "--allow-empty", "-m", "duplicate", "-m", "Task-Checkpoint: probe/00003")
        self.assertIn("编号重复", self.tool("link", "probe", "--reconcile", "有歧义", success=False))
        self.assertIn("编号重复", self.save("--reconcile", "有歧义", success=False))
        self.assertFalse((self.root / ".ai/tasks/probe/00004.json").exists())

    def test_pending_cannot_follow_a_different_branch_or_unrelated_history(self):
        self.interrupt_checkpoint()
        self.git("branch", "-m", "elsewhere")
        self.tool("link", "probe", "--reconcile", "换分支", success=False)
        self.save("--reconcile", "换分支", success=False)
        root_commit = self.git("commit-tree", self.git("write-tree"), "-m", "different root")
        self.git("switch", "-c", "dev", root_commit)
        self.tool("link", "probe", "--reconcile", "非快进", success=False)
        self.save("--reconcile", "非快进", success=False)
        self.assertFalse((self.root / ".ai/tasks/probe/00004.json").exists())

    def test_pending_commit_uses_frozen_input_and_preserves_later_edits(self):
        self.start()
        self.write("notes", "verified")
        self.git("add", "--", "notes")
        self.save()
        code = (
            "import sys; sys.path.insert(0, sys.argv.pop(1)); import task_state as tool\n"
            "original = tool.git\n"
            "def concurrent_edit(*args, **kwargs):\n"
            "    if args[0] == 'commit':\n"
            "        tool.Path('notes').write_text('later')\n"
            "        tool.Path('unrelated').write_text('user')\n"
            "        original('add', '--', 'unrelated')\n"
            "    return original(*args, **kwargs)\n"
            "tool.git = concurrent_edit\n"
            "try: tool.main()\n"
            "except ValueError as error: print(error); sys.exit(2)\n"
        )
        result = self.run_command(sys.executable, "-X", "utf8", "-c", code, str(TOOL.parent),
                                  "checkpoint", "probe", *STAGE, "--path", "notes", "--commit",
                                  "docs: approved tree", success=False)
        self.assertIn("提交后工作区又有改动", result)
        self.assertEqual(self.git("show", "HEAD:notes"), "verified")
        self.assertEqual(self.git("diff", "--name-only", self.base, "HEAD"), "notes")
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "unrelated")
        self.assertEqual((self.root / "notes").read_text(), "later")

    def test_conflicting_writers_and_branch_drift(self):
        self.start()
        self.save("--fact", "已落盘的操作")
        code = (
            "import sys; sys.path.insert(0, sys.argv.pop(1)); import task_state as tool\n"
            "folder = tool.task_dir('probe')\n"
            "try: tool.append(folder, tool.load(folder)[:1], tool.snapshot(), 'active', phase='旧写入')\n"
            "except FileExistsError: sys.exit(2)\n"
        )
        self.run_command(sys.executable, "-X", "utf8", "-c", code, str(TOOL.parent), success=False)
        self.assertIn("已落盘的操作", self.tool("recover", "probe"))
        self.git("branch", "-m", "other")
        self.assertIn("branch", self.tool("recover", "probe", success=False))
        self.assertIn("分支已变化", self.save(success=False))

    def test_recreated_path_cannot_hide_a_staged_deletion(self):
        self.start()
        self.write("notes", "task change")
        self.git("add", "--", "notes")
        self.git("rm", "--cached", "-f", "--", "existing")
        self.save("--reconcile", "用户另行暂存删除，保留其工作区文件")
        tree = self.git("write-tree")
        self.assertIn("精确匹配", self.checkpoint(success=False))
        self.assertEqual(tree, self.git("write-tree"))
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))
        self.assertEqual((self.root / "existing").read_text(), "user edits")

    def test_list_reports_corruption_without_hiding_other_tasks(self):
        self.start()
        self.write(".ai/tasks/broken/brief.md", BRIEF)
        self.write(".ai/tasks/broken/00001.json", "{")
        self.env["PYTHONIOENCODING"] = "ascii"
        result = self.tool("list", success=False)
        self.assertIn("probe init 启动 dev", result)
        self.assertIn("broken", result)

    def test_changed_last_record_and_changed_branch_head_are_detected(self):
        self.start()
        self.git("commit", "--allow-empty", "-m", "other task")
        self.assertIn("head", self.tool("recover", "probe", success=False))
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "核实另一任务快进，无内容变更")
        path = self.root / ".ai/tasks/probe/00002.json"
        self.write(path, path.read_text(encoding="utf-8").replace("写入笔记", "错误指令"))
        self.assertIn("校验失败", self.tool("recover", "probe", success=False))

    def test_missing_or_null_tip_checksum_blocks_read_write_and_list(self):
        self.start()
        self.save()
        path = self.root / ".ai/tasks/probe/00002.json"
        event = json.loads(path.read_text(encoding="utf-8"))
        event.pop("checksum")
        for invalid in (event, dict(event, checksum=None), dict(event, checksum="")):
            with self.subTest(checksum=invalid.get("checksum", "missing")):
                self.write(path, json.dumps(invalid))
                self.assertIn("校验失败", self.tool("recover", "probe", success=False))
                self.assertIn("校验失败", self.save(success=False))
                self.assertIn("probe", self.tool("list", success=False))
        self.assertFalse((self.root / ".ai/tasks/probe/00003.json").exists())

    def test_legacy_prefix_requires_a_valid_successor_hash(self):
        self.start()
        self.save()
        first = self.root / ".ai/tasks/probe/00001.json"
        last = first.with_name("00002.json")
        original = json.loads(first.read_text(encoding="utf-8"))
        original.pop("checksum")
        legacy = json.dumps(original)
        self.write(first, legacy)
        latest = json.loads(last.read_text(encoding="utf-8"))
        latest.pop("checksum")
        latest["parent"] = hashlib.sha256(legacy.encode()).hexdigest()
        latest["checksum"] = hashlib.sha256(json.dumps(latest, sort_keys=True).encode()).hexdigest()
        self.write(last, json.dumps(latest))
        self.assertIn("写入笔记", self.tool("recover", "probe"))
        self.write(first, legacy + " ")
        self.assertIn("事件链", self.tool("recover", "probe", success=False))

    def test_scope_expansion_checks_native_case_before_adding_dirty_files(self):
        self.start()
        self.write("Extra.md", "untracked")
        self.save("--reconcile", "其他任务创建 Extra.md")
        self.assertIn("改动前声明", self.save("--path", "Extra.md", success=False))
        if os.name == "nt":
            self.assertIn("改动前声明", self.save("--path", "extra.MD", success=False))
            self.assertNotIn("extra.MD", self.tool("recover", "probe"))
        else:
            self.save("--path", "extra.MD")
            self.assertIn("extra.MD", self.tool("recover", "probe"))

    def test_baseline_case_rename_requires_reconciliation_again_after_edit(self):
        self.write("Draft.md", "original")
        self.start("--path", "draft.md")
        original = self.root / "Draft.md"
        original.rename(self.root / "intermediate").rename(self.root / "draft.md")
        self.assertIn("?? draft.md", self.git("status", "--porcelain").splitlines())
        self.save("--reconcile", "已确认基线文件仅改名")
        self.save("--fact", "没有新改动时无需重复确认")
        self.write("draft.md", "later edit")
        if os.name == "nt":
            self.assertIn("外部改动", self.save(success=False))
            self.assertFalse((self.root / ".ai/tasks/probe/00004.json").exists())
            self.save("--reconcile", "已重新核实原有文件的内容改动")
        else:
            self.save()
        self.assertEqual((self.root / "draft.md").read_text(), "later edit")
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "")

    def test_finish_checks_native_case_but_commit_requires_exact_git_paths(self):
        self.start("--path", "Extra.md")
        self.write("notes", "task")
        self.git("add", "--", "notes")
        self.save()
        self.checkpoint()
        self.write("extra.MD", "later")
        self.git("add", "--", "extra.MD")
        self.save("--reconcile", "核实新增路径")
        result = self.tool("checkpoint", "probe", *STAGE, "--path", "Extra.md",
                           "--commit", "docs: verify spelling", success=False)
        self.assertIn("精确匹配", result)
        finish = ("finish", "probe", *STAGE, "--pass", "A1 已查", "--pass", "A2 已查")
        if os.name == "nt":
            self.assertIn("未提交", self.tool(*finish, success=False))
        else:
            self.tool(*finish)

    def strip_staged_field(self, task, filename):
        path = self.root / ".ai/tasks" / task / filename
        event = json.loads(path.read_text(encoding="utf-8"))
        event["git"].pop("staged", None)
        event.pop("checksum", None)
        event["checksum"] = hashlib.sha256(json.dumps(event, sort_keys=True).encode()).hexdigest()
        self.write(path, json.dumps(event, ensure_ascii=False, indent=2) + "\n")

    def test_external_index_drift_requires_reconcile_even_with_own_changes_and_legacy_logs(self):
        self.write("existing", "a1\nb\nc\n")
        self.git("add", "--", "existing")
        self.write("existing", "a1\nb1\nc1\n")
        self.start()
        self.write("existing", "a1\nb1\nc\n")
        self.git("add", "--", "existing")
        self.write("existing", "a1\nb1\nc1\n")
        self.write("notes", "task change")
        self.git("add", "--", "notes")
        self.assertIn("index", self.tool("recover", "probe", success=False))
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "已核对基线文件暂存区变动")
        self.assertIn("task change", (self.root / "notes").read_text(encoding="utf-8"))
        blob = self.git("rev-parse", ":existing")
        self.git("update-index", "--cacheinfo", f"100755,{blob},existing")
        self.assertIn("MM existing", self.git("status", "--porcelain=v1").splitlines())
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "已核对基线文件暂存模式变动")
        self.strip_staged_field("probe", "00003.json")
        self.tool("recover", "probe")
        self.save("--fact", "旧日志无暂存变动可直接续写升级")
        self.strip_staged_field("probe", "00004.json")
        self.write("existing", "a1\nb2\nc\n")
        self.git("add", "--", "existing")
        self.write("existing", "a1\nb1\nc1\n")
        self.assertIn("外部改动", self.save(success=False))
        self.save("--reconcile", "旧日志非空暂存区发生变动须对账")
        self.write(".ai/tasks/legacy-empty/brief.md", BRIEF)
        self.git("reset", "--", "existing", "notes")
        self.write("notes", "base")
        self.tool("init", "legacy-empty", "--path", "notes", "--test", "基线通过", "--next", "开工")
        self.strip_staged_field("legacy-empty", "00001.json")
        self.write("notes", "legacy clean")
        self.git("add", "--", "notes")
        self.tool("save", "legacy-empty", "--phase", "调查", "--next", "继续")

    def test_blocked_and_paused_forbid_checkpoint_and_finish_until_resumed(self):
        self.start()
        self.write("notes", "ready")
        self.git("add", "--", "notes")
        finish = ("finish", "probe", *STAGE, "--pass", "A1 证", "--pass", "A2 证")
        for status in ("blocked", "paused"):
            with self.subTest(status=status):
                self.save("--status", status, "--risk", "待人工放行")
                tree = self.git("write-tree")
                before = sorted((self.root / ".ai/tasks/probe").glob("*.json"))
                self.assertIn("尚未解除", self.checkpoint(success=False))
                self.assertIn("尚未解除", self.tool(*finish, success=False))
                self.assertEqual(self.base, self.git("rev-parse", "HEAD"))
                self.assertEqual(tree, self.git("write-tree"))
                self.assertEqual(before, sorted((self.root / ".ai/tasks/probe").glob("*.json")))
        self.save("--fact", "已核实并解除阻塞")
        self.checkpoint()
        self.assertNotEqual(self.base, self.git("rev-parse", "HEAD"))
        self.tool(*finish)

    def test_abandoned_and_unlinked_pending_do_not_pollute_summary_or_duplicate_notes(self):
        self.start()
        self.write("notes", "candidate")
        self.git("add", "--", "notes")
        self.save("--done", "仅改动未提交", "--test", "定向待补", "--risk", "钩子未验")
        hook = self.root / ".git/hooks/pre-commit"
        hook.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
        hook.chmod(0o755)
        self.checkpoint("--decision", "采用方案A", "--excluded", "排除方案B", success=False)
        self.assertEqual(self.base, self.git("rev-parse", "HEAD"))
        unlinked = self.tool("recover", "probe", success=False)
        self.assertIn("仅改动未提交", unlinked)
        self.assertIn("定向待补", unlinked)
        self.assertNotIn("笔记落地", unlinked)
        self.assertNotIn("采用方案A", unlinked)
        self.assertNotIn("排除方案B", unlinked)
        self.save("--reconcile", "pre-commit 失败，确认未提交")
        reconciled = self.tool("recover", "probe")
        self.assertIn("仅改动未提交", reconciled)
        self.assertIn("定向待补", reconciled)
        self.assertNotIn("笔记落地", reconciled)
        self.assertNotIn("采用方案A", reconciled)
        self.assertNotIn("排除方案B", reconciled)
        history = self.tool("recover", "probe", "--history")
        self.assertIn("probe/00003", history)
        self.assertIn("采用方案A", history)
        hook.unlink()
        self.checkpoint("--decision", "采用方案A", "--excluded", "排除方案B")
        committed = self.tool("recover", "probe")
        self.assertIn("笔记落地", committed)
        self.assertIn("decision ['采用方案A']", committed)
        self.assertIn("excluded ['排除方案B']", committed)

    def test_recover_history_reports_unreachable_checkpoint_and_unverifiable_pending(self):
        self.start()
        self.write("notes", "first")
        self.git("add", "--", "notes")
        self.save()
        self.checkpoint()
        checkpoint_sha = self.git("rev-parse", "HEAD")
        self.git("switch", "-c", "other", "HEAD~1")
        switched = self.tool("recover", "probe", "--history", success=False)
        self.assertIn("probe/00001", switched)
        self.assertIn("probe/00004", switched)
        self.assertIn("branch", switched)
        self.assertIn("head", switched)
        self.assertIn("祖先链", switched)
        self.assertIn("分支已变化", self.save("--reconcile", "不能跨分支写入", success=False))
        self.git("switch", "dev")
        self.assertEqual(checkpoint_sha, self.git("rev-parse", "HEAD"))
        self.write("notes", "second")
        self.git("add", "--", "notes")
        self.save()
        code = ("import sys; sys.path.insert(0, sys.argv.pop(1)); import task_state; "
                "task_state.link = lambda *args: sys.exit(2); task_state.main()")
        self.run_command(sys.executable, "-X", "utf8", "-c", code, str(TOOL.parent),
                         "checkpoint", "probe", *STAGE, "--path", "notes", "--commit",
                         "docs: second stage", success=False)
        self.git("switch", "other")
        pending_branch = self.tool("recover", "probe", "--history", success=False)
        self.assertIn("probe/00001", pending_branch)
        self.assertIn("pending", pending_branch)
        self.assertIn("分支已变化", pending_branch)
        self.assertNotIn("可 link", pending_branch)
        self.assertNotIn("用 save --reconcile", pending_branch)
        self.git("switch", "dev")
        unrelated = self.git("commit-tree", self.git("write-tree"), "-m", "unrelated root")
        self.git("branch", "-m", "original")
        self.git("switch", "-c", "dev", unrelated)
        diverged = self.tool("recover", "probe", "--history", success=False)
        self.assertIn("probe/00001", diverged)
        self.assertIn("pending", diverged)
        self.assertIn("祖先链", diverged)
        self.assertNotIn("可 link", diverged)
        self.assertNotIn("用 save --reconcile", diverged)
        self.tool("link", "probe", "--reconcile", "分叉禁止登记", success=False)
        self.save("--reconcile", "分叉禁止覆盖", success=False)

    def test_baseline_case_rename_attribution_in_recover_matches_guards(self):
        self.write("Draft.md", "original")
        self.start("--path", "draft.md")
        original = self.root / "Draft.md"
        original.rename(self.root / "intermediate").rename(self.root / "draft.md")
        self.save("--reconcile", "已确认基线文件仅改名")
        recovered = self.tool("recover", "probe")
        if os.name == "nt":
            self.assertNotIn("范围内待核 ?? draft.md", recovered)
            self.assertIn("基线原有 ?? draft.md", recovered)
            self.git("add", "--", "draft.md")
            self.save("--reconcile", "核实暂存")
            self.assertIn("基线已有", self.tool(
                "checkpoint", "probe", *STAGE, "--path", "draft.md",
                "--commit", "docs: baseline blocked", success=False))
        else:
            self.assertIn("范围内待核 ?? draft.md", recovered)

    def test_recover_and_link_share_reconcile_guidance_for_post_commit_changes(self):
        self.interrupt_checkpoint()
        clean_view = self.tool("recover", "probe", success=False)
        self.assertIn("匹配，可 link", clean_view)
        self.assertNotIn("可 link --reconcile", clean_view)
        self.write("notes", "next change")
        edited_view = self.tool("recover", "probe", success=False)
        self.assertIn("匹配，可 link --reconcile", edited_view)
        self.assertIn("提交后工作区又有改动", self.tool("link", "probe", success=False))
        self.git("add", "--", "notes")
        self.write("notes", "current")
        staged_view = self.tool("recover", "probe", success=False)
        self.assertIn("匹配，可 link --reconcile", staged_view)
        self.assertIn("核对后用 link --reconcile", self.tool("link", "probe", success=False))
        self.tool("link", "probe", "--reconcile", "已核对提交后工作区与暂存区变化")
        self.tool("recover", "probe")


if __name__ == "__main__":
    unittest.main()
