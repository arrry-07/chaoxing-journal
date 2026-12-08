# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同阶段中间小提交无需重复刷写）；只保留最近 5 条主记录且全文件 ≤55 行（由 `scripts/check_docs_freshness.py` 机检），更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前提交与状态 / 下一步，每段 1–2 句，只留结论与证据指针。

## 2026-12-07 · Route A 治理迭代阶段 P2 存储收口（第一、二部分与检查点 C2 候选完成）

- 已完成改动。第一部分落盘零 Flutter 纯包 `packages/journal_data`、5 个甲类主接口与 8 个乙类窄接口/跨界端口、五张清单金样测试（57/2/4/6/10）及两层 37 条契约测试（46 项变异全红，`5f63d904` 收口）。第二部分落盘声明式 `StorageKeyRegistry` 并派生五张清单（金样零改动全绿）；将 `CampusStore`、`AppUpdateController`、`LocalNotificationService`、`ReminderRuleStore`、`BackgroundCheckSettingsStore`、`AssignmentChangeLog`、`NativeSharedPrefsAdapter`、`DemoDataCatalog` 及 `AssignmentStore` 主文件与 4 个 `part` 全部收回至 `local_app/lib/src/local/` 仓储实现层（共用单一 `LocalAssignmentRepository` 写队列与 `WriteLeasePort` 租约，基线直读缓存零套锁与 `restoreSession` `StateError` 语义零变化，30 处 `reload` 位置与动态触发时序 1:1 保持）；迁移 13 份业务/UI 测试中 98 处语义化 `seedRaw` 至 `seedThroughRepositories`；清零 `allowedLocalToServices`、新增 `StorageKeyRegistry` 物理键守卫与 `shared_preferences` 9+1 文件范围守卫，并将棘轮收紧至 `local_repository_lines_max=2989`、`shared_preferences_lib_files_max=9`、`assignment_store_fields_max=148`、`business_ui_seed_raw_calls_max=29`、`silent_catch_underscore_max=113`；`SharedPrefsContractHarness` 对接生产仓储实现重跑 37 条契约用例零断言修改全绿、46/46 变异全红；经 `codex/gpt-6.2-astra` 首审修复与二审（`152b03d3`）核销生产代码全部 6 项阻断（1 P0 + 5 P1），并按维护者裁决以「静态字面量/导入范围守卫 + `StorageKeyRegistry` 恢复副本辅助函数调试期 `assert`（Release 零行为变化）+ `storage_key_runtime_registration_test.dart` 代表性公开写路径与 `course_refs` 损坏恢复内存取样时刻键子集测试（双红灯探针验红）」三层收口「存储键必须登记」（`local_app/lib/**` 相对 `152b03d3` 零改动，不再扩正则并如实披露取样间隙瞬态键、旧归档兼容回写与原生 `androidTest` 等三层各自盲区），26 张页面金样树哈希 `8c6988d6` 未变。
- 当前提交与状态。执行分支 `refactor/p2-storage-consolidation-part2`（起点 `468127e0`，合入第一部分收口 `5f63d904`，`local_app/lib/**` 冻结于二审已核销的 `152b03d3`，`packages/journal_data` 仅两个恢复副本辅助函数增补调试期 `assert`）；唯一保留 `local/` 之外的 `SharedPreferences` 直调为已登记例外 `lib/src/demo/demo_memory_storage.dart`。记录既有与非阻断 P2 顺延项：既有问题 b 单独检查点已暂停待本分支收口后重设计；首审 3 条非阻断 P2 顺延记账（`LocalAssignmentRepository()` 无参默认 `WriteLeasePort.unbound()` 在脱离网关注入且显式开 `crossEngineLockEnabled=true` 时抛 `StateError`；后两张纯成员判定的 `Set` 枚举顺序差异；提醒历史会话准备先调原生控制查询再取 `prefs`）；二审接口边界 P2 **留到 P3 进场时处理**（正式与演示装配均经默认 `SharedPrefsCampusCacheRepository` 单次捕获配置闭包延迟解码并已核销 P0；公开构造若注入省略 `CampusBindingHeader.snapshotDecoder` 的自定义 `CampusCacheRepository` 实现，`CampusStore` 仍会回退等待第二次 `loadCampusLocalSnapshot()` 读取，接口边界说明见二审报告 `C:/Users/Administrator/AppData/Local/Temp/p2-c2-r2-9f4ayxdr/2026-12-07-1243-v2.4-P2存储收口第二部分C2增量复审.md` 第 40 行 `## 已核销项与直接调用方` 第 1 条「接口边界」及 `campus_store.dart:115`、`campus_cache_repository.dart:11`）；其余既有环境项与第一部分顺延 P2 详见[反馈台账](../待处理体验反馈.md)。
- 下一步。在最终候选完成 `codex/gpt-6.2-astra (xhigh)` 跨厂商重新验收 `PASS` 后，待总控通知机器空闲再执行 PowerShell `TZ=UTC` 全量门禁、上海/洛杉矶跨时区测试与 Android `--local-fast` 快检并提交终报停下（不推远端、不用设备；P3 进场时一并处理上述 `CampusStore` 注入解码边界）。

## 2026-12-07 · Route A 治理迭代阶段 P1 界面线（演示模式、截图基线、三套刻度与组件画廊）

- 已完成改动。交付离线演示模式（`BuildEnvConfig.demoMode`、`DemoDataCatalog`、含 `DemoFeedbackSubmissionService` 的全链路离线替身、`demo_memory_storage.dart` 精确单文件例外、Gradle fail-closed 切演示包后缀 `.journal.demo`，`DEMO_MODE=false` 零差异；含总控批准的 `campus_screen.dart:470` 时钟注入与 4 页可选服务透传）；交付 13 页 × 浅/深 26 张确定性页面截图基线（基准 `e4f0808f`，CI 排除 `golden` 标签且纯守卫单测不随画廊排除，`ensureGoldenUtcTimezone()` 拦截非 UTC 及未设 `TZ` 夏令时宿主）；定义 `JournalSpacing`/`JournalRadii`/`JournalDurations` 三套刻度并在 62 文件完成 841 处严格等值保留 `const` 替换（26 张基线零重生成逐像素通过且目录树哈希 `8c6988d6` 未变），双端平衡括号 + `EdgeInsetsDirectional` 棘轮收紧至 `ui_spacing_literals_max=528`、`ui_radius_literals_max=57`、`ui_duration_literals_max=57`；新增调试/演示门控组件画廊 `/debug/gallery`（2 张基线）与[界面设计规范](../guides/界面设计规范.md)（「要 / 不要」待维护者在界面改版迭代开始时补充）。
- 当前提交与状态。执行分支 `refactor/p1-ui-foundation`（起跑基线 `origin/dev @ 074ebfc9`，代码冻结提交 `e4933ebf`）；`codex/gpt-6.2-sol (xhigh)` 第二轮跨厂商只读增量复审已 `PASS`（首轮 4 P1 + 1 P2 全关，0 P0/0 P1，记录 3 项非阻断 P2 顺延：冲突 `DEMO_MODE` 重复传参、Windows 显式 `TZ=UTC` 夹具偏移 `+01:00`、棘轮不识别 `1e2`/`Radius.elliptical`）；已从 `e4933ebf` 重打双包：普通双 ABI 原签包 SHA-256 `3cd26a42198cbcbcdd9281850666526989f8144d7b9cc8fae5c9fcd4ed1cee1b`（验签全过且两 ABI `libapp.so` 无画廊/演示标识），演示 x64 包 SHA-256 `a289c5f19b7bb7958acec3aba49f05491706c4fd9a4a6d7012128b33a6a0d071`（包名 `.journal.demo`，已被正式校验脚本拒绝）；隔离 AVD `cx-journal-iso35` 演示包断网启动与 3 图复核通过并已关闭；重启后保数据 MuMu「学习通」（`127.0.0.1:16448`，起点 `versionCode=175`，`/data rw`）已通过体检并完成普通包 `adb install -r` 覆装前后 6 对 12 图比对（`firstInstallTime=2026-11-04 19:05:10` 未变、账号/课业/周课表完整：6 对图中 5 对正文零像素差异，首页深色一对有一处夜间问候气泡采样时刻差异、气泡框外零差异，起始主题 `深色` 已恢复且已释锁）。
- 下一步。P2 存储收口（待本分支完成最终门禁并按总控通知推进）。

## 2026-12-07 · Route A 治理迭代阶段 P1 测试线（测试装配、跨语言向量与校园夹具）

- 已完成改动。新增跨语言静音时段（44 组）与日间检查窗口（31 组）JSON 策略向量及 Dart/Kotlin 双端同源单测（含总控批准的 `android/app/build.gradle` 仅挂 `Test` 任务的 `test_vectors` 输入声明）；新增 `campus_client` 长理 11 份脱敏离线夹具与周日首列防错位回归；沉淀 `local_app/test/support/fakes/` 7 类共享替身并消除 67 文件 134 处样板替身；新增 `TestStorageSeeder`/`JournalTestHarness` 收敛 106 份测试的 `setMockInitialValues` 与 `AssignmentStore` 裸构造，棘轮收紧至 `mock_initial_values_calls_max=101`、`business_ui_mock_initial_values_calls_max=0` 并新增 `business_ui_seed_raw_calls_max=127`（这些 `seedRaw` 调用等 P2 仓储接口落地后改成语义化灌入），`lib/**` 生产代码零改动。选测器因两轮复审不收敛从测试线撤出，另开任务重做，被撤回的实现在 `3526e8b3` 和 `723d4997`；按裁决记账顺延非阻断 P2（Kotlin 侧仅验 `recomputeEarliestSlot` 而非完整列表；`daily_plan_and_calendar_swipe_test.dart` 渠道探测与 `FakeBackgroundReminderGateway` 尚未替换既有自定义网关）。
- 当前提交与状态。执行分支 `refactor/p1-test-harness`（基于 `origin/dev @ 1f06720d`），已完成两笔整笔 `revert`（`13dfa849`、`c021ce41`）使门禁脚本逐字节回到基线；待最终 HEAD 并行完成全量 UTC、上海/洛杉矶 14 项跨时区、两条 Android 快检与 `codex/gpt-6.2-sol (xhigh)` 限定确认 `PASS` 后快进推入 `origin/dev`。
- 下一步。停在 P1 测试线收口向规划总控汇报（不删 worktree、不进 P2、不碰界面线），后续由总控推进界面线合并与变更选测器独立重做任务。

## 2026-12-07 · Route A 治理迭代阶段 P0（工程地基与检查点 C0）

- 已完成改动。完成 P0.1 三项丢弃式可行性试验（`pigeon 30.0.0` 无界面引擎 `ExpPigeonHeadlessTest` 在隔离 AVD `cx-journal-iso35` 通过且不入 P0 锁；`pub workspace` 纯 `dart test` 2.07s 对比 `flutter test` 3.50s；`strict-casts` 19 处清零启用、`strict-inference` 96 处记入棘轮基线）；集中 13 处 `fromEnvironment` 入 `BuildEnvConfig`；建立根 `pub workspace` 并机械抽离 `journal_core`/`chaoxing_client`/`campus_client` 三个零 Flutter 纯包；下沉 `study_assistant_app.dart` 与 `app_router.dart`、删除 2 个死组件并改造 3 个读源码测试（含 `PermissionSettingsIntents.kt` JVM 单测）；重组全部 230 个测试文件并清零快照命名豁免；落地 `check_governance_ratchets.py`（接入本地门禁与 CI）、5+1 并行 CI 与 fail-closed 单次 `run_id/run_attempt` Tag 复用（保留 14 项跨三时区测试）、Gitee `release` 仅跑 Step A 索引（默认本机 `--local-apk` 镜像）及首轮文档瘦身。按裁决 G7 将既有基线问题 a（P1）、c（P1）、d（P2）及按 C0 订正裁决将 `scripts/run_android_tests.py` 三项既有基线问题（英文路径 `--work-dir` 构建/`--skip-build` 取根不对称、镜像相对路径 `--work-dir` 重复前缀、`--dry-run` 路径偏差，均**随 P0.0 路径迁移处理**）记入[反馈台账](../待处理体验反馈.md)顺延。
- 当前提交与状态。执行分支 `governance/p0-foundation`（基于 `dev @ 2dfa633a`），已按 C0 订正裁决撤回 `93f7a75e` 使两脚本逐字节回到 `5ea46e04` 并补记上述顺延条目；待在最终 HEAD 完成全量 `TZ=UTC` 门禁、Android `--local-fast` 与 `gpt-6.2-sol` 限定确认 `PASS` 后推入 `origin/dev`（MuMu 保数据覆装证据绑定 `7a6fa79a`）。[治理执行方案摘要](../plans/2026-12-07-v2.4.1-工程治理与架构重构执行方案.md)
- 下一步。停在 C0 向规划总控汇报（P0.0 英文路径迁移待维护者到场配合），不擅自进入 P1 或 Stage 2。

## 2026-12-06 · v2.4.0+175 正式发布（多页视觉与 16 节周课表、升级自动快刷与全版本直达更新）

- 已完成改动。交付登录/校园服务/同步状态/16 节防遮挡周课表视觉升级（首页与底栏完整保留 `v2.3.0` 视觉与跨 Tab 一致高度）、升级后自动前台快刷与纯网络冷却重试、更新通道全历史版本直达最新版（手动重查、冷启动/手动双源并查、`UPDATE_MANIFEST_URL` 共存优先权、自动双清单同步），并经实机质检拦截根治长理周日首列课表/校历错位 1 天与旧缓存一次性幂等迁移。
- 当前提交与状态。正式包与注解 Tag `v2.4.0`（`cbe442ee`）绑定 PR #102/#103 合入 `main` 的 `a77bf3a6f663a18bdfa75e5b546cb00bcc6457d2`，APK `chaoxing-journal-2.4.0.apk`（`71,461,809` B，SHA-256 `302be76d06e78ff2568f3100052e8d19a5a417b3fa6e0e8b78301349f3f864d0`）；GPT-6.2-Sol 跨厂商复审通过，PR/main/Tag CI、双端保数据覆装与全部原图质检 `PASS`，Gitee 稳定+手动双清单国内主链补传与官网部署全绿。详见[正式验收记录](../reviews/2026-12-06-v2.4.0-多页视觉周课表升级与更新通道全版本直达正式发布验收记录.md)与[发布复盘](../reviews/2026-12-06-v2.4.0-发布复盘与防再犯清单.md)。
- 下一步。后续按维护者安排推进长理功能入口便捷化与[反馈台账](../待处理体验反馈.md)既有待补证项。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取典型小修、常规 UI、数据/同步任务记录总时长、维护者投入、返工轮数与发布后补修次数（缺失项标「未测」，历史更早样本见 Git 历史与归档验收）：

- **2026-12-06 · 2.4.0+175（多页视觉/16 节周课表/升级快刷/更新通道全版本直达 + Stage 2 发布，L2）**：Neon 执行 + GPT-6.2-Sol 跨厂商复审（首审拦截 1 P1 + 1 P2 → 增量 `PASS`）；推 Tag 前实机原图质检拦截长理周日首列课表错位 1 天并经 PR #103 重打最终包一次 `PASS`；Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `2m51s` 完成双清单国内主链切换，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)
- **2026-12-06 · 2.3.0+173（长理 7 项校方真实在线协议修复 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **68 分钟**（三条完整 CI 占 37 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `4m17s` 补传全绿）；Stage 1 经 Astra 三轮跨厂商复审 `PASS` 且 7/7 真实在线接口实测通过，双端 8 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.3.0)
- **2026-12-06 · 2.2.0+171（长理 7 项校园服务 + 云同步无感化 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **65 分钟**（三条完整 CI 占 48 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `1m54s` 补传全绿）；Stage 1 经 Astra + Carbon 双跨厂商复审拦截 3 P0 + 7 P1 并清零后双 `PASS`，双端 10 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)
- **规则基线（2026-11-29 ~ 11-30）**：`main` 由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)强制 PR + CI；长周期按单据定档，同号中间预览绑定构建输入与 SHA-256；真实自然压缩后主动重读仍待补证。
