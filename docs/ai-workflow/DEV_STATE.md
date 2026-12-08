# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同阶段中间小提交无需重复刷写）；只保留最近 5 条主记录且全文件 ≤55 行（由 `scripts/check_docs_freshness.py` 机检），更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前提交与状态 / 下一步，每段 1–2 句，只留结论与证据指针。

## 2026-12-08 · Route A 治理迭代阶段 P4 平台通道 Pigeon 化与原生提醒库拆表（C4 复审与三端+仪器验收全过，合入 dev）

- 已完成改动。P4A 以 `pigeon: 27.3.0`（`useJni: false`）将全仓 11 条平台通道 / 88 个方法收口至 6 份 schema 与 12 份生成文件，退役 `PlatformChannels`，将 `method_channel_ctors` / `method_channel_invokes` 棘轮归零并接入 `verify_pigeon_freshness.py` 本地/CI 零漂移门禁；补强 `HeadlessWorkerShutdownCoordinator` 消除停止取消与引擎销毁竞态并修复 `BackgroundReminderBridge` 热重启解绑。P4B 新增覆盖 Ruling P4-1 全 5 状态与真实 `RUNNING` 前驱链的 `FlutterCheckWorkerClaimLifecycleTest.kt` 并登记 23 类 Android 测试清单，将 2,430 行 `ReminderDatabase.kt` 按表拆为 7 个 ≤550 行共享单一 `@Synchronized` 监视器锁的同包文件（SQLite v11 DDL 与 v1→v11 迁移零漂移），26 张页面金样树哈希 `8c6988d6` 零变化。
- 当前提交与状态。执行分支 `refactor/p4-pigeon-and-db-split`（基于 `origin/dev @ 2a40bf19`），P4A 经 `codex/gpt-6.2-astra (xhigh)` R3 复审 `PASS`（`90652cc8`），P4B 经 `codex/gpt-6.2-sol (high)` R2 复审 `PASS`（`5b623cd7`）；UTC 全量 `+2546 ~1`、Dual-TZ、Android `--local-fast`、Pigeon 与棘轮全绿。C4 原签双 ABI 自测包（SHA-256 `7db919bd…`）完成华为真机、MuMu「学习通」保数据覆装（`firstInstallTime` 与 inode 不变、FB-005 双向置底、已绑定校园、提醒测试反馈、0 崩溃）、隔离 AVD `2.4.0->C4` 升级、Pigeon `ExternalLinksHostApi` 拉起系统安装器及 11 类 Android 仪器测试 **82/82 全过**（含 `FlutterCheckWorkerClaimLifecycleTest` 10/10 与 `HeadlessFlutterEngineTest` 2/2）；缺样本 `.xxtbackup` 实导/跨号拒绝与夜间窗外响铃横幅按既定口径顺延记账。
- 下一步。快进推送 `origin/dev` 并清理 `refactor/p4-pigeon-and-db-split` worktree 与本地分支，进入 P5（模块注释、5 份 ADR、棘轮终值封顶、Archify 架构图刷新）与 `v2.6.0+177` 正式发布。

## 2026-12-08 · Route A 治理迭代阶段 P3 状态层去上帝类（C3.1–C3.5 复审与三端设备验收全过，合入 dev）

- 已完成改动。按 `C3.1`–`C3.5` 五个子检查点依次抽离 `SessionController`（共享 `SerialOperationQueue`）、`SyncController` / `ReturnCheckTracker`（锁定 Ruling P3-3 提交时序夹具）、`ReminderController`（不可变视图与乐观并发版本校验）、`PersonalController` / `DisplayPreferencesController` / `CloudSyncController`（`_cloudPauseRequested` 不阻断新 `revision` 禁用态落盘）并归位 `CampusController`（收口 `CapturedCampusPayload` 零闭包边界）与 `AppUpdateController`；`C3.5` 建立轻量 `JournalScope` 与 8 组窄只读/动作接口，迁移全部 `lib/src/features/**`、入口与测试，物理删除 `assignment_store.dart` 及 5 个 part，加严 `features/ -> domain/` 与 Tarjan SCC==1 无环架构守卫；棘轮收紧至 `assignment_store_fields_max=0`、`assignment_store_lib_importers_max=0`、`local_repository_lines_max=2989`、`silent_catch_underscore_max=78`，26 张页面金样树哈希 `8c6988d6` 零变化。
- 当前提交与状态。执行分支 `refactor/p3-domain-controllers`（基于 `origin/dev @ d3319ba2`），代码终审基点 `a2c5b34b`（`C3.1`–`C3.5` 全部通过 `codex/gpt-6.2-astra (xhigh)` 跨厂商独立只读复审 `PASS`）；`a2c5b34b` 串行三项门禁全绿（UTC 全量 `+2544 ~1`、Dual-TZ `+205`、Android `--local-fast` 29s，`EXIT_CODE=0`、`OOM=0`）。C3 原签双 ABI 自测包（SHA-256 `c4aa0ab5…`，`verify_apk_and_report.py` 全过）已完成华为真机（`MKB4C20605047402`，`firstInstallTime=2026-11-11 22:53:16` 保留）、MuMu「学习通」（`127.0.0.1:16448`，`firstInstallTime=2026-11-04 19:05:10` 与 CE/DE inode 保留）保数据覆装、FB-005 双向排序、浅深主题、多页巡检及 0 崩溃日志与原图复核，并互斥完成隔离 AVD `cx-journal-iso35` `v2.4.0+175 -> C3` 直升与 C3 `AppUpdateController.install()` 拉起系统安装器实测；缺隔离测试账号/样本的旧版 `.xxtbackup` 实导、跨账号 A/B 备份拒绝与 AVD 多账号旧数据直升按确认口径顺延记账（自动化单测/契约测试已覆盖）。[P3 交接单](handoffs/2026-12-08-v2.5.1-P3状态层重构收口与续接交接单.md)
- 下一步。快进推送 `origin/dev` 并清理 `refactor/p3-domain-controllers` worktree 与本地分支，按维护者全量发布授权继续进入 P4（Pigeon 通道化 + `ReminderDatabase.kt` 按表拆分）→ P5 → 正式发布。

## 2026-12-08 · Route A 治理迭代阶段 P2 存储收口（第一、二部分与 C2 设备证据收口完成）

- 已完成改动。第一部分落盘零 Flutter 纯包 `packages/journal_data`、5 个甲类主接口与 8 个乙类窄接口/跨界端口、五张清单金样测试（57/2/4/6/10）及两层 37 条契约测试（46 项变异全红，`5f63d904` 收口）。第二部分落盘声明式 `StorageKeyRegistry` 并派生五张清单（金样零改动全绿）；将 `CampusStore`、`AppUpdateController`、`LocalNotificationService`、`ReminderRuleStore`、`BackgroundCheckSettingsStore`、`AssignmentChangeLog`、`NativeSharedPrefsAdapter`、`DemoDataCatalog` 及 `AssignmentStore` 主文件与 4 个 `part` 全部收回至 `local_app/lib/src/local/` 仓储实现层（共用单一 `LocalAssignmentRepository` 写队列与 `WriteLeasePort` 租约，30 处 `reload` 位置与动态触发时序 1:1 保持）；以「静态守卫 + 调试期 `assert` + 运行时键子集测试」三层收口「存储键必须登记」，26 张页面金样树哈希 `8c6988d6` 未变。
- 当前提交与状态。已合入 `v2.5.0+176` 收口基线并快进推送至 `origin/dev @ d3319ba24d32b8ffae2a09f3c245a35e62deb650`（`codex/gpt-6.2-astra (xhigh)` 复审 `PASS`，UTC `+2490 ~1` / Dual-TZ / Android 快检全绿，临时分支与 worktree 已清理）；C2 设备验收已完成 MuMu 保数据升级与冷备、隔离 AVD `2.4.0+175 -> C2` 覆盖升级、演示包隔离及真实应用内更新（`2.4.0+175 -> 2.5.0+176`），缺隔离测试凭据的旧业务迁移/旧备份导入/成对 AVD 云同步如实单列顺延；`CampusStore` 闭包解码 P2 已在 P3 `C3.4` 收口，问题 b 保留独立分支待发版后重设计，其余既有顺延项见[反馈台账](../待处理体验反馈.md)。
- 下一步。已交棒进入 P3 状态层去上帝类（见首条记录）。

## 2026-12-08 · v2.5.0+176 工程治理正式发布

- 已完成改动。交付构建与 CI 拆分、测试装配、界面基础件、P2 第一部分存储接口与契约测试。冻结 PR 的固定日期通知测试由 4c861559 修复，经 Gemini 4 Neon 跨厂商复审通过。
- 当前提交与状态。PR #106 合并 8988fdef，Tag v2.5.0 绑定该提交。PR、main、Tag CI 全绿，MuMu 与华为原签保数据覆盖通过，GitHub 与 Gitee 镜像均经匿名完整回下载，官网清单一致。[验收](../reviews/2026-12-08-v2.5.0-工程治理正式发布验收记录.md) · [复盘](../reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- 下一步。按维护者安排推进 P2 第二部分与应用内更新补测，问题 b 按本版豁免继续保留在待处理台账。

## 2026-12-07 · Route A 治理迭代阶段 P1 界面线（演示模式、截图基线、三套刻度与组件画廊）

- 已完成改动。交付离线演示模式（`BuildEnvConfig.demoMode`、`DemoDataCatalog`、含 `DemoFeedbackSubmissionService` 的全链路离线替身、`demo_memory_storage.dart` 精确单文件例外、Gradle fail-closed 切演示包后缀 `.journal.demo`，`DEMO_MODE=false` 零差异；含总控批准的 `campus_screen.dart:470` 时钟注入与 4 页可选服务透传）；交付 13 页 × 浅/深 26 张确定性页面截图基线（基准 `e4f0808f`，CI 排除 `golden` 标签且纯守卫单测不随画廊排除，`ensureGoldenUtcTimezone()` 拦截非 UTC 及未设 `TZ` 夏令时宿主）；定义 `JournalSpacing`/`JournalRadii`/`JournalDurations` 三套刻度并在 62 文件完成 841 处严格等值保留 `const` 替换（26 张基线零重生成逐像素通过且目录树哈希 `8c6988d6` 未变），双端平衡括号 + `EdgeInsetsDirectional` 棘轮收紧至 `ui_spacing_literals_max=528`、`ui_radius_literals_max=57`、`ui_duration_literals_max=57`；新增调试/演示门控组件画廊 `/debug/gallery`（2 张基线）与[界面设计规范](../guides/界面设计规范.md)（「要 / 不要」待维护者在界面改版迭代开始时补充）。
- 当前提交与状态。执行分支 `refactor/p1-ui-foundation`（起跑基线 `origin/dev @ 074ebfc9`，代码冻结提交 `e4933ebf`）；`codex/gpt-6.2-sol (xhigh)` 第二轮跨厂商只读增量复审已 `PASS`（首轮 4 P1 + 1 P2 全关，0 P0/0 P1，记录 3 项非阻断 P2 顺延：冲突 `DEMO_MODE` 重复传参、Windows 显式 `TZ=UTC` 夹具偏移 `+01:00`、棘轮不识别 `1e2`/`Radius.elliptical`）；已从 `e4933ebf` 重打双包：普通双 ABI 原签包 SHA-256 `3cd26a42198cbcbcdd9281850666526989f8144d7b9cc8fae5c9fcd4ed1cee1b`（验签全过且两 ABI `libapp.so` 无画廊/演示标识），演示 x64 包 SHA-256 `a289c5f19b7bb7958acec3aba49f05491706c4fd9a4a6d7012128b33a6a0d071`（包名 `.journal.demo`，已被正式校验脚本拒绝）；隔离 AVD `cx-journal-iso35` 演示包断网启动与 3 图复核通过并已关闭；重启后保数据 MuMu「学习通」（`127.0.0.1:16448`，起点 `versionCode=175`，`/data rw`）已通过体检并完成普通包 `adb install -r` 覆装前后 6 对 12 图比对（`firstInstallTime=2026-11-04 19:05:10` 未变、账号/课业/周课表完整：6 对图中 5 对正文零像素差异，首页深色一对有一处夜间问候气泡采样时刻差异、气泡框外零差异，起始主题 `深色` 已恢复且已释锁）。
- 下一步。P2 存储收口（待本分支完成最终门禁并按总控通知推进）。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取典型小修、常规 UI、数据/同步任务记录总时长、维护者投入、返工轮数与发布后补修次数（缺失项标「未测」，历史更早样本见 Git 历史与归档验收）：

- **2026-12-08 · 2.5.0+176（工程治理与 Stage 2 发布）**。冻结 PR 因固定日期通知用例失败返工一次，修复经 Gemini 4 Neon 跨厂商复审通过。Tag 复用最终 main CI 的重型任务，双端覆盖与三渠道验收通过。总活动耗时与维护者投入未测。[发布复盘](../reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- **2026-12-06 · 2.4.0+175（多页视觉/16 节周课表/升级快刷/更新通道全版本直达 + Stage 2 发布，L2）**：Neon 执行 + GPT-6.2-Sol 跨厂商复审（首审拦截 1 P1 + 1 P2 → 增量 `PASS`）；推 Tag 前实机原图质检拦截长理周日首列课表错位 1 天并经 PR #103 重打最终包一次 `PASS`；Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `2m51s` 完成双清单国内主链切换，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)
- **2026-12-06 · 2.3.0+173（长理 7 项校方真实在线协议修复 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **68 分钟**（三条完整 CI 占 37 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `4m17s` 补传全绿）；Stage 1 经 Astra 三轮跨厂商复审 `PASS` 且 7/7 真实在线接口实测通过，双端 8 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.3.0)
- **2026-12-06 · 2.2.0+171（长理 7 项校园服务 + 云同步无感化 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **65 分钟**（三条完整 CI 占 48 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `1m54s` 补传全绿）；Stage 1 经 Astra + Carbon 双跨厂商复审拦截 3 P0 + 7 P1 并清零后双 `PASS`，双端 10 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)
- **规则基线（2026-11-29 ~ 11-30）**：`main` 由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)强制 PR + CI；长周期按单据定档，同号中间预览绑定构建输入与 SHA-256；真实自然压缩后主动重读仍待补证。
