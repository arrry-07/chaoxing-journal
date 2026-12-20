# 学习通课业手记 · 架构导航（人机共用）

- **基线 Commit**　生产实现以 `v2.9.0` 正式提交 `3479269afc8474b4349c178397a5eca824172663` 为回退基线。架构图件沿用治理期间的图稿，生产拆分与源码不一致处以 ADR-0021 和源码为准。
- **更新日期** 2026-12-20
- **图件与发布身份**。候选和已公开版本分别见[当前工程状态](../ai-workflow/PROJECT_STATE.md)。
- **生产回退说明**。`2.11.0+182` 恢复 `2.9.0` 已验证的 `app/journal.dart`、`domain/journal_controllers.dart` 和三个页面实现。`ADR-0014`、`ADR-0015`、`ADR-0018` 中的生产拆分方案已回退，当前以源码为准，详情见 [ADR-0021](../adr/0021-rollback-v210-production-refactors.md)。
- **适用范围**：`study_assistant-1.1.0/packages/`（4 个零 Flutter 纯 Dart 包）、`study_assistant-1.1.0/local_app/`（Flutter 界面/领域控制器/仓储实现与 Android 原生宿主/Pigeon 桥/后台提醒层）、`scripts/` 与 `.github/workflows/` 门禁及分发链路；`references/xuexitong-cli/` 仅作只读上游协议参考。
- **架构治理台账**：[ARCHITECTURE_GOVERNANCE.md](./ARCHITECTURE_GOVERNANCE.md)记录当前源码核实结果、规范偏离、已完成批次和后续任务池。它补充治理事实，不替代本导航和各领域 ADR。

## 架构与数据流图入口

![项目架构图](./architecture.svg)

- 交互式架构总图：[打开交互式架构图](./architecture.html)

![课业同步与提醒数据流](./sync-reminder.dataflow.svg)

- 交互式同步与提醒数据流子图：[打开同步与提醒交互式数据流图](./sync-reminder.dataflow.html)

![原生提醒 SQLite v12 物理表结构](./reminder-db.erd.svg)

- [原生提醒 SQLite 物理表结构](./reminder-db.erd.html)结构定义见 [reminder-db.erd.json](./reminder-db.erd.json)。

![源码联动架构漫游（浅色首帧预览）](./architecture-tour-still-1-light.svg)

- 源码联动架构漫游（39 秒，5 节拍串联四纯包与领域控制器、时间信任、Pigeon `mutationVersion` 与静音窗投递）：
  - Stage 交互式播放器：[打开架构漫游 Stage 播放器](./architecture-tour.stage.html)（分镜编排：[`architecture-tour.story.json`](./architecture-tour.story.json)）
  - 双主题动态 SVG：[浅色动态](./architecture-tour-light.svg) · [深色动态](./architecture-tour-dark.svg) ｜ 双主题静态首帧：[浅色静态](./architecture-tour-still-1-light.svg) · [深色静态](./architecture-tour-still-1-dark.svg)
  - 本地 1080p 60fps 演示短片位于 `scripts/demo-video/chaoxing-journal-architecture-tour.webm`。

<details>
<summary>根 README.md 可直接嵌入的双主题 &lt;picture&gt; 代码片段（不改动现有 README 结构）</summary>

```markdown
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/architecture/architecture-tour-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="./docs/architecture/architecture-tour-light.svg">
  <img alt="学习通课业手记 · 核心架构与防脏写提醒漫游" src="./docs/architecture/architecture-tour-light.svg">
</picture>
```

> 若目标渲染环境不支持动态 SMIL/CSS 动画 SVG，可将上述 `srcset` / `src` 替换为 `./docs/architecture/architecture-tour-still-1-dark.svg` 与 `./docs/architecture/architecture-tour-still-1-light.svg`。

</details>

---

## 一、分层与模块职责表

| 分层 / 模块 | 核心目录或入口文件 | 职责边界 |
| --- | --- | --- |
| 应用入口、壳层与导航路由 | `study_assistant-1.1.0/local_app/lib/main.dart`、`lib/src/bootstrap/journal_bootstrap.dart`、`lib/src/navigation/app_router.dart` | `main.dart` 仅承载前台 `main`、演示入口与无界面 `backgroundMain`；`bootstrap/` 唯一注入 `local/` 仓储实现；`app_router.dart` 单向管理 `GoRouter` 路由表与深链解析 |
| 导航壳、主题与刻度系统 | `study_assistant-1.1.0/local_app/lib/src/app/`（`app_shell.dart`、`journal_tokens.dart`、`study_assistant_theme.dart`） | 管理 4 Tab 主壳、浅/深双主题与 `JournalSpacing`/`JournalRadii`/`JournalDurations` 三套刻度、页面转场及 Clawd 伴侣协调；严禁依赖 `local/`、`navigation/` 或外层业务页面 |
| 业务页面与公共组件 | `study_assistant-1.1.0/local_app/lib/src/features/`、`features/widgets/`（`home_action_bar.dart`、`home_filter_sheet.dart`、`home_list_sections.dart`、`home_timeline_list.dart`） | 覆盖首页、日历、统计、校园、个人页、登录与设置；页面仅通过 `domain/scope/`（`JournalScope` 8 组窄契约与不可变 `ValueListenable<T>`）交互，严禁直连 `local/` 或控制器内部实现 |
| 领域控制器与作用域 | `local_app/lib/src/domain/`（`journal_controllers.dart`、`scope/journal_scope.dart`、`serial_operation_queue.dart`、`domain_errors.dart`） | 物理退役 `AssignmentStore` 及 5 个 `part`；`JournalControllers`（非 `ChangeNotifier`、零 `local/` 导入）组合共享 `SerialOperationQueue` 与各子域控制器，错误统一归口 `DomainError` 密封层级，切片满足 Tarjan SCC == 1 无环守卫 |
| 会话、同步与返回检查 | `domain/session/session_controller.dart`、`domain/sync/sync_controller.dart`、`domain/sync/return_check_tracker.dart`、`services/assignment_sync_coordinator.dart` | 编排冷启动恢复（含 `AccountRestoreOutcome` Stage 7/8 守门）、登录切换与 Policy 2A 登出围栏、四前置条件原生 `isSessionCurrent` 守卫、增量快刷、外部同步对账（`reconcileExternalSyncState`）与 `mutationVersion` 提交时序 |
| 提醒、个人与显示偏好 | `domain/reminders/reminder_controller.dart`、`domain/personal/personal_controller.dart`、`domain/personal/display_preferences_controller.dart` | 编排提醒规则/健康度、待办/置顶/手动截止/课程设置及独立 `_displayWrites` 队列；`DisplayPreferencesController` 同时提供 `IgnoredUpdateVersionStore` 窄端口 |
| 云同步与独立校园域 | `domain/cloud_sync/cloud_sync_controller.dart`、`domain/campus/campus_controller.dart`、`services/manual_cloud_sync_engine.dart`、`services/settings_cloud_sync_engine.dart` | `CloudSyncController` 按 `_cloudRevision` 守卫暂停/重置并发、管理单槽未核对恢复副本核验/移除并支持三阶段回退对账；`CampusController` 维护独立校园绑定、分源刷新与崩溃安全解绑围栏 |
| 四个零 Flutter 纯 Dart 包 | `study_assistant-1.1.0/packages/`：`journal_core`、`chaoxing_client`、`campus_client`、`journal_data`（单锁文件 `pub workspace`） | 全部开启 `strict-casts`/`strict-inference`/`strict-raw-types`；分别承载纯领域模型与时间信任/`FB-005` 策略、学习通多源解析与 `9010` 熔断、长理周日首列动态表头校园接口，以及领域仓储端口、`StorageKeyRegistry` 与 23 条行为契约测试套件 |
| 本机领域仓储、切号恢复与安全凭据 | `local_app/lib/src/local/`（12 个文件：9 个 `SharedPreferences` 实现文件 + `account_switch_recovery_machine.dart`、`account_switch_recovery_codec.dart`、`local_journal_state.dart`）、`services/secure_session_store.dart`、`platform/campus_credential_store.dart` | 全部生产 `SharedPreferences` 读写收口至 9 个实现文件（含 30 处 `.reload()` 协议与单文件演示白名单 `demo_memory_storage.dart`）；`AccountSwitchRecoveryMachine` 执行 Policy 1A/2A、`W0`–`W9` 前向隔离与 `retained_` 登出围栏；`StorageKeyRegistry` 单点派生 57/2/4/6/10 五张清单及恢复状态/隔离前缀；Keystore 按账号哈希隔离凭据与主密钥 |
| Supabase 云同步后端 | `supabase/migrations/202612010001_cloud_sync_manual_entries.sql`、`202612040002_cloud_sync_settings_history_coursework.sql` | 待办与设置分别保存密文，RPC 共用鉴权、限流与 vault 锁；置顶 39 片整组校验，课程与课业（`w-`）分别计容量，每条设置保留最近 16 次密文哈希历史 |
| Flutter 本地通知事务 | `services/local_notification_service.dart`、`local_notification_channels.dart`、`local_notification_transactions.dart`、`local_notification_schedulers.dart` | 管理 Android v3 有声渠道兼容迁移、校园独立通道 `campus_schedule_v1` 与 `staging`/`committed` 两阶段补偿账本 |
| Pigeon 平台通道与原生宿主 | `local_app/pigeons/`（6 份 schema）、`lib/src/platform/generated/`、`android/.../pigeon/`、`MainActivity.kt`、`.../java/com/example/studyassistant/` | `pigeon: 27.3.0`（标准 `BinaryMessenger` 模式，无 JNI）覆盖全仓 11 条通道 / 88 个方法（12 份生成文件，手写 `MethodChannel` 归零），由 `verify_pigeon_freshness.py` 逐字节校验；`CampusCredentialsHostApi` 仅前台挂载，`LegacyAssignmentNotificationMigrator` 跑在专用 `"legacy-migrator"` 线程 |
| 后台检查与原生提醒引擎 | `android/.../FlutterCheckWorker.kt`、`HeadlessWorkerShutdownCoordinator.kt`、`BackgroundReminderBridge.kt`、`AssignmentAlarmScheduler.kt`、`AssignmentNotificationPublisher.kt`、`ChaoxingNotificationListener.kt` | WorkManager 在拉起无界面引擎前先认领通知信号（仅 `outsideWindow` 回滚）；停止/超时经 `HeadlessWorkerShutdownCoordinator` 先通知 Dart `cancel` 再有界销毁引擎；闹钟到期复核资格与夜间静音窗后经 v3 渠道投递 |
| 原生提醒库与小组件 | `android/.../ReminderDatabase.kt`、`ReminderDatabaseSchema.kt`、`ReminderDbModelsAndMappers.kt`、4 个分表文件（`ReminderAccountsTable.kt`、`ReminderSnapshotsAndEventsTable.kt`、`ReminderSignalsAndAttemptsTable.kt`、`ReminderHistoryAndEvidenceTable.kt`）与 `AssignmentWidgetProvider.kt` | 7 个同包文件共享 `ReminderDatabase` 单一 `@Synchronized` 监视器锁，SQLite v12 共 8 张业务表。v11→v12 新增按账号和代次隔离的本机裁剪水位表；桌面小组件使用北京时间自然日差渲染 |
| 应用更新、加密备份与脱敏日志 | `domain/update/app_update_controller.dart`、`services/app_update_service.dart`、`backup_service.dart`、`app_log_recorder.dart`、`feedback_submission_service.dart` | 管理双源（Gitee + GitHub）更新、Pigeon `ExternalLinksHostApi` 原生验签安装、SAF 口令加密备份（`BackupHostApi` + `BackupCrypto`）及前后台脱敏滚动日志 |
| 工程门禁、ADR 与分发脚本 | `scripts/`（`verify_local_gate.py`、`check_governance_ratchets.py`、`verify_pigeon_freshness.py`、`run_android_tests.py`、`gitee_release_sync.py`）、`local_app/test/guards/`、`docs/adr/`（`0001`–`0012`） | 提供单向 DAG、四纯包零 Flutter、存储键三层守卫、Pigeon 零漂移、23 类 Android 测试清单、并行 CI（含 Tag 同 SHA 复用）与 Gitee 两步分发校验 |
| 只读参考实现 | `references/xuexitong-cli/` | 上游超星协议只读对照参考，不参与构建且严禁直接修改 |

---

## 二、核心链路与数据流

校园总览与各查询页由 `CampusController` 驱动纯包 `campus_client` 并经 `CampusCacheRepository` 持久化。校园凭据走仅前台挂载的 `CampusCredentialsHostApi` 与独立 Android Keystore 文件，每项查询按校园绑定代次单独提交，解绑先持久化清理围栏再清凭据、缓存与 `campus_schedule_v1` 通知。

1. **冷启动会话恢复、多账号异常隔离与导航挂载链路**
   - 前台 `main` 通过 `bootstrap/journal_bootstrap.dart` 装配 `JournalControllers` 与 `CampusController`，先由 `launchRestoredApp` 并行完成本机会话恢复与基础初始化再 `runApp` 挂载 `StudyAssistantApp`（`JournalScope` + `GoRouter`），确保通知深链与首页不会读到未恢复空白状态。
   - 切号、恢复或退出遇受损检查点、未证实归档或可疑活跃作用域时，由 `AccountSwitchRecoveryMachine` 执行 Policy 1A/2A 与 `W0`–`W9` 前向隔离（`retained_` 保留槽 + 4 槽配额未核对隔离区 + `readRaw` 非字符串容错）；`SessionController` 通过 `AccountRestoreOutcome` 对 Stage 7/8 提醒与后台设置读失败加守门，防止以默认值覆盖原生配置与夜间个人日程提醒。
2. **学习通多源采集、时间信任裁决与排序投影链路**
   - `SyncController` 驱动纯包 `chaoxing_client` 拉取课程、作业、考试、课堂与通知响应 → 经纯包 `journal_core` 的 `AssignmentGrouping`、`CourseworkDeadline` 与 `AssignmentQuery` 裁决官方可信时间、手动截止接管与 `FB-005` 双向排序 → 经 `packages/journal_data` 仓储端口落盘至 `local_app/lib/src/local/`，再以不可变 `ValueListenable<T>` 视图与桌面小组件快照对外发布。
   - 快刷共享限流并发、复用指纹未变的可信详情，遇到 `429`/`9010` 或断路器打开立即止损并保留旧快照；首登或缓存为空时全学期扫描，常规刷新按本学期增量同步。
3. **前后台双引擎检查与 Pigeon 版本化原生提醒链路**
   - 触发源涵盖前台同步、WorkManager 定时/信号检查（`FlutterCheckWorker` 先引擎前认领 `claimNotificationAttempt`，再拉起无界面 `backgroundMain`）与系统通知监听（`ChaoxingNotificationListener`）。
   - 写盘前经 Pigeon `BackgroundRemindersHostApi` 获取跨引擎租约、校验 `sessionEpoch` 并在单锁 7 文件 `ReminderDatabase` 标记 `pending_update`，再写领域仓储，随后凭读取期 `mutationVersion` 提交提醒计划并调度 `AssignmentAlarmScheduler`；WorkManager 取消/超时由 `HeadlessWorkerShutdownCoordinator` 先发 `BackgroundWorkerFlutterApi.cancel` 再单次销毁引擎，且仅 `outsideWindow` 允许回滚认领信号。
   - `DeadlineUrgencyPolicy` 与 SQLite `events.slot_kind` 协同保证跨时区重排与夜间静音窗二次校验。
   - 原生每批历史在同一事务中按原顺序追加和裁剪。库内水位与历史一并提交，旧偏好水位在提交后镜像，退出时随历史和回执一起清除。
4. **待办与设置端到端加密云同步链路**
   - `CloudSyncController` 管理 256-bit 恢复码，通过 `SecureSessionStore` / `CloudSyncKeyStore.kt` 将云同步主密钥密文持久化于 Android Keystore，并在内存中结合账号哈希经 HKDF-SHA256 派生 `vaultAuthKey`/`dataEncKey`；暂停或重置时先自增 `++_cloudRevision` 作废旧在途任务并放行新 `revision` 禁用态落盘。
   - `ManualCloudSyncEngine` 与 `SettingsCloudSyncEngine` 经 `SupabaseCloudSyncTransport` 调用独立 RPC；设置同步按片整组对账置顶、按字段三方合并课程与 `w-` 课业状态，持久化精确信封并依赖服务端最近 16 次密文哈希窗口返回 `applied_earlier`，CAS 冲突零写入、检查点损坏时保留恢复副本并暂停推送与备份导出；异常恢复回退至旧归档（`T1`）时按 `SettingsRollbackBaseline` 与 `PendingPinReconcileIntent` 执行三阶段回退对账，云同步页提供单槽未核对恢复副本核验与移除（正常态隐藏）。
5. **双源应用更新与口令加密备份链路**
   - `AppUpdateController` 经 `IgnoredUpdateVersionStore` 窄端口与 `AppUpdateService` 执行启动稳定清单和手动双源（Gitee + GitHub）合并检查，下载后经 Pigeon `ExternalLinksHostApi` 原生校验包名、签名一致、递增版本码、最低 SDK 与当前设备支持的 Flutter ABI 后拉起系统安装器（正式发布产物另在发版门禁校验 `arm64-v8a` + `x86_64` 双 ABI）；备份经 Pigeon `BackupHostApi` + `BackupCrypto` 与系统文件选择器导入导出，排除云同步主密钥与元数据。
   - GitHub Release 自动触发 Gitee Step A 推进双清单，本机 `--mode latest --local-apk --upload-missing --promote-stable` 核验传包后将双清单切换为 Gitee 国内主链 + GitHub 备用链。

---

## 三、关键不变量与禁区

1. **同步失败与未知时间语义底线**：读取失败严禁当作“零作业”覆写本机快照；截止时间未知严禁推断成“无截止”；本机隐藏/本地完成不得伪写成学习通线上已提交；课程归属必须区分课程与班级双维身份。
2. **时间信任隔离与 `FB-005` 首页排序不变量**：展示用考试范围不得写回可信时间、日历、提醒或备份；官方可信截止接管当前投影时保留用户手动值供主动清除；确认逾期在升序与降序时间排序中均始终置底，保留 `FB-005` 回归测试。
3. **跨引擎双存储一致性和账号代次隔离**：`SharedPreferences`（`local/` 9 个导入文件 + 30 处 `.reload()` + `StorageKeyRegistry` + `W0`–`W9` 切号恢复状态机）与 Android `SQLite`（7 文件单锁 `ReminderDatabase*`）必须经 Pigeon 租约、`sessionEpoch`、`pendingUpdate`、`mutationVersion`、`SessionController` 四前置条件与 Stage 7/8 恢复守门串行提交；存在待恢复状态、未核对隔离槽或受损归档时，退出须先执行 Policy 2A 围栏保护（按分支保持既有围栏、写挂起标记或在同号正式归档受损且活跃值非空/已有健康 `retained_` 时落盘 `retained_` 保留槽与空检查点）再撤销凭据，严禁跨账号串读或无凭据冷启读取旧记录；停止后台任务先发 `cancel` 再有界销毁，仅 `outsideWindow` 回滚认领。
4. **Android 通知渠道、Pigeon 边界与迁移事务**：Android 8.0+ 已注册通知渠道严禁覆写重建；新装与升级按版本化有声渠道（`v3`）区分管理；`CampusCredentialsHostApi` 严禁暴露给后台无界面引擎；`LegacyAssignmentNotificationMigrator` 固定运行于 `"legacy-migrator"` 专用线程；通知排期维持 `staging`/`committed` 二阶段补偿账本。
5. **安装身份、隐私与构建路径约束**：保持 `com.example.studyassistant.journal` 包名与既有签名证书连续性，Release APK 必须包含 `arm64-v8a` 与 `x86_64` 双 ABI 且排除 `armeabi-v7a`；严禁提交真实账号响应、Cookie、密钥、`.apk` 或私有截图；主仓现已位于英文路径 `D:\codex\chaoxing-journal`，仍统一使用 `scripts/verify_local_gate.py` 与 `scripts/run_android_tests.py --local-fast` 执行门禁（兼顾任意中文克隆路径兼容）。
6. **待办云同步的账号隔离与冲突处理**：恢复码与主密钥仅留本机，普通备份与诊断日志均排除两者；解密或 AAD 校验失败时保留本机快照，写入前复核账号代次与 `_cloudRevision`；冲突保留编辑副本，删除冲突按写入证明与墓碑规则处理。

---

## 四、常见问题定位入口

| 改动或排查场景 | 优先查看目录 / 入口文件 |
| --- | --- |
| 首页筛选、分组、置顶、`FB-005` 排序与卡片展示 | `lib/src/features/assignment_list_screen.dart`、`features/widgets/home_*.dart`、`packages/journal_core/lib/src/services/assignment_query.dart`、`assignment_grouping.dart` |
| 今日计划展示及完成状态 | `lib/src/navigation/app_router.dart`、`lib/src/features/daily_plan_screen.dart`、`lib/src/domain/scope/journal_scope.dart` |
| 共享底部弹窗、动效或三套刻度 | `lib/src/features/widgets/journal_modal_sheet.dart`、`lib/src/app/journal_motion.dart`、`lib/src/app/journal_tokens.dart` |
| 个人待办、置顶、手动截止、课程设置与显示偏好 | `lib/src/domain/personal/personal_controller.dart`、`display_preferences_controller.dart`、`packages/journal_core/lib/src/services/assignment_personal_state_coordinator.dart` |
| 云同步开启、恢复、暂停守卫与冲突副本 | `lib/src/features/cloud_sync_screen.dart`、`lib/src/domain/cloud_sync/cloud_sync_controller.dart`、`lib/src/services/manual_cloud_sync_engine.dart`、`packages/journal_core/lib/src/services/cloud_sync_crypto.dart` |
| 设置云同步、发件箱、检查点与存储键注册表 | `lib/src/services/settings_cloud_sync_engine.dart`、`lib/src/local/local_assignment_repository.dart`、`lib/src/local/account_switch_recovery_machine.dart`、`lib/src/local/account_switch_recovery_codec.dart`、`packages/journal_core/lib/src/models/checkpoint_recovery_copy.dart`、`packages/journal_data/lib/src/registry/storage_key_registry.dart` |
| Supabase 云同步 RPC、密文信封或限流 | `supabase/migrations/202612010001_cloud_sync_manual_entries.sql`、`202612040002_cloud_sync_settings_history_coursework.sql`、`lib/src/services/cloud_sync_transport.dart` |
| 课业同步、外部对账、返回检查或退避 | `lib/src/domain/sync/sync_controller.dart`、`return_check_tracker.dart`、`lib/src/services/assignment_sync_coordinator.dart` |
| 学习通登录、会话代次、账号切换或备份恢复 | `lib/src/domain/session/session_controller.dart`、`packages/journal_core/lib/src/services/assignment_session_coordinator.dart`、`packages/chaoxing_client/lib/src/chaoxing_local_client.dart` |
| 验证码、9010 熔断或某类任务解析漏抓 | `packages/chaoxing_client/lib/src/chaoxing_session_client.dart`、`chaoxing_transport_client.dart`、`chaoxing_request_policy.dart`、`chaoxing_coursework_client.dart`、`chaoxing_classroom_parser.dart` |
| 长理校园绑定、周课表周日首列或解绑清理 | `lib/src/domain/campus/campus_controller.dart`、`packages/campus_client/lib/campus_client.dart`、`lib/src/platform/campus_credential_store.dart` |
| 截止时间显示、改期冲突、手动截止或考试范围 | `packages/journal_core/lib/src/services/coursework_deadline.dart`、`exam_wall_time.dart`、`exam_schedule_presentation.dart` |
| 后台检查、Pigeon 通道、信号认领或原生提醒库 | `lib/src/domain/reminders/reminder_controller.dart`、`lib/src/services/background_reminder_gateway.dart`、`local_app/pigeons/`、`android/.../FlutterCheckWorker.kt`、`HeadlessWorkerShutdownCoordinator.kt`、`ReminderDatabase*.kt`（7 文件）、`AssignmentNotificationPublisher.kt` |
| 检查更新、双源清单回退或原生 APK 校验安装 | `lib/src/domain/update/app_update_controller.dart`、`lib/src/services/app_update_service.dart`、`android/.../UpdateApkPolicy.java`、`MainActivity.kt` |
| 加密备份与个人附件/工作区 | `lib/src/services/backup_service.dart`、`android/.../BackupCrypto.java`、`BackupBridge.kt`、`PersonalFileBridge.kt` |
| 桌面小组件刷新异常或深色适配 | `lib/src/services/widget_snapshot_service.dart`、`android/.../AssignmentWidgetProvider.kt` |
| 本地快检、Pigeon/棘轮门禁、Android 测试与发布 | `scripts/verify_local_gate.py`、`check_governance_ratchets.py`、`verify_pigeon_freshness.py`、`run_android_tests.py`、`verify_apk_and_report.py`、`.github/workflows/`、`docs/adr/` |

---

## 五、AI 使用与防脱节维护规范

- **上下文纪律**：AI 日常开发与排查**只读 `ARCHITECTURE.md`**，**禁止读取 `architecture.html`、`sync-reminder.dataflow.html`、`reminder-db.erd.html`、`architecture-tour.stage.html` 以及 `.archify/**/*.html`**（内含完整前端渲染代码，白耗 Token）；`architecture.json`、`sync-reminder.dataflow.json`、`reminder-db.erd.json` 与 `architecture-tour.story.json` 仅在刷新架构图时读写。
- **信任边界**：本文档是**定位导航，不是源码真源**；改代码前必须读盘核实实际源码。若发现图/文与最新代码冲突，**以代码为准**并在回复中提示需要刷新架构文档。
- **更新节奏（防过期 & 防过度维护）**：
  - **不更新**：单文件修 Bug、局部实现微调、纯样式/文案改动等小修小补，**不要**反复修改架构图。
  - **必须同步更新**：每个大版本收口、跨模块重构、新增/拆分/下线模块、变更核心数据流/状态机/底层不变量时，在收尾阶段由 AI 对照最新代码，基于现有 `docs/architecture/*.json` 做增量修改 → 重跑 `finalize` 与 `export-svg`（必要时同步 `story svg` / `story stage`）→ 覆盖更新 `ARCHITECTURE.md` 及其顶部基线 Commit。
  - **大版本汇总 PR 架构变更对比包**：从 `dev` 向 `main` 提汇总 PR 前，可基于基线对比生成可视化变更包（输出目录需指向非云盘暂存路径再拷回）：
    ```bash
    node D:/codex/项目-skills技能仓库/archify/archify/bin/archify.mjs pr preflight --repo-root . --base origin/main --head HEAD --init <非云盘目录> --json
    node D:/codex/项目-skills技能仓库/archify/archify/bin/archify.mjs pr build <pr-pack.manifest.json> --out-dir <非云盘输出目录> --repo-root . --json
    ```
  - **环境备注**：若本地工作区正由 `GoogleDriveFS` 同步（`.tmp.driveupload/` 会使新建文件变成 `nlink=2`），在仓库内直接写入产物会触发 Archify 单硬链接安全拒写；可将 `--repo-root .` 指向本仓库、将 CLI 输出路径暂时指向非云盘暂存目录跑通门禁后再拷回 `docs/architecture/`（或先暂停云盘同步后直接生成）。
