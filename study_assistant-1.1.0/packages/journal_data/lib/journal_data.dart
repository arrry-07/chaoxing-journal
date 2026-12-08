/// 本地持久化领域仓储端口、键注册表与契约测试纯 Dart 包（零 Flutter 依赖）。
///
/// 调用方必须遵守的核心不变量：
/// 1. 领域仓储端口收口：上层 `domain/` 与 `services/` 仅通过本包 8 组领域仓储端口
///    （5 个主仓储 + 6 个窄/直写仓储与 2 个跨界端口）访问持久化，禁止绕过直连 `SharedPreferences`。
/// 2. 声明式键单一事实源：全部物理存储键与恢复副本槽位必须登记于 `StorageKeyRegistry`，
///    并由其确定性派生 5 张仓储清单（57/2/4/6/10），禁止在实现层散落未登记硬编码键名。
/// 3. 跨引擎写租约与 CAS 失败零写入：云同步进度与检查点提交前必须先校验租约与期望版本，
///    CAS 比较失败或超限时必须保持零写入、零 `stageKey` 副作用并按契约回滚。
/// 4. 通知两阶段补偿账本与账号隔离：本地通知排期事务严格区分 `staging`（仅撤新）与
///    `committed`（撤可确认旧项，失败保留账本重试），且按账号隔离并先验归属。
library;

export 'src/cloud_sync_snapshots.dart';
export 'src/ports/native_shared_prefs_port.dart';
export 'src/ports/write_lease_port.dart';
export 'src/registry/storage_key_registry.dart';
export 'src/repositories/account_session_repository.dart';
export 'src/repositories/campus_cache_repository.dart';
export 'src/repositories/cloud_sync_repository.dart';
export 'src/repositories/coursework_repository.dart';
export 'src/repositories/device_settings_and_fence_repository.dart';
export 'src/repositories/notification_ledger_repository.dart';
export 'src/repositories/personal_state_direct_writes_repository.dart';
export 'src/repositories/personal_state_repository.dart';
export 'src/repositories/reminder_settings_direct_writes_repository.dart';
export 'src/repositories/reminder_settings_repository.dart';
export 'src/repositories/sync_metadata_repository.dart';
export 'src/storage_exceptions.dart';
