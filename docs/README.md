# Context Routing Matrix（分层读取矩阵）

| 层级 | 何时读 | 文档 |
| --- | --- | --- |
| L0 热层 | 默认必读（≤80 行 / ≤9 KB，机检） | [项目规则](../AGENTS.md) · [当前迭代和正式基线](ai-workflow/PROJECT_STATE.md) |
| L1 温层 | 验证、验收与发布 | [验证规则](ai-workflow/VALIDATION.md) · [最近两版的验收导航](验收.md) · [变更日志](../CHANGELOG.md) |
| L1 温层 | 需求与在途工作 | [路线图](ROADMAP.md) · [反馈台账](待处理体验反馈.md) · [问题库](问题库.md) · `plans/` 当前方案与 `ai-workflow/handoffs/` 有效交接由状态页按需链接 |
| L1 温层 | 复杂任务开工、暂停、续接和验收 | [任务状态与本地检查点](ai-workflow/TASK_STATE.md) · [架构与定位入口](architecture/ARCHITECTURE.md) · [阶段结论](ai-workflow/DEV_STATE.md) |
| L1 温层 | 安装、开发、界面规范、隐私、分发与取证 | [安装与使用](guides/安装与使用.md) · [开发与贡献](guides/开发与贡献.md) · [界面设计规范](guides/界面设计规范.md) · [隐私与安全](guides/隐私与安全.md) · [更新渠道与国内分发](guides/更新渠道与国内分发.md) · [专题取证](research/) |
| L2 冷层 | 普通搜索由 `.ignore` 排除；仅沿活跃链接或指定路径定点读取 | [归档目录](archive/) |

日常 `dev` 先读 L0，再按需点读 L1 与源码/测试；禁止跨归档遍历扫描或日常读取 `architecture/*.html|*.svg`。

<a id="ssot"></a>

## 唯一事实源（SSOT）

- 当前进度、正式基线和最近两版入口由 [PROJECT_STATE.md](ai-workflow/PROJECT_STATE.md) 维护；正式版本身份核对应用源码、Git Tag 与 GitHub Release。
- 同一工作树每个复杂任务只维护一份 `.ai/tasks/<id>/` 本地记录。恢复先核原文、事件与 Git，跨树交接仅转交已获授权的脱敏结论和可访问证据。目录不进版本库，不占活跃方案与交接名额。
- 已交付的用户可见变更查 [CHANGELOG.md](../CHANGELOG.md)；源码对象、CI、设备、哈希与分发结果查对应验收记录；验证策略统一维护在 [VALIDATION.md](ai-workflow/VALIDATION.md)。
- 产品优先级查[路线图](ROADMAP.md)，未闭环反馈与补证查[反馈台账](待处理体验反馈.md)，开发中真实出现的工程问题与防再犯升级查[问题库](问题库.md)；[验收导航](验收.md)只维护入口。
- 开发收口与全量整理核对规则见[文档验收门禁](ai-workflow/VALIDATION.md#docs-acceptance)。

<a id="stage-1-收口文档清单"></a>

## Stage 1 收口文档清单

- 更新 [PROJECT_STATE.md](ai-workflow/PROJECT_STATE.md) 和 [DEV_STATE.md](ai-workflow/DEV_STATE.md) 的候选进度、提交与验收证据，保留最近正式版口径。
- 核销[反馈台账](待处理体验反馈.md)，记录本轮已知边界和待补证项；在 [CHANGELOG.md](../CHANGELOG.md) 草拟未发布条目。
- 合入 feedback / lessons Bot 已获批的台账与[问题库](问题库.md)补丁（`C:/Users/Administrator/.orca/bots/feedback/patches/` 与 `C:/Users/Administrator/.orca/bots/lessons/patches/`，不含 `applied/`）：合入前逐行核对 `origin/dev`，已存在的行跳过。
- 跨版本契约写入 [ADR 目录](adr/)（如[分层依赖](adr/0001-layered-module-dag-and-cross-language-ssot.md)、[课业同步身份](adr/0003-coursework-cloud-sync-identity-and-state.md)、[设置回执历史](adr/0004-settings-sync-applied-envelope-history.md)、[往期巡检退役](adr/0005-retire-historical-coursework-sweep.md)、[旧通知点击退役条件](adr/0006-reminder-click-receiver-retirement.md)、[四纯包工作区](adr/0007-pub-workspace-and-four-pure-dart-packages.md)、[存储收口与换引擎延后](adr/0008-storage-consolidation-and-deferred-engine-migration.md)、[领域控制器与密封错误](adr/0009-domain-controllers-memory-projections-and-sealed-errors.md)、[Pigeon 平台通道与提醒库拆表](adr/0010-pigeon-typed-platform-channels.md)、[并行 CI 与发布治理](adr/0011-parallel-ci-tag-sha-reuse-and-single-release-governance.md)与[多账号异常恢复与登出围栏](adr/0012-account-switch-recovery-and-logout-fence.md)）；有模块或核心链路变更时刷新[架构导航与图](architecture/ARCHITECTURE.md)，同步受影响的指南、验证规则与路线图。
- 运行 `python scripts/check_docs_freshness.py`，核对正式基线、L0/`DEV_STATE`/路由表预算、活跃方案与交接数量及命名规则、本地 Skill 引用与全仓链接。本地证据使用绝对路径或代码路径。

## 发布收口与归档

| 活跃目录 | 保留范围 | 退役去向 |
| --- | --- | --- |
| `docs/plans/` | 正在执行或待执行，最多两份（机检） | `docs/archive/plans/` |
| `docs/ai-workflow/handoffs/` | 最新一份仍有效的交接（机检） | `docs/archive/handoffs/` |
| `docs/reviews/` | 最近两个正式版本的验收、复盘及对应证据（机检） | `docs/archive/reviews/` |
| `docs/ai-workflow/PROJECT_STATE.md` | 当前迭代和最近两个正式版入口 | `docs/archive/PROJECT_STATE_HISTORY.md` |

`research/` 保留专题取证作为后续核验线索；活跃计划与交接命名规范（`YYYY-MM-DD-vX.Y.Z-<主题>.md` 及 `dev` 态禁提前冠名 `Z==0` 正式版号）见[版本号与迭代分级规则](ai-workflow/VALIDATION.md#版本号与迭代分级规则)并由 `check_docs_freshness.py` 机检。每次正式发布收口用 `git mv` 移走已完成方案、失效交接和滑出窗口的验收记录，滚动工程状态并更新受影响内部链接。
