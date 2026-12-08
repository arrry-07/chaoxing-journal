# ADR-0010：Pigeon 强类型平台通道、前后台暴露面隔离与提醒库按表拆文件

- **状态**：已采纳（2026-12-08）
- **演进关系**：替代 [ADR-0001](0001-layered-module-dag-and-cross-language-ssot.md) 中的备选方案 B（Pigeon 平台通道代码生成）

## 背景

全仓 Dart 与 Android Kotlin 之间共有 11 条平台通道、88 个方法入口，原方案依靠手写 `PlatformChannels` 名称表与 `Map<String, Object?>` 动态编解码维持一致，存在编译期无法校验字段类型/空安全、后台无界面引擎取消与销毁存在竞态，以及 `ReminderDatabase.kt` 单文件膨胀至 2,430 行难以局部审查与维护等问题。

## 决策

1. **全量迁移至 `pigeon: 27.3.0` 标准 `BinaryMessenger` 模式（无 JNI 耦合）**：
   - 在 `study_assistant-1.1.0/local_app/pigeons/` 定义 6 份 schema（`background_reminders.dart`、`background_worker.dart`、`credentials_and_keys.dart`、`files_and_backup.dart`、`interaction_and_migration.dart`、`permissions_and_links.dart`），覆盖 11 条通道、12 个 API（11 个 `@HostApi` + 1 个 `@FlutterApi`）、88 个方法，生成 12 份 Dart/Kotlin 文件（`lib/src/platform/generated/*.g.dart` 与 `android/.../pigeon/*Pigeon.g.kt`）；
   - `pigeon: 27.3.0` 仅生成标准 `BinaryMessenger` 编解码（不引入 `package:jni` 运行时依赖，由 `architecture_guard_test.dart` 守卫），保留原有结构化回执与错误码语义；物理退役 `PlatformChannels`，棘轮锁死 `method_channel_ctors_max = 0`、`method_channel_invokes_max = 0`；
   - 接入 `scripts/verify_pigeon_freshness.py` 至本地门禁与 CI，逐字节校验生成产物与 schema 零漂移。
2. **严格隔离前台宿主与后台无界面引擎暴露面**：
   - `CampusCredentialsHostApi` 及需要 `Activity` 上下文的桥接仅在前台 `MainActivity` 挂载；后台无界面 `FlutterCheckWorker` 引擎仅挂载 `BackgroundRemindersHostApi`、`BackgroundWorkerHostApi`/`FlutterApi` 与 `CloudSyncKeysHostApi`，由 `HeadlessFlutterEngineTest` 负向断言锁定；
   - 同步修复 `BackgroundReminderBridge` 热重启解绑，防止旧引擎消息处理器残留。
3. **锁定后台迁移线程、无界面取消时序与引擎前信号认领边界**：
   - `LegacyAssignmentNotificationMigrator` 固定运行于专用后台守护线程 `"legacy-migrator"`，不阻塞主线程或提醒数据库通道线程；
   - 引入 `HeadlessWorkerShutdownCoordinator`，确保 WorkManager 停止或超时时必先在主线程发出 `BackgroundWorkerFlutterApi.cancel` 再执行有界单次引擎销毁；
   - `FlutterCheckWorker` 在拉起 `FlutterEngine` 前完成 `claimNotificationAttempt` 信号认领，且仅在 `outsideWindow` 时回滚认领记录，由 `FlutterCheckWorkerClaimLifecycleTest` 覆盖全部 5 个生命周期状态与真实 `RUNNING` 前驱链。
4. **将 2,430 行 `ReminderDatabase.kt` 按表拆为 7 个单锁同包文件（均 `<= 550` 行）**：
   - 拆分为 `ReminderDatabase.kt`（543 行，公开外观与 `@Synchronized` 入口）、`ReminderDatabaseSchema.kt`（389 行，DDL 与 v1→v11 迁移）、`ReminderDbModelsAndMappers.kt`（426 行）、`ReminderAccountsTable.kt`（314 行）、`ReminderSnapshotsAndEventsTable.kt`（520 行）、`ReminderSignalsAndAttemptsTable.kt`（410 行）与 `ReminderHistoryAndEvidenceTable.kt`（349 行）；
   - 全部写/事务委托共享 `ReminderDatabase` 实例的单一 `@Synchronized` 监视器锁，保持 SQLite v11 7 张物理表、108 列与 v1→v11 迁移语义零漂移。

## 被否决的方案

- **升级至支持 JNI 模式的 Pigeon 高版本并启用 JNI**：在当前 `pub workspace` 下更高版本 `pigeon` 与 `flutter_test` 锁定的 `analyzer <13.0.0` 冲突，且在 Android 后台无界面引擎下引入额外 JNI 绑定风险，收益低于标准 `BinaryMessenger` 编解码。
- **为 `ReminderDatabase` 拆分独立多锁或重写为 Room**：多锁易破坏跨表事务原子性与原 `@Synchronized` 互斥语义，重写 ORM 会引入与本轮目标无关的 SQLite 迁移回归面。

## 后果

- 跨语言通道签名、可空性与 DTO 字段在编译期与 `verify_pigeon_freshness.py` 中双重锁定，手写 `MethodChannel` 归零。
- Android 仪器测试基线扩展至 23 类测试文件清单（`run_android_tests.py --verify-manifest-only` 机检），单表文件体积受控且保留单锁并发语义。
