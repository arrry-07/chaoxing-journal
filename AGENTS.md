# 学习通课业手记

## Context Routing Matrix（分层读取矩阵）

| 层级 | 读取规则 |
| --- | --- |
| L0 热层 | 默认必读本文件与 [PROJECT_STATE.md](docs/ai-workflow/PROJECT_STATE.md)（≤80行/≤9KB，机检）。改前核分支、HEAD、工作区、暂存区与相关源码/测试。 |
| L1 温层 | 按需点读 [功能地图](docs/ai-workflow/FEATURE_MAP.md)、[文档索引](docs/README.md)、[验证规则](docs/ai-workflow/VALIDATION.md)、[路线图](docs/ROADMAP.md)、[反馈台账](docs/待处理体验反馈.md)、[问题库](docs/问题库.md)、`docs/guides/`、`docs/plans/` 与 `docs/ai-workflow/handoffs/`。 |
| L2 冷层 | 普通搜索由 `.ignore` 排除归档与架构渲染图。核实旧契约/验收时仅沿活跃链接或用户指定路径定点读；禁止扫归档或读 `docs/architecture/*.html|*.svg`。 |
| Skill 路由 | 出方案、改码、排障、审码或发版前**必查** [Skill 强制路由表](.agents/rules/skill-routing.md)，命中先读对应 `SKILL.md`。 |

复杂、长时、跨模块或需交接的写任务必读[任务恢复](docs/ai-workflow/TASK_STATE.md)。改前 `python scripts/task_state.py list`，新任务 `init` 固化脱敏原文、验收与基线，关键节点 `save`，逐项验收后 `finish`。小修/只读免建。跨工具、跨 worktree 或上下文可能丢失时，按 [MA-1213 接入说明](docs/ai-workflow/TASK_STATE.md#用户级协作设施接入) 使用用户级设施；项目工具优先，用户级工具只补共享索引和交接。

压缩、换窗、换模型、交接或记忆不全时重读 L0 与当前授权，复杂任务 `python scripts/task_state.py recover <id>`，以源码、测试、真实 Git 核实后续做。派工、设备验收、外部写入前先核额度、MuMu 保数据与 [交付关卡](docs/ai-workflow/VALIDATION.md#集成验收与正式发布)。

## 日常开发与正式发布

- **本地检查点**。复杂任务授权当前执行 Agent 自主 `checkpoint`，仅提交已核验的本任务文件，排除既有和他人改动。此授权不含推送、重写历史或破坏性恢复。
- **日常 `dev` 推送**。仅日常集成交付按 [dev 推送门禁](docs/ai-workflow/VALIDATION.md#dev-日常推送门禁)执行，阶段检查点和仅本地任务不触发。推后末尾固定附两行，分别给最新 `origin/dev` 完整 SHA 与简短信息、`https://github.com/arrry-07/chaoxing-journal/compare/main...dev` 与核心文件 `dev` 直达链接。
- **隐私与安全底线**：保留已有修改及本地目录（`docs/feedback/`、`scripts/demo-video/`、`docs/Gemini的迭代优化方案/`）；凭据、Cookie、账号响应、敏感日志与 APK 严禁入库（底层由 `scripts/check_repo_safety.py` 与 `.githooks/` 拦截，推前仍核对 `git status` 与 Diff）。保持 Flutter、脚本、参考实现与 CI 目录约定。
- **快检与契约守卫**：风险分档读全局 `staged-release-gate`，项目验证与「做到发布前」终点见 [VALIDATION.md](docs/ai-workflow/VALIDATION.md#local-checks)；Android/Kotlin 改动跑 `python scripts/run_android_tests.py --local-fast`；按模块维护契约测试（架构/UI 静态红线由 `architecture_guard_test.dart`、`ui_design_system_guard_test.dart` 机检）。
- **课业红线（FB-005）**：修改课业、时间信任或首页筛选前，读[学习通参考实现](docs/guides/开发与贡献.md#学习通参考实现)与[首页课业排序长期约束](docs/guides/开发与贡献.md#首页课业排序长期约束)；确认逾期在双向时间排序始终置底，保留 `FB-005` 回归。
- **依赖与飞书反馈**：第三方依赖先查 `pubspec.lock` 再查 Context7，仓内逻辑直读源码。查飞书反馈优先用[只读脚本](scripts/read_feedback_reports.py)（本机以 `with-secret run FEEDBACK_SUPABASE_SECRET_KEY -- python scripts/read_feedback_reports.py` 运行）与接口回执，仅验收飞书客户端显示或交互时才看界面。
- **UI 与设备红线**：无明确 UI 任务时不做无关视觉改动（无关问题只记录）；有视觉改动在首个可运行代表页做 [MuMu 保数据预览](docs/guides/开发与贡献.md#mumu-自测包)。双端断网固定用成对隔离 AVD（`cx-journal-iso35` + `cx-journal-fb015-peer35`），单端破坏性测试用单台隔离 AVD，**严禁对 MuMu 断网**；验完或换窗前主动 `orca emulator kill` 释放保数据设备辅助进程（隔离 AVD 用 `orca emulator shutdown`）。
- **发布、分发与协作**：版本号分级、原签名与两阶段发版见 [VALIDATION.md](docs/ai-workflow/VALIDATION.md#版本号与迭代分级规则)；每个正式包必发 GitHub，公开后自动触发 Gitee Step A 索引推送，APK 镜像默认本机 `--local-apk` 上传切换主链（细则见[分发指南](docs/guides/更新渠道与国内分发.md)，禁写 Gitee 须在公开前解冲突）。并行任务先划归属，独立审查按[协作与发布审读](docs/ai-workflow/VALIDATION.md#协作与发布审读)核对只读可达性。

## 事实源与归档

- 阶段收口/交接更新 [DEV_STATE.md](docs/ai-workflow/DEV_STATE.md)（仅留最近 5 条），里程碑/发版更新 [PROJECT_STATE.md](docs/ai-workflow/PROJECT_STATE.md)（最近两正式版入口）；已交付行为归 [CHANGELOG.md](CHANGELOG.md)，详细证据归对应验收记录。文档变更按[文档验收门禁](docs/ai-workflow/VALIDATION.md#docs-acceptance)与[Stage 1 清单](docs/README.md#stage-1-收口文档清单)核对。
- `docs/plans/`（≤2 份）、`docs/ai-workflow/handoffs/`（≤1 份）及命名 `YYYY-MM-DD-vX.Y.Z-<主题>.md`（`dev` 禁提前冠名未授权 `Z==0` 正式版号）由 `scripts/check_docs_freshness.py` 机检；完成或失效即 `git mv` 归档，正式收口同步滚动状态（见[发布收口与归档](docs/README.md#发布收口与归档)）。

## 架构导航与更新约定

- 跨模块排查/重构前先读 [ARCHITECTURE.md](docs/architecture/ARCHITECTURE.md) 定位，改码前必须读盘核实源码（脱节以代码为准并提示刷新）；日常禁读 `docs/architecture/*.html|*.svg`，`*.json` 仅刷新图件时读写。
- 小修不改架构图；大版本收口、跨模块重构、模块增删或核心不变量变更时，基于 `docs/architecture/*.json` 增量刷新 `finalize` / `export-svg` 并更新基线 Commit。
