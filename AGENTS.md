# 学习通课业手记

## Context Routing Matrix（分层读取矩阵）

| 层级 | 读取规则 |
| --- | --- |
| L0 热层 | 默认必读本文件与 [PROJECT_STATE.md](docs/ai-workflow/PROJECT_STATE.md)。两份合计最多 80 行。日常 `dev` 以这两份建立项目上下文，修改前核对分支、HEAD、工作区、暂存区及相关代码和测试。 |
| L1 温层 | 按目标点读 [文档索引](docs/README.md)、[验证规则](docs/ai-workflow/VALIDATION.md)、[路线图](docs/ROADMAP.md)、[反馈台账](docs/待处理体验反馈.md)、`docs/guides/`、`docs/plans/` 当前方案及有效交接。查发布证据时从状态页进入最近两版记录。 |
| L2 冷层 | 普通搜索由根 `.ignore` 排除归档、架构 HTML/SVG。为核实当前任务的旧契约、回退原因或验收证据，可沿活跃状态页、计划或验收记录的明确链接定点读归档，或按用户指定路径读取。日常禁止扫归档或读取架构渲染产物。 |
| Skill 路由 | 动手出方案、改代码、查疑难 Bug、审代码或打包发版前**必查** [Skill 强制路由表](.agents/rules/skill-routing.md)，命中场景须先 `read_file` 加载对应 `SKILL.md`（提示词再长也不得跳过）。 |

压缩后或换窗续接时，先重读热层、当前授权和实际 Git 状态。派工、设备验收和外部写入分别回查额度、MuMu 保数据和 [交付关卡](docs/ai-workflow/VALIDATION.md#集成验收与正式发布)，再执行剩余动作。

## 日常开发与正式发布

- 日常在 `dev` 工作，通过定向快检并提交后，按[日常推送门禁](docs/ai-workflow/VALIDATION.md#dev-日常推送门禁)核对已验 SHA，用 `git push origin HEAD:refs/heads/dev` 推送并回读远端 SHA（无需重复确认）。阶段收口或停机交接更新 [dev 本地状态](docs/ai-workflow/DEV_STATE.md)，里程碑/打包收口时更新 [PROJECT_STATE.md](docs/ai-workflow/PROJECT_STATE.md)。
- 同一阶段的规则更新与验收补记按[日常推送门禁](docs/ai-workflow/VALIDATION.md#dev-日常推送门禁)集中推送。
- 推送 `origin/dev` 前必查 `git status` 与提交 Diff，排除凭据、Cookie、账号响应、敏感日志、`docs/feedback/`、`scripts/demo-video/`、个人材料及 APK 等大体积二进制。接到「做到发布前」的执行任务时，先按[两阶段门禁](docs/ai-workflow/VALIDATION.md#集成验收与正式发布)确定 PR、CI 和审查终点。
- 推送完成后，在最终回复末尾固定附两行供代码走查：最新 `origin/dev` 提交号（完整 SHA 与简短信息），以及对比链接 `https://github.com/arrry-07/chaoxing-journal/compare/main...dev` 与核心修改文件的 `dev` 直达链接。
- 本地快检按[行为影响选入口](docs/ai-workflow/VALIDATION.md#local-checks)：纯文档或静态文案核对差异与适用场景，局部业务改动跑对应行为用例，Android/Kotlin 改动运行 `python scripts/run_android_tests.py --local-fast`。共享契约与集成按全量门禁执行。
- 修改课业、时间信任或首页筛选时，读[学习通参考实现](docs/guides/开发与贡献.md#学习通参考实现)与[首页课业行为约束](docs/guides/开发与贡献.md#首页课业排序长期约束)。确认逾期在双向时间排序中始终置底，保留 `FB-005` 回归。
- 第三方 API、版本兼容或升级先查锁文件（Flutter 用 `pubspec.lock`），再用 Context7 核对对应版本文档。项目内部逻辑直接检查本地源码和测试。
- **飞书反馈优先走接口**：按回执用 [只读脚本](scripts/read_feedback_reports.py) 查 Supabase 脱敏诊断，核对投递优先查接口回执。只有验收飞书客户端的显示或交互时才查看界面，优先使用用户确认或截图，必要时再操作客户端。
- 视觉与布局改动须有当前任务的明确要求；功能修复只改必需的可观察界面状态，并在交付中说明。无关视觉问题只记录。
- 保留已有修改和未跟踪的 `docs/feedback/`、`scripts/demo-video/` 及个人材料。凭据、Cookie、账号响应或敏感日志不得进入提交。保持 Flutter、脚本、参考实现与 CI 约定的目录路径。
- **研发风险分档**读全局 `staged-release-gate`，项目执行与验证看 [VALIDATION.md](docs/ai-workflow/VALIDATION.md)。按功能模块就地维护契约测试，阶段收口更新 `DEV_STATE.md`。
- **视觉改动**在首个可运行的代表性页面先做 [MuMu 保数据预览](docs/guides/开发与贡献.md#mumu-自测包)，及时确认方向。
- **设备与会话锁**：双端断网固定用成对隔离模拟器（`cx-journal-iso35` + `cx-journal-fb015-peer35`），单端破坏性测试可用单台隔离模拟器，严禁对 MuMu 断网；T3 设备验完或换窗前主动 `device_close(shutdown=false)` 释放锁。
- **日常集成与正式发布**的版本号、紧急 Hotfix、原签名与分发要求见[验证规则](docs/ai-workflow/VALIDATION.md#版本号与迭代分级规则)。
- 每个正式包均发布到 GitHub。公开后触发 Gitee 索引与适用的 APK 镜像，失败时按需补传，见[分发指南](docs/guides/更新渠道与国内分发.md)。
- 并行任务先划定文件与资源归属。派独立审查前，按[协作与发布审读](docs/ai-workflow/VALIDATION.md#协作与发布审读)核对执行方能读取候选仓库和必要证据。

## 事实源与归档

- 开发收口、全量文档整理和重要文档变更按[文档验收门禁](docs/ai-workflow/VALIDATION.md#docs-acceptance)核对覆盖范围、事实源和适用审查。大迭代 Stage 1 的入口见[文档清单](docs/README.md#stage-1-收口文档清单)。
- [PROJECT_STATE.md](docs/ai-workflow/PROJECT_STATE.md) 维护当前迭代和最近两版入口；[CHANGELOG.md](CHANGELOG.md) 维护已交付行为，版本身份核对源码、Git 和 GitHub Release；测试和产物的详细证据归对应发布记录。
- `docs/plans/` 保留最多两份正在执行或待执行的方案；复杂任务换手时才写交接，`docs/ai-workflow/handoffs/` 只留当前有效的一份。完成或失效即用 `git mv` 移入对应归档。
- 新增计划、交接、验收统一命名 `YYYY-MM-DD-vX.Y.Z-<主题>.md`：`dev` 分支日常开发与方案一律使用当前/下个 `dev` 修订号（如 `v1.97.1`、`v1.97.2`），严禁提前冠名未获授权的下一正式版号（如 `v1.98.0`）；仅在维护者明确下达正式发版指令后才切换正式版号。正式发布收口的同一提交归档本轮已完成方案、过期交接、第三旧及更早验收与其证据，并滚动归档工程状态。步骤与目标路径见[文档索引](docs/README.md#发布收口与归档)。

## 架构导航与更新约定

- 跨模块排查、重构或梳理调用链前，先读 [ARCHITECTURE.md](docs/architecture/ARCHITECTURE.md) 快速定位入口与不变量；日常严禁读取 `docs/architecture/*.html`（含前端渲染代码，白耗上下文），`*.json` 仅在刷新架构图时读写。
- 架构文档仅为定位导航而非源码真源，动手改码前必须读盘核实实际源码；若发现图文与最新代码脱节，一律以代码为准并在汇报中提示刷新。
- 单文件修 Bug、样式文案微调等小改动不更新架构图；大版本收口、跨模块重构、模块增删拆分或核心数据流/状态机/不变量变更时，基于 `docs/architecture/*.json` 增量修改并重跑 `finalize` 与 `export-svg`，同步更新 `ARCHITECTURE.md` 基线 Commit。
