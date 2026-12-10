# ADR-0002：可执行架构门禁、静态类型硬化与测试接缝卫生

- **状态**：已采纳（2026-12-03）
- **关联方案**：[2026-12-03-v1.98.1-系统性架构降熵与模块归一治理方案](../archive/plans/2026-12-03-v1.98.1-系统性架构降熵与模块归一治理方案.md)
- **前置记录**：[ADR-0001：分层模块有向无环图与跨语言单一事实源](0001-layered-module-dag-and-cross-language-ssot.md)

> [!NOTE]
> **演进说明（2026-12-10）**：本 ADR 确立的可执行架构门禁、静态类型硬化与测试接缝卫生继续生效；随 [ADR-0007](0007-pub-workspace-and-four-pure-dart-packages.md)、[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md) 与 [ADR-0010](0010-pigeon-typed-platform-channels.md) 落地，架构守卫现位于 `local_app/test/guards/architecture_guard_test.dart`，平台通道由 `Pigeon` 生成接口与 `verify_pigeon_freshness.py` 约束，时钟与业务层守卫已切换至现行领域控制器与纯 Dart 包。

## 背景

在完成文件级循环依赖清零、`models/` 纯化、跨语言通道/策略常量归一以及 `test/support/` 公共夹具抽离之后，如果缺乏机器自动执行的架构守卫，后续多 Agent 并行迭代很容易再次引入：

1. 新增跨层反向导入或隐式双文件环；
2. 在业务文件直接硬编码 `'study_assistant/...'` 渠道名或通知渠道字符串，与 Android 原生侧漂移；
3. 在 `AssignmentStore` / `ChaoxingLocalClient` 内部重新写入裸 `DateTime.now()` 破坏确定性测试时钟；
4. 新增 `*_test.dart` 直接 `import` 另一个含 `main()` 的 `*_test.dart`，导致测试套件重复注册与慢速耦合；
5. 裸泛型（`Map`、`List`）或静默丢弃的 `Future` 逃过静态检查。

## 决策

1. **静态分析硬化（`analysis_options.yaml`）**：
   - 开启 `strict-raw-types: true`，消除隐式 `Map<dynamic, dynamic>` / `List<dynamic>` 裸泛型；
   - 开启 `unawaited_futures`、`cancel_subscriptions`、`close_sinks`，强制所有异步副作用显式 `await` 或 `unawaited(...)` 标注；
   - 将 `tool/` 纳入 `verify_local_gate.py` 的 `dart analyze lib test tool` 必检范围。

2. **自动化架构防回归单测（`test/architecture_guard_test.dart`）**：
   - **Tarjan 强连通分量检查**：断言 `lib/` 所有库级单元 `0` 循环依赖；
   - **分层 DAG 边界守卫**：断言 `models/` 零向上依赖、`features/ -> local/` 零旁路、`features/widgets/ -> features/*.dart` 页面零反向依赖、`services/ -> app/` 仅允许读取发版脚本契约锁定的 `app_version.dart`；
   - **跨语言契约对齐守卫**：自动比对 `PlatformChannels` ↔ `PlatformChannels.kt`、`DeadlineChannelIds` ↔ `DeadlineChannelPolicy.kt`、`DaytimeCheckPolicy` ↔ `NativeReminderPolicy.kt`、`DeadlineQuietHoursPolicy` ↔ `DeadlineQuietHoursPolicy.kt` 以及云同步常量 ↔ `supabase/migrations/*.sql`；
   - **时钟与解析单一路径守卫**：拦截 `AssignmentStore` 与 `ChaoxingLocalClient` 内的裸 `DateTime.now()` 调用及重复 HTML 实体解码实现；
   - **测试接缝与命名棘轮**：禁止任何 `*_test.dart` 互相导入（共享夹具统一放 `test/support/`），并对历史版本号/批次号命名的测试文件建立只减不增的棘轮白名单。

3. **门禁脚本零漏跑（`scripts/verify_local_gate.py` & CI）**：
   - 废除硬编码 Python 单测白名单，改为自动发现全部 `scripts/test_*.py`（空列表 fail-closed），确保新增基础设施契约测试自动纳入本地与 GitHub Actions 门禁。

## 后果

- **正面收益**：全部守卫在单测进程内 `< 300ms` 完成，不增加外部 AST 工具链依赖，任何破坏分层或跨语言契约的改动在本地快检阶段即被精准拦截并给出可读原因。
- **边界约束**：若未来确需为 `local/` 与 `services/` 调整持久化协调边界，必须先抽离下沉接口并在 `architecture_guard_test.dart` 同步缩减历史过渡白名单，禁止扩增跨层耦合。
