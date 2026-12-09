# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同阶段中间小提交无需重复刷写）；只保留最近 5 条主记录且全文件 ≤55 行（由 `scripts/check_docs_freshness.py` 机检），更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前提交与状态 / 下一步，每段 1–2 句，只留结论与证据指针。

## 2026-12-09 · v2.7.0+178 多账号异常切号恢复重设计正式发布

- 已完成改动。完整交付问题 b Phase 1 + Phase 2（Policy 1A/2A、`W0`–`W9` 前向隔离、四仓储统一围栏、同号受损归档登出 `retained_` 槽与非字符串容错、云同步双引擎三阶段回退对账、Stage 7/8 提醒与夜间个人日程守门、云同步页单槽核验与移除 UI）；经 Codex Astra (`xhigh`) R1–R3b 跨厂商深审 + 方案 A 续修（`900f076f`）与 Gemini 4 Neon 独立复核 `PASS`，23/23 同块严格变异与 4 道 SHA 门禁（含 Windows POSIX 真三偏移多时区）全绿。
- 当前提交与状态。冻结 PR #110（head `ac9ae298`）合入 `main` `a62ba596`，附注 Tag `v2.7.0`（`785536d1`）与正式双 ABI 原签包（`72,936,941` B，SHA-256 `2987f810…`）绑定该提交；PR CI（`48345383450`）、`main` CI（`48348035483`）与 Tag CI（`48350790923`）全绿，MuMu 保数据覆装（含浅/深主题、云同步健康态与公网「检查更新」）及隔离 AVD（公网 `2.4.0→2.7.0` 系统安装器直升、校园页及 `run-as` XML `<int>` 归档/登出围栏）全过（17 图 `PASS`，华为真机未连接已记账）；GitHub Release `475496067`、Gitee Step A 双清单（`48351378943`）与官网 `release.json`（`48351655563`）均已上线 `2.7.0+178`，Gitee Step B 镜像（`48351824447`/`48355984038`）因跨网限速熔断待本机补传。[验收](../reviews/2026-12-09-v2.7.0-多账号异常恢复重设计正式发布验收记录.md) · [复盘](../reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- 下一步。随本次收口 PR 合入 `main` 并对齐 `origin/dev == origin/main`，在 `D:\codex` 会话移除 `wt-issue-b-v270` 并执行 P0.0 主仓英文路径物理搬迁及旧 `issue-b` 分支清理，同时按需凭 `GITEE_TOKEN` 本机补传 Gitee `v2.7.0` 镜像。

## 2026-12-08 · v2.6.0+177 工程治理终态正式发布

- 已完成改动。冻结并正式发布 Route A 全周期终态（P2 存储收口、P3 领域控制器、P4 11 通道 / 88 方法 Pigeon 27.3.0 化与 7 文件单锁 `ReminderDatabase` 拆分、P5 终态 ADR 0007–0011、棘轮封顶与 Archify 架构图刷新），附带在 `a5cea46a` 修复 `pigeon 27.3.0` `useJni` 未定义参数并使本地 `verify_local_gate.py` 纳入 `pigeons/` 对齐 CI。
- 当前提交与状态。PR #108（head `876a42f4`）合入 `main` `f5394b57`，附注 Tag `v2.6.0`（`b4c5ad7a`）与正式双 ABI 原签包（`72,674,749` B，SHA-256 `663ee990…`）绑定该提交；PR CI（`48170075643`）、`main` CI（`48171964178`）与 Tag CI（`48174127186`）全绿，华为真机、MuMu 保数据与隔离 AVD `2.4.0→2.6.0` 直升全过（12 图 `PASS`），GitHub/Gitee 双源匿名整包下载与官网 `release.json` 一致。[验收](../reviews/2026-12-08-v2.6.0-工程治理终态正式发布验收记录.md) · [复盘](../reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- 下一步。随本次收口 PR 合入 `main` 并对齐 `dev`，清理临时工作树，问题 b（`b5bd70cd`）与 P0.0 英文路径搬迁留待后续按维护者安排推进。

## 2026-12-08 · Route A 治理迭代阶段 P5 文档、ADR、棘轮终值与架构图收口（待跨厂商复审与正式冻结）

- 已完成改动。P5.1 在 4 个纯 Dart 包入口及 `local_app/lib/src/{domain,platform}/` 共 16 个公共入口文件顶部固化纯注释模块级不变量说明（零 `library;` 指令、零业务逻辑改动）；P5.2 定稿入库 5 份新 ADR（`0007`–`0011`），在 `ADR-0001` 标注演进替代关系并更新 [文档索引](../README.md)；P5.3 将 `scripts/governance_ratchets.json` 阶段封顶为 `P5-final` 并登记 `pigeon_version: 27.3.0`（全项实测阈值零放松）；P5.4 刷新 4 份 Archify JSON、11 份渲染 `.html`/`.svg` 与 [架构导航](../architecture/ARCHITECTURE.md)（基线锚定合并 `v2.5.0` 祖先的 `47176fac`，0 断链、0 基线告警）。
- 当前提交与状态。执行分支 `docs/p5-governance-closeout`（已合并 `origin/main` 补齐 `v2.5.0` 祖先），三项串行门禁（文档与棘轮、UTC 全量 `+2546 ~1`、Android `--local-fast`）及 R2 增量格式/分析/文档复验均已通过（留痕于 `D:/campus-tools/release-evidence/p5-work/`）；`docs/plans/` 归档与 `freeze_release.py` 冻结按分工在 R2 复审 `PASS` 后进入 Stage 2 执行。
- 下一步。交由 `codex/gpt-6.2-sol (high)` 执行 P5 独立跨厂商复审，通过后合入 `dev` 并按正式发版授权推进 `v2.6.0+177` 冻结、三端升级验收与发布。

## 2026-12-08 · Route A 治理迭代阶段 P4 平台通道 Pigeon 化与原生提醒库拆表（C4 复审与三端+仪器验收全过，合入 dev）

- 已完成改动。P4A 以 `pigeon: 27.3.0`（标准 `BinaryMessenger` 模式，无 JNI）将全仓 11 条平台通道 / 88 个方法收口至 6 份 schema 与 12 份生成文件，退役 `PlatformChannels`，将 `method_channel_ctors` / `method_channel_invokes` 棘轮归零并接入 `verify_pigeon_freshness.py` 本地/CI 零漂移门禁；补强 `HeadlessWorkerShutdownCoordinator` 消除停止取消与引擎销毁竞态并修复 `BackgroundReminderBridge` 热重启解绑。P4B 新增覆盖 Ruling P4-1 全 5 状态与真实 `RUNNING` 前驱链的 `FlutterCheckWorkerClaimLifecycleTest.kt` 并登记 23 类 Android 测试清单，将 2,430 行 `ReminderDatabase.kt` 按表拆为 7 个 ≤550 行共享单一 `@Synchronized` 监视器锁的同包文件（SQLite v11 DDL 与 v1→v11 迁移零漂移），26 张页面金样树哈希 `8c6988d6` 零变化。
- 当前提交与状态。执行分支 `refactor/p4-pigeon-and-db-split`（基于 `origin/dev @ 2a40bf19`），P4A 经 `codex/gpt-6.2-astra (xhigh)` R3 复审 `PASS`（`90652cc8`），P4B 经 `codex/gpt-6.2-sol (high)` R2 复审 `PASS`（`5b623cd7`）；UTC 全量 `+2546 ~1`、Dual-TZ、Android `--local-fast`、Pigeon 与棘轮全绿。C4 原签双 ABI 自测包（SHA-256 `7db919bd…`）完成华为真机、MuMu「学习通」保数据覆装（`firstInstallTime` 与 inode 不变、FB-005 双向置底、已绑定校园、提醒测试反馈、0 崩溃）、隔离 AVD `2.4.0->C4` 升级、Pigeon `ExternalLinksHostApi` 拉起系统安装器及 11 类 Android 仪器测试 **82/82 全过**（含 `FlutterCheckWorkerClaimLifecycleTest` 10/10 与 `HeadlessFlutterEngineTest` 2/2）；缺样本 `.xxtbackup` 实导/跨号拒绝与夜间窗外响铃横幅按既定口径顺延记账。
- 下一步。快进推送 `origin/dev` 并清理 `refactor/p4-pigeon-and-db-split` worktree 与本地分支，进入 P5（模块注释、5 份 ADR、棘轮终值封顶、Archify 架构图刷新）与 `v2.6.0+177` 正式发布。

## 2026-12-08 · Route A 治理迭代阶段 P3 状态层去上帝类（C3.1–C3.5 复审与三端设备验收全过，合入 dev）

- 已完成改动。按 `C3.1`–`C3.5` 五个子检查点依次抽离 `SessionController`（共享 `SerialOperationQueue`）、`SyncController` / `ReturnCheckTracker`（锁定 Ruling P3-3 提交时序夹具）、`ReminderController`（不可变视图与乐观并发版本校验）、`PersonalController` / `DisplayPreferencesController` / `CloudSyncController`（`_cloudPauseRequested` 不阻断新 `revision` 禁用态落盘）并归位 `CampusController`（收口 `CapturedCampusPayload` 零闭包边界）与 `AppUpdateController`；`C3.5` 建立轻量 `JournalScope` 与 8 组窄只读/动作接口，迁移全部 `lib/src/features/**`、入口与测试，物理删除 `assignment_store.dart` 及 5 个 part，加严 `features/ -> domain/` 与 Tarjan SCC==1 无环架构守卫；棘轮收紧至 `assignment_store_fields_max=0`、`assignment_store_lib_importers_max=0`、`local_repository_lines_max=2989`、`silent_catch_underscore_max=78`，26 张页面金样树哈希 `8c6988d6` 零变化。
- 当前提交与状态。执行分支 `refactor/p3-domain-controllers`（基于 `origin/dev @ d3319ba2`），代码终审基点 `a2c5b34b`（`C3.1`–`C3.5` 全部通过 `codex/gpt-6.2-astra (xhigh)` 跨厂商独立只读复审 `PASS`）；`a2c5b34b` 串行三项门禁全绿（UTC 全量 `+2544 ~1`、Dual-TZ `+205`、Android `--local-fast` 29s，`EXIT_CODE=0`、`OOM=0`）。C3 原签双 ABI 自测包（SHA-256 `c4aa0ab5…`，`verify_apk_and_report.py` 全过）已完成华为真机（`MKB4C20605047402`，`firstInstallTime=2026-11-11 22:53:16` 保留）、MuMu「学习通」（`127.0.0.1:16448`，`firstInstallTime=2026-11-04 19:05:10` 与 CE/DE inode 保留）保数据覆装、FB-005 双向排序、浅深主题、多页巡检及 0 崩溃日志与原图复核，并互斥完成隔离 AVD `cx-journal-iso35` `v2.4.0+175 -> C3` 直升与 C3 `AppUpdateController.install()` 拉起系统安装器实测；缺隔离测试账号/样本的旧版 `.xxtbackup` 实导、跨账号 A/B 备份拒绝与 AVD 多账号旧数据直升按确认口径顺延记账（自动化单测/契约测试已覆盖）。[P3 交接单](../archive/handoffs/2026-12-08-v2.5.1-P3状态层重构收口与续接交接单.md)
- 下一步。快进推送 `origin/dev` 并清理 `refactor/p3-domain-controllers` worktree 与本地分支，按维护者全量发布授权继续进入 P4（Pigeon 通道化 + `ReminderDatabase.kt` 按表拆分）→ P5 → 正式发布。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取典型小修、常规 UI、数据/同步任务记录总时长、维护者投入、返工轮数与发布后补修次数（缺失项标「未测」，历史更早样本见 Git 历史与归档验收）：

- **2026-12-09 · 2.7.0+178（问题 b 多账号异常恢复重设计与 Stage 2 发布，L2）**。跨厂商复审（Codex Astra R1–R3b + 方案 A `900f076f` + Gemini 4 Neon 复核 `PASS`）关闭 9+3 项阻断及 Windows UCRT 真多时区/变异同块校验缺口；PR #110 与 `main` CI 均一次 6/6 全绿，Tag CI 复用 `main` 秒过；MuMu 与 AVD 12 图 `PASS`（视觉 QA 拦截浅/深主题缺口后补齐），GitHub/Gitee 双清单/官网同步完成（Gitee Step B 跨网熔断待本机补传）。[发布复盘](../reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.6.0+177（Route A P3–P5 收口与 Stage 2 发布，L2）**。跨厂商复审（Astra/Sol）拦截 P4A 取消竞态、P4B 前驱/惰性读取与 P5 纯注释三类问题并清零；本地额外拦截 `pigeons/` CI 分析盲点使 PR #108 一次 6/6 全绿；Tag 47s 复用 `main` 重型任务，三端实测+82/82 仪器用例与三渠道公网核验全绿，发布后回退 **0 次**。[发布复盘](../reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.5.0+176（工程治理与 Stage 2 发布）**。冻结 PR 因固定日期通知用例失败返工一次，修复经 Gemini 4 Neon 跨厂商复审通过。Tag 复用最终 main CI 的重型任务，双端覆盖与三渠道验收通过。总活动耗时与维护者投入未测。[发布复盘](../archive/reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- **2026-12-06 · 2.4.0+175（多页视觉/16 节周课表/升级快刷/更新通道全版本直达 + Stage 2 发布，L2）**：Neon 执行 + GPT-6.2-Sol 跨厂商复审（首审拦截 1 P1 + 1 P2 → 增量 `PASS`）；推 Tag 前实机原图质检拦截长理周日首列课表错位 1 天并经 PR #103 重打最终包一次 `PASS`；Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `2m51s` 完成双清单国内主链切换，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)
- **2026-12-06 · 2.3.0+173（长理 7 项校方真实在线协议修复 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **68 分钟**（三条完整 CI 占 37 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `4m17s` 补传全绿）；Stage 1 经 Astra 三轮跨厂商复审 `PASS` 且 7/7 真实在线接口实测通过，双端 8 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.3.0)
- **2026-12-06 · 2.2.0+171（长理 7 项校园服务 + 云同步无感化 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **65 分钟**（三条完整 CI 占 48 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `1m54s` 补传全绿）；Stage 1 经 Astra + Carbon 双跨厂商复审拦截 3 P0 + 7 P1 并清零后双 `PASS`，双端 10 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)
- **规则基线（2026-11-29 ~ 11-30）**：`main` 由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)强制 PR + CI；长周期按单据定档，同号中间预览绑定构建输入与 SHA-256；真实自然压缩后主动重读仍待补证。
