# Context Routing Matrix（分层读取矩阵）

| 层级 | 何时读 | 文档 |
| --- | --- | --- |
| L0 热层 | 默认必读，两份合计最多 80 行 | [项目规则](../AGENTS.md) · [当前迭代和正式基线](ai-workflow/PROJECT_STATE.md) |
| L1 温层 | 验证、验收与发布 | [验证规则](ai-workflow/VALIDATION.md) · [最近两版的验收导航](验收.md) · [变更日志](../CHANGELOG.md) |
| L1 温层 | 需求与在途工作 | [路线图](ROADMAP.md) · [反馈台账](待处理体验反馈.md) · `plans/` 当前方案与 `ai-workflow/handoffs/` 有效交接由状态页按需链接 |
| L1 温层 | 安装、开发、隐私、分发与取证 | [安装与使用](guides/安装与使用.md) · [开发与贡献](guides/开发与贡献.md) · [隐私与安全](guides/隐私与安全.md) · [更新渠道与国内分发](guides/更新渠道与国内分发.md) · [专题取证](research/) |
| L2 冷层 | 普通搜索由 `.ignore` 排除。按活跃入口链接或用户点名的具体路径定点读取 | [归档目录](archive/) |

日常 `dev` 先读 L0，再点读 L1 和相关源码、测试。核实旧契约、回退原因或原始验收时，沿活跃状态页、计划或验收记录中的明确链接读取对应文件（例如从 [DEV_STATE](ai-workflow/DEV_STATE.md) 进入 v1.92.3 的归档方案）。用 `Get-Content -LiteralPath` 或定位到单文件检索。普通搜索保留默认忽略，禁止跨归档遍历、全量搜索和日常读取架构 HTML/SVG。

<a id="ssot"></a>

## 唯一事实源（SSOT）

- 当前进度、正式基线和两版验收入口由 [PROJECT_STATE.md](ai-workflow/PROJECT_STATE.md) 维护。正式版本身份核对应用源码、Git Tag 与 GitHub Release。
- 已交付的用户可见变更查 [CHANGELOG.md](../CHANGELOG.md)。源码对象、CI、设备、哈希与分发结果查对应验收记录。验证策略统一维护在 [VALIDATION.md](ai-workflow/VALIDATION.md)。
- 产品优先级查[路线图](ROADMAP.md)，未闭环反馈及补证动作查[反馈台账](待处理体验反馈.md)。[验收导航](验收.md)只维护入口。
- 开发收口查受影响文档，全量整理逐份核对现行说明、规则与证据入口。覆盖记录、历史分类和放行条件见[文档验收门禁](ai-workflow/VALIDATION.md#docs-acceptance)。

<a id="stage-1-收口文档清单"></a>

## Stage 1 收口文档清单

- 更新 [PROJECT_STATE.md](ai-workflow/PROJECT_STATE.md) 和 [DEV_STATE.md](ai-workflow/DEV_STATE.md) 的候选进度、提交与验收证据。保留最近正式版口径。
- 核销[反馈台账](待处理体验反馈.md)，记录本轮已知边界和待补证项。在 [CHANGELOG.md](../CHANGELOG.md) 草拟未发布条目。
- 将跨版本契约写入 [ADR](adr/)。有模块或核心链路变更时更新[架构导航与图](architecture/ARCHITECTURE.md)，并更新受影响的隐私指南、验证规则与路线图。
- 2.0.0 收口涉及[课业同步身份](adr/0003-coursework-cloud-sync-identity-and-state.md)、[设置回执历史](adr/0004-settings-sync-applied-envelope-history.md)、[往期巡检退役](adr/0005-retire-historical-coursework-sweep.md)及[旧通知点击退役条件](adr/0006-reminder-click-receiver-retirement.md)。架构分层约定见 [ADR 目录](adr/)。
- 运行 `python scripts/check_docs_freshness.py`，核对正式基线、文档预算、活跃方案数量及跟踪文档的相对链接。架构基线过旧和只读上游摘取缺图单列告警。本地证据使用绝对路径或代码路径。

## 发布收口与归档

| 活跃目录 | 保留范围 | 退役去向 |
| --- | --- | --- |
| `docs/plans/` | 正在执行或待执行，最多两份 | `docs/archive/plans/` |
| `docs/ai-workflow/handoffs/` | 最新一份仍有效的交接 | `docs/archive/handoffs/` |
| `docs/reviews/` | 最近两个正式版本的验收与发布记录及对应证据 | `docs/archive/reviews/` |
| `docs/ai-workflow/PROJECT_STATE.md` | 当前迭代和最近两个正式版入口 | `docs/archive/PROJECT_STATE_HISTORY.md` |

2.0.0 收口后，Git 跟踪的活动方案和交接为空。该轮实施方案和旧验收通过状态或验收导航进入相应归档。`research/` 保留专题取证，作为后续核验的线索。

新增计划、交接、验收文件使用 `YYYY-MM-DD-vX.Y.Z-<主题>.md`：`dev` 分支开发阶段的计划与交接一律使用当前或本轮对应的 `dev` 修订号（如 `v1.97.1`、`v1.97.2`），严禁提前使用未获授权的下一正式版号（如 `v1.98.0`）；仅在维护者明确下达正式发版指令进入 Stage 2 时，才切换并命名下一正式版号（如 `v1.98.0`）。用完或失效即归档。每次正式发布收口提交用 `git mv` 移走本轮完成的方案、失效交接和滑出窗口的验收记录及证据，并滚动工程状态。同步更新状态页、验收导航和受影响的内部链接，再检查链接与活跃数量。计划或交接为空时，目录随新文档创建。
