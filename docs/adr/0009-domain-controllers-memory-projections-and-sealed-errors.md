# ADR-0009：领域控制器、不可变内存投影与密封错误层级

- **状态**：已采纳（2026-12-08）
- **前置记录**：[ADR-0008](0008-storage-consolidation-and-deferred-engine-migration.md)

## 背景

重构前的 `AssignmentStore` 及 5 个 `part` 文件承载了会话、同步、提醒、个人待办、显示偏好与云同步的全部状态字段和业务流程（单一 `ChangeNotifier` 上帝类），存在三类结构性缺陷：

1. 所有页面订阅同一个粗粒度 `ChangeNotifier`，单字段变化易触发无关页面重建，且 UI 测试不得不装配整套重型 Store；
2. 跨 `part` 共享私有可变字段使写守卫与同步提交时序高度隐式，修改某一子域极易破坏其他子域的会话代次或并发不变量；
3. 跨域错误复用通用字符串字段，容易被后续不相关操作的提示信息覆盖。

## 决策

1. **物理退役 `AssignmentStore` 及其 5 个 `part` 文件，拆分聚焦的领域控制器**：
   - 在 `local_app/lib/src/domain/` 下按职责拆分为 `SessionController`、`SyncController`（含 `ReturnCheckTracker`）、`ReminderController`、`PersonalController`、`DisplayPreferencesController`、`CloudSyncController`、`CampusController` 与 `AppUpdateController`，棘轮锁死 `assignment_store_fields_max = 0` 与 `assignment_store_lib_importers_max = 0`；
   - 由非 `ChangeNotifier` 的 `JournalControllers` 统一装配核心控制器与协作回调（零导入 `src/local/`，仓储实现仅在 `src/bootstrap/` 注入）。
2. **以 `JournalScope` 8 组窄契约和不可变 `ValueListenable<T>` 内存投影隔离页面**：
   - `JournalScope` / `JournalScopeData` 向 `features/` 暴露 `session`、`display`、`sync`、`reminders`、`cloudSync`、`home`、`courses`、`notebook` 八组窄接口及不可变视图快照（`SyncStateSnapshot`、`ReminderSettingsView`、`ReminderHealthView`、`PersonalStateView`、`CloudSyncViewSnapshot`、`CampusViewSnapshot`、`AppUpdateViewSnapshot`）；
   - `architecture_guard_test.dart` 强制 `features/` 只能导入 `domain/scope/`、禁止直连控制器实现或 `local/`，并对 `src/domain/` 实施文件级与子域切片级双重 Tarjan SCC == 1 无环守卫。
3. **显式保留串行写队列、逐路径写守卫与同步提交时序**：
   - 账号级读-改-写操作统一经共享 `SerialOperationQueue` 串行化，轻量设备级显示偏好（`_displayWrites`）与首页筛选写入保持独立队列不阻塞主队列；
   - `SessionController.scopedWriteGateFor` 严格保留四前置条件原生会话校验（原生提醒桥可用、已认证、`accountHash != null`、`sessionEpoch > 0` 四者齐备时调用原生 `isSessionCurrent`）；
   - `CloudSyncController` 在暂停/重置时先自增 `++_cloudRevision` 作废更早的在途同步，同时放行新 `revision` 的禁用/暂停态落盘，避免自我阻塞；
   - 原样保留 `SyncController.reconcileExternalSyncState` 外部状态对账与「先租约/挂起 → 写快照 → 按 `mutationVersion` 提交提醒计划」时序。
4. **引入密封错误层级（`DomainError`）**：
   - 在 `local_app/lib/src/domain/domain_errors.dart` 建立 `DomainError` 根密封类及各子域密封错误（`SessionError`、`SyncError`、`ReminderError`、`PersonalError`、`CloudSyncError`、`CampusError`、`AppUpdateError`），通过 `DomainErrorMessages.describe` 保持文案与基线逐字符一致，杜绝跨域错误互相覆盖。

## 被否决的方案

- **保留 `AssignmentStore` 作为薄代理门面**：会继续把所有页面和旧测试绑在单体入口上，无法真正收窄依赖与清理上帝类字段。
- **把领域控制器继续拆成第五个纯 Dart 包**：控制器天然依赖 `ValueListenable`/`Listenable` 与平台服务编排，强行剥离会制造无价值桥接层。

## 后果

- 页面与组件测试可通过 `JournalScopeBundle` 注入极小窄接口替身，26 张页面金样树哈希（`8c6988d6`）保持零视觉差异。
- 新增跨子域协作必须通过显式协作回调接口与无环单向依赖声明，禁止隐式共享私有可变字段。
