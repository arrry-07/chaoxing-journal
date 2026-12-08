# ADR-0008：存储领域仓储收口、键注册表与换引擎延后（路线甲）

- **状态**：已采纳（2026-12-08）
- **前置记录**：[ADR-0007](0007-pub-workspace-and-four-pure-dart-packages.md)

## 背景

`SharedPreferences` 读写此前散落在 `AssignmentStore`、`CampusStore`、`AppUpdateController`、`LocalNotificationService`、提醒规则与后台设置存储等多个服务类中，并依赖前后台双引擎间 30 处 `.reload()` 与 5 组手工维护的键清单维持跨引擎一致性、检查点恢复与通知补偿事务。若在同一轮治理中叠加「重构接口 + 替换底层存储引擎（如切换 SQLite/Drift）」，既会成倍放大老用户保数据升级与跨引擎竞态风险，也会在缺少独立行为契约套件的前提下失去等价回归参照。

## 决策

1. **采用路线甲：先收口接口与行为契约，本轮保留 `SharedPreferences` 单一后端**：
   - 原样保留 `SharedPreferences` 底层介质及 30 处 `.reload()` 跨引擎同步位置与动态触发时序（棘轮锁死 `prefs_reload_calls_min = 30`、`prefs_reload_calls_max = 30`），不引入双存储并存过渡态。
2. **全部生产 Dart 业务偏好持久化 I/O 收口至 `packages/journal_data` 端口与 `local_app/lib/src/local/` 实现层**（原生 SQLite 提醒库、硬件 Keystore 校园凭据与云同步主密钥另有独立原生存储实现）：
   - 在零 Flutter 包 `packages/journal_data` 中定义 5 个主仓储接口（`AccountSessionRepository`、`CourseworkRepository`、`PersonalStateRepository`、`CloudSyncRepository`、`ReminderSettingsRepository`）、6 个窄/直写仓储接口（`CampusCacheRepository`、`DeviceSettingsAndFenceRepository`、`NotificationLedgerRepository`、`PersonalStateDirectWritesRepository`、`ReminderSettingsDirectWritesRepository`、`SyncMetadataRepository`）与 2 个跨界端口（`NativeSharedPrefsPort`、`WriteLeasePort`），覆盖 8 组持久化子域；
   - 全部生产 `package:shared_preferences` 导入收口到 `local_app/lib/src/local/` 的 9 个实现文件（棘轮 `shared_preferences_lib_files_max = 9`），仅对离线演示模式保留精确单文件白名单 `local_app/lib/src/demo/demo_memory_storage.dart`。
3. **单一声明式 `StorageKeyRegistry` 派生全部五张键清单**：
   - 在 `packages/journal_data/lib/src/registry/storage_key_registry.dart` 登记全部物理键、前缀与恢复副本槽位，确定性派生 `scopedKeys`（57）、`notebookCheckpointKeys`（2）、`settingsCheckpointKeys`（4）、`publicationKeys`（6）与 `accountReloadKeys`（10）五张清单，由 `storage_key_lists_golden_test.dart` 锁死精确顺序与集合；
   - 通过「静态词法/导入守卫（`architecture_guard_test.dart`）+ 恢复副本辅助函数调试期 `assert` + 运行时键子集测试（`storage_key_runtime_registration_test.dart`）」三层门禁防止未登记硬编码键回流。
4. **建立独立于底层介质的仓储契约测试套件，并将换存储引擎延后至后续专项迭代**：
   - 在 `packages/journal_data/lib/testing.dart` 与 `local_app/test/local/` 固化 23 条行为契约用例（`CT-01`、`CT-05a`–`d`、`CT-06`、`CT-08`、`P2-5`、`CT-09`、`CT-10`、`CT-12a`–`d`、`CT-13a`–`c`、`CT-14a`–`f`）及旧格式兼容契约测试，覆盖账号切换归属、大文件/上限损坏恢复围栏、CAS 冲突零写入与零 `stageKey`、备份 10 域失败全量回滚、通知 `staging`/`committed` 二阶段补偿账本与回执丢失恢复；
   - 将替换 `SharedPreferences` 引擎、数据迁移豁免评估、通知账本换介质与跨引擎租约简化统一延后到后续专项迭代，且明确规定新后端必须全量通过本契约套件方可替换。

## 被否决的方案

- **本轮同步切换 SQLite/Drift 新引擎**：跨引擎写租约（`acquireWriteLease` / `acquireSyncLease`）、旧版键全量迁移与通知二阶段账本介质变更同时叠加会显著拉高保数据升级回归面，且违背先钉契约再换实现的演进原则。
- **保留多处散落 `SharedPreferences` 直读直写仅靠人工约定**：无法约束新键登记与跨引擎写队列归口，也无法为未来换引擎提供统一替换接缝。

## 后果

- 业务控制器与界面彻底与 `SharedPreferences` 解耦，用户侧保数据升级零迁移风险、零数据格式漂移。
- 后续换存储引擎专项迭代可直接复用 `packages/journal_data` 端口与契约测试套件作为客观验收门禁；在换引擎前，需继续维护 30 处 `.reload()` 协议与原生写租约。
