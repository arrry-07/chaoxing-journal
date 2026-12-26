"""The documentation gate runs against the Git index and working tree."""

import os
from pathlib import Path
import subprocess
from sys import executable
import tempfile
import unittest


CHECK = Path(__file__).with_name("check_docs_freshness.py").resolve()
STATE = "docs/ai-workflow/PROJECT_STATE.md"
LEDGER = "docs/待处理体验反馈.md"
ARCH = "docs/architecture/ARCHITECTURE.md"
PUBSPEC = "study_assistant-1.1.0/local_app/pubspec.yaml"
FORMAL = "## 1.99.0（163） — 正式修复\n"


class DocsFreshnessTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.git("init", "-q", "-b", "dev")
        self.write("AGENTS.md", "# 协作规则\n")
        self.write(STATE, "## 当前迭代进度（正式版 1.99.0+163）\n")
        self.write(LEDGER, "基线 **1.99.0+163**。\n")
        self.write("CHANGELOG.md", FORMAL)
        self.write(PUBSPEC, "version: 1.99.1+164\n")
        self.git("add", "--", ".")
        self.commit("baseline")
        self.write(ARCH, f"- **基线 Commit**　架构总图锚定 `{self.git('rev-parse', 'HEAD')}`。\n")
        self.git("add", "--", ARCH)
        self.commit("architecture")
        self.git("tag", "v1.99.0")

    def git(self, *args):
        return subprocess.check_output(
            ["git", *args], cwd=self.root, text=True, encoding="utf-8"
        ).strip()

    def commit(self, message):
        self.git(
            "-c", "user.name=Docs Fixture", "-c", "user.email=fixture@example.invalid",
            "commit", "-qm", message,
        )

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def check(self, expected):
        result = subprocess.run(
            [executable, str(CHECK), "--root", str(self.root)],
            cwd=self.root,
            env={**os.environ, "PYTHONIOENCODING": "utf-8"},
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, expected, output)
        return output

    def test_unreleased_changelog_and_new_dev_build_do_not_change_formal_baseline(self):
        self.write("CHANGELOG.md", "## 1.99.2（165） — 未发布候选\n" + FORMAL)
        output = self.check(0)
        self.assertIn("1.99.0+163", output)

    def test_frozen_release_draft_can_preserve_current_published_baseline(self):
        self.write(PUBSPEC, "version: 2.0.0+166\n# formal-release: 2.0.0+166\n")
        self.write("CHANGELOG.md", "## 2.0.0（166） — 下一版\n" + FORMAL)
        self.assertIn("1.99.0+163", self.check(0))
        self.write(LEDGER, "基线 **1.98.0+161**。\n")
        self.assertIn("1.98.0+161", self.check(1))

    def test_detects_project_and_ledger_baseline_drift(self):
        self.write(LEDGER, "基线 **1.98.0+161**。\n")
        self.assertIn(LEDGER, self.check(1))
        self.write(LEDGER, "基线 **1.99.0+163**。\n")
        self.write(STATE, "## 当前迭代进度（正式版 1.98.0+161）\n")
        self.assertIn(STATE, self.check(1))

    def test_links_require_tracked_targets_and_markdown_anchors(self):
        self.write("docs/入口.md", (
            "[标题](<子 目录/中文.md#正文>)\n"
            "[本机](<D:/build-work/log with spaces.txt>)\n"
            "[网页](https://example.invalid/elsewhere)\n"
            "```markdown\n[例子](sample.md)\n```\n"
            "`[命令样例](example.md)`\n"
            "[参考定义]: <子 目录/中文.md#explicit>\n"
        ))
        self.write("docs/子 目录/中文.md", "# 正文\n<a id=\"explicit\"></a>\n")
        self.git("add", "--", "docs")
        self.assertIn("external absolute", self.check(0))

        self.write("docs/入口.md", "[锚点](<子 目录/中文.md#旧正文>)\n")
        self.assertIn("旧正文", self.check(1))
        self.write("docs/入口.md", "[未跟踪文件](scratch.md)\n")
        self.write("docs/scratch.md", "# 本地草稿\n")
        self.assertIn("scratch.md", self.check(1))

    def test_archive_links_are_checked_and_vendored_links_are_reported(self):
        self.write("docs/archive/reviews/旧验收.md", "[失效方案](lost.md)\n")
        self.write("references/upstream/README.md", "[上游附图](upstream.png)\n")
        self.git("add", "--", "docs/archive", "references")
        output = self.check(1)
        self.assertIn("docs/archive/reviews/旧验收.md:1", output)
        self.assertIn("vendored", output)

    def test_only_tracked_plans_count_and_the_shared_read_budget_is_enforced(self):
        for index in range(3):
            self.write(f"docs/plans/2026-12-01-v1.99.1-plan-{index}.md", "# Draft\n")
        self.git(
            "add",
            "--",
            "docs/plans/2026-12-01-v1.99.1-plan-0.md",
            "docs/plans/2026-12-01-v1.99.1-plan-1.md",
        )
        self.check(0)
        self.git("add", "--", "docs/plans/2026-12-01-v1.99.1-plan-2.md")
        self.assertIn("3 > 2", self.check(1))
        self.git("rm", "-q", "--cached", "--", "docs/plans/2026-12-01-v1.99.1-plan-2.md")
        self.write("AGENTS.md", "# 协作规则\n" * 80)
        self.assertIn("81 > 80", self.check(1))

    def test_plan_and_handoff_naming_blocks_unreleased_formal_versions_in_dev(self):
        bad_name = "docs/plans/draft.md"
        self.write(bad_name, "# Draft\n")
        self.git("add", "--", bad_name)
        self.assertIn("YYYY-MM-DD-vX.Y.Z-<topic>.md", self.check(1))
        self.git("rm", "-q", "--cached", "--", bad_name)

        premature = "docs/plans/2026-12-05-v2.0.0-提前冠名正式版.md"
        self.write(premature, "# Future formal\n")
        self.git("add", "--", premature)
        self.assertIn("pre-claim unreleased formal version v2.0.0", self.check(1))

        # Stale formal-release marker mismatched with pubspec version must fail and never authorize v2.0.0.
        self.write(PUBSPEC, "version: 1.99.1+164\n# formal-release: 2.0.0+166\n")
        self.assertIn("must match pubspec version", self.check(1))

        # Stage 2 formal freeze with matching marker (including trailing spaces on version:) authorizes Z==0.
        self.write(PUBSPEC, "version: 2.0.0+166  \n# formal-release: 2.0.0+166\n")
        self.write("CHANGELOG.md", "## 2.0.0（166） — 下一版\n" + FORMAL)
        self.check(0)

        # Minor version Y <= 99 boundary check (99 passes, 100 fails).
        self.git("rm", "-q", "--cached", "--", premature)
        self.write(PUBSPEC, "version: 1.99.1+164\n")
        self.write("CHANGELOG.md", FORMAL)
        ok_minor = "docs/plans/2026-12-05-v2.99.1-合法次版本.md"
        bad_minor = "docs/plans/2026-12-05-v2.100.1-越界次版本.md"
        self.write(ok_minor, "# ok minor\n")
        self.git("add", "--", ok_minor)
        self.check(0)
        self.git("rm", "-q", "--cached", "--", ok_minor)
        self.write(bad_minor, "# bad minor\n")
        self.git("add", "--", bad_minor)
        self.assertIn("exceeds 99", self.check(1))
        self.git("rm", "-q", "--cached", "--", bad_minor)

        # Missing pubspec.yaml fails cleanly instead of silently passing.
        (self.root / PUBSPEC).unlink()
        missing_pubspec = self.check(1)
        self.assertIn(PUBSPEC, missing_pubspec)
        self.assertNotIn("Traceback", missing_pubspec)

    def test_handoff_count_and_review_version_window_are_enforced(self):
        self.write("CHANGELOG.md", FORMAL + "## 1.98.0（161） — 上一版\n")
        h1 = "docs/ai-workflow/handoffs/2026-12-01-v1.99.1-交接1.md"
        h2 = "docs/ai-workflow/handoffs/2026-12-02-v1.99.1-交接2.md"
        self.write(h1, "# Handoff 1\n")
        self.write(h2, "# Handoff 2\n")
        self.git("add", "--", h1)
        self.check(0)
        self.git("add", "--", h2)
        self.assertIn("2 > 1", self.check(1))
        self.git("rm", "-q", "--cached", "--", h2)

        # Exact latest two formal versions (1.99.0 & 1.98.0) pass; Stage 2 frozen target does not consume the 2-published quota.
        for ver in ("1.98.0", "1.99.0"):
            path = f"docs/reviews/2026-12-01-v{ver}-验收.md"
            self.write(path, f"# {ver}\n")
            self.git("add", "--", path)
        self.check(0)

        self.write(PUBSPEC, "version: 2.0.0+166\n# formal-release: 2.0.0+166\n")
        self.write("CHANGELOG.md", "## 2.0.0（166） — 下一版\n" + FORMAL + "## 1.98.0（161） — 上一版\n")
        frozen_review = "docs/reviews/2026-12-05-v2.0.0-冻结验收.md"
        self.write(frozen_review, "# 2.0.0\n")
        self.git("add", "--", frozen_review)
        self.check(0)
        self.git("rm", "-q", "--cached", "--", frozen_review)
        self.write(PUBSPEC, "version: 1.99.1+164\n")
        self.write("CHANGELOG.md", FORMAL + "## 1.98.0（161） — 上一版\n")

        third = "docs/reviews/2026-12-01-v1.97.0-验收.md"
        self.write(third, "# 1.97.0\n")
        self.git("add", "--", third)
        self.assertIn("outside recent formal versions", self.check(1))
        self.git("rm", "-q", "--cached", "--", third)

        # Even with count == 2, non-recent/unreleased review versions must fail.
        self.git("rm", "-q", "--cached", "--", "docs/reviews/2026-12-01-v1.99.0-验收.md")
        wrong_ver = "docs/reviews/2026-12-01-v9.0.0-未发布验收.md"
        self.write(wrong_ver, "# 9.0.0\n")
        self.git("add", "--", wrong_ver)
        self.assertIn("outside recent formal versions", self.check(1))
        self.git("rm", "-q", "--cached", "--", wrong_ver)

        # Nested versioned review docs (including underscore-delimited and multi-version names) are validated; unversioned notes pass.
        nested_note = "docs/reviews/evidence/notes.md"
        self.write(nested_note, "# notes\n")
        self.git("add", "--", nested_note)
        self.check(0)
        nested_ok_pair = "docs/reviews/evidence/compare_v1.99.0-to-v1.98.0.md"
        self.write(nested_ok_pair, "# valid pair\n")
        self.git("add", "--", nested_ok_pair)
        self.check(0)
        self.git("rm", "-q", "--cached", "--", nested_ok_pair)
        for bad_nested, expected_msg in (
            ("docs/reviews/evidence/2026-11-30-v1.97.0-嵌套旧验收.md", "outside recent formal versions"),
            ("docs/reviews/evidence/test_v1.97.0.md", "outside recent formal versions"),
            ("docs/reviews/evidence/test_v2.100.0.md", "exceeds 99"),
            ("docs/reviews/evidence/compare_v1.99.0-to-v1.97.0.md", "outside recent formal versions"),
            ("docs/reviews/evidence/compare_v1.99.0-to-v2.100.0.md", "exceeds 99"),
        ):
            self.write(bad_nested, "# bad nested\n")
            self.git("add", "--", bad_nested)
            self.assertIn(expected_msg, self.check(1))
            self.git("rm", "-q", "--cached", "--", bad_nested)

        bad_review = "docs/reviews/2026-12-01-1.99.0-缺前缀v.MD"
        self.write(bad_review, "# bad review\n")
        self.git("add", "--", bad_review)
        self.assertIn("review filename must match", self.check(1))

    def test_dev_state_l0_bytes_and_skill_routing_budgets_are_enforced(self):
        ok_dev = (
            "# dev 本地状态\n\n"
            "## 条目 1\n- ok\n"
            "## 条目 2\n- ok\n"
            "## 工作流成效观察\n- 样本 1\n"
        )
        self.write("docs/ai-workflow/DEV_STATE.md", ok_dev)
        self.write(".agents/rules/skill-routing.md", "# 路由\n- ok\n")
        self.git("add", "--", "docs/ai-workflow/DEV_STATE.md", ".agents/rules/skill-routing.md")
        self.check(0)

        trailing_overflow = (
            "# dev 本地状态\n"
            + "".join(f"## 条目 {i}\n- ok\n" for i in range(5))
            + "## 工作流成效观察\n- ok\n"
            + "## 尾部追加条目\n- ok\n"
        )
        self.write("docs/ai-workflow/DEV_STATE.md", trailing_overflow)
        self.assertIn("6/5 entries", self.check(1))

        tab_overflow = "# dev 本地状态\n" + "".join(f"##\t条目 {i}\n- ok\n" for i in range(6))
        self.write("docs/ai-workflow/DEV_STATE.md", tab_overflow)
        self.assertIn("6/5 entries", self.check(1))

        line_overflow = "# dev 本地状态\n## 条目 1\n" + ("- line\n" * 54)
        self.write("docs/ai-workflow/DEV_STATE.md", line_overflow)
        self.assertIn("56/55 lines", self.check(1))
        self.write("docs/ai-workflow/DEV_STATE.md", ok_dev)

        # CRLF normalization keeps byte counts identical across Windows and Linux.
        crlf_agents = ("# 规则\r\n" + ("a" * 100 + "\r\n") * 70)
        (self.root / "AGENTS.md").write_bytes(crlf_agents.encode("utf-8"))
        out_crlf = self.check(0)
        lf_bytes = len(crlf_agents.replace("\r\n", "\n").encode("utf-8"))
        self.assertIn(f"{lf_bytes} + ", out_crlf)

        self.write("AGENTS.md", "# 规则\n" + ("字" * 3200) + "\n")
        self.assertIn("> 9000", self.check(1))
        self.write("AGENTS.md", "# 协作规则\n")

        self.write(".agents/rules/skill-routing.md", "# 路由\n" + ("- x\n" * 25))
        self.assertIn("26/25 lines", self.check(1))
        self.write(".agents/rules/skill-routing.md", "# 路由\n" + ("字" * 1200) + "\n")
        self.assertIn("/3200 bytes", self.check(1))

    def test_unreferenced_tracked_skill_blocks_and_ignored_skill_warns(self):
        self.write(
            ".agents/rules/skill-routing.md",
            "# 路由\n- `kept-skill`\n<!-- commented-skill -->\n",
        )
        self.write(".agents/skills/kept-skill/SKILL.md", "---\nname: kept-skill\n---\n")
        self.git("add", "--", ".agents/rules/skill-routing.md", ".agents/skills/kept-skill/SKILL.md")
        self.check(0)

        # Untracked/ignored host-discoverable skills and agents emit warnings without blocking.
        self.write(".claude/skills/ghost-skill/SKILL.md", "---\nname: ghost-skill\n---\n")
        self.write(".agents/agents/ghost-agent.md", "---\nname: ghost-agent\n---\n")
        warn_out = self.check(0)
        self.assertIn("[WARN]", warn_out)
        self.assertIn(".claude/skills/ghost-skill/SKILL.md", warn_out)
        self.assertIn(".agents/agents/ghost-agent.md", warn_out)

        # HTML-commented references do not satisfy tracked skill/agent check, including .claude/.
        self.write(".claude/skills/commented-skill/SKILL.md", "---\nname: commented-skill\n---\n")
        self.git("add", "--", ".claude/skills/commented-skill/SKILL.md")
        fail_out = self.check(1)
        self.assertIn("Unreferenced tracked agent/skill: .claude/skills/commented-skill/SKILL.md", fail_out)
        self.git("rm", "-q", "--cached", "--", ".claude/skills/commented-skill/SKILL.md")

        # Missing required core doc fails cleanly instead of raising a traceback.
        (self.root / "AGENTS.md").unlink()
        missing_out = self.check(1)
        self.assertIn("Required document missing from working tree: AGENTS.md", missing_out)
        self.assertNotIn("Traceback", missing_out)

    def test_unintended_ios_generated_plugin_registrant_blocks_docs_only_scope(self):
        reg_m = "study_assistant-1.1.0/local_app/ios/Runner/GeneratedPluginRegistrant.m"
        self.write(reg_m, "// baseline\n")
        self.git("add", "--", reg_m)
        self.commit("track ios registrant")
        self.check(0)

        # Standalone dirty modification (e.g. flutter pub get side effect during docs closeout) must fail.
        self.write(reg_m, "// touched by pub get\n")
        fail_out = self.check(1)
        self.assertIn("Unintended ios/Runner/GeneratedPluginRegistrant", fail_out)

        # When pubspec.yaml is also legitimately modified in the same worktree, it does not block.
        self.write(PUBSPEC, "version: 1.99.2+165\n")
        self.check(0)

    def test_site_release_dispatch_workflow_event_type_contract(self):
        wf = ".github/workflows/site-release-dispatch.yml"
        self.write(wf, 'payload = {"event_type": "chaoxing-release-published"}\n')
        self.git("add", "--", wf)
        self.assertIn("app-release-published", self.check(1))

        self.write(wf, 'payload = {"event_type": "app-release-published"}\n')
        self.assertIn("Site release dispatch event_type contract", self.check(0))

    def test_older_architecture_commit_is_a_warning(self):
        output = self.check(0)
        self.assertIn("[WARN]", output)
        self.assertIn("v1.99.0", output)


if __name__ == "__main__":
    unittest.main()
