# ADR-0001: 单向分层依赖图（DAG）、纯领域模型与跨语言契约自动化门禁

- **状态**：Accepted（部分决策与备选方案条款已由 [ADR-0007](0007-pub-workspace-and-four-pure-dart-packages.md)、[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md) 与 [ADR-0010](0010-pigeon-typed-platform-channels.md) 演进替代）
- **日期**：2026-12-03

> [!NOTE]
> **演进说明（2026-12-08）**：本 ADR 确立的单向分层 DAG、跨语言常量对齐与测试接缝卫生继续生效；其中原决策第 1 节关于经 `AssignmentStore` 访问业务层的约束已由 [ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md)（领域控制器与 `JournalScope`）演进替代，原决策第 2 节以 `PlatformChannels` 作为通道真源及备选方案 B 已由 [ADR-0010](0010-pigeon-typed-platform-channels.md)（`pigeon: 27.3.0` 标准 `BinaryMessenger` 模式，无 JNI）全量演进替代，备选方案 A（多包工作区）已由 [ADR-0007](0007-pub-workspace-and-four-pure-dart-packages.md) 以原生 `pub workspace` 四纯包形式演进替代。

## 背景（Context）

随着课业采集源（正式作业、章节、课堂活动、考试、课程通知）、前后台双引擎原生提醒（WorkManager + SQLite v11 + AlarmManager）与端到端加密云同步（待办 + 置顶/课程设置）的持续演进，`study_assistant-1.1.0/local_app` 出现了三类典型的架构熵增：

1. **跨层反向依赖与文件级循环引用**：`lib/src/models/` 为复用课程引用、时间换算、应用版本号与隐私校验，向上引入了 `local/`、`services/` 与 `app/`，进而形成横跨 `models ↔ services ↔ local` 的 8 文件强连通分量（SCC），同时界面层与解析层内部也出现了多组双向/三方循环引用。
2. **跨语言魔法常量与规则漂移**：9 条 `MethodChannel` 名称、13 个通知渠道 ID、静音/日间检查时间窗、云同步分片上限（`39` 片置顶、`2147483646` 版本上限）以及脱敏规则分散在 Dart、Kotlin/Java 与 Supabase SQL 中，仅靠文档人工同步（例如客户端 `PrivacyRedactor` 与服务端 `has_sensitive_diagnostics` 正则失配导致误报 422）。
3. **可执行测试文件互引**：由于缺少独立的 `test/support/` 公共测试接缝库，35 个 `*_test.dart` 直接 `import` 含 `void main()` 的其他测试文件（其中 28 个耦合在单个历史修复测试文件上），放大了改动冲击面。

## 决策（Decision）

1. **确立并强制执行严格单向分层 DAG**：
   - 依赖方向固定为：`entry (main.dart)` → `features/screens` → `features/widgets` & `app` → `services` → `local` → `models`。
   - `lib/src/models/` 保持纯领域数据与受控序列化，禁止引入 `local/`、`services/`、`app/`、`features/`。北京时间纯换算、JSON 字段校验器等可下沉至 `models/`。发版脚本统一读取 `app/app_version.dart`，现行守卫允许 `services/` 读取该文件，并保留 `local/` 到 `services/` 的历史白名单。边界及例外由[架构守卫](../../study_assistant-1.1.0/local_app/test/guards/architecture_guard_test.dart)维护。
   - `lib/src/app/` 禁止引入 `local/` 或外层业务页面（仅允许壳层 `AppShell` 组合无状态 `features/widgets/` 导航栏与更新横幅）；`lib/src/features/` 禁止越过 `AssignmentStore`/`services/` 直接引入 `local/`；`lib/src/features/widgets/` 禁止反向引入外层页面文件；全 `lib/` 非 `part` 文件禁止存在任何文件级循环依赖（SCC > 1）。
2. **确立跨语言与平台通道单一权威真源（SSOT）+ 契约对账测试**：
   - Dart 侧统一由 `PlatformChannels` 定义全部 `MethodChannel` 名称，并与 Android 原生源码、通知渠道策略、时间窗策略及 Supabase SQL 迁移常量通过静态契约单测实时双向核对，取代高侵入性的代码生成工具链。
3. **测试支撑层与可执行用例物理分离**：
   - 共享测试替身与合成夹具统一沉淀至 `test/support/`，严禁任何 `*_test.dart` 引入其他 `*_test.dart`；对历史版本号命名测试文件实施冻结棘轮（只减不增）。

## 备选方案与取舍（Alternatives Considered）

- **备选方案 A：拆分为多个独立 Dart/Flutter Melos 子包（Multi-package Monorepo）**
  - *放弃原因*：当前应用为单一 Android 宿主工程，拆成 5–6 个 `pubspec.yaml` 会显著拖慢 Windows 中文路径与 ASCII 镜像构建同步（`run_android_tests.py`）、增加锁文件维护摩擦；使用单包内分层目录 + `<300ms` 的 `architecture_guard_test.dart` AST/导入图门禁即可获得同等的编译期/测试期隔离保证，且总复杂度最低。
- **备选方案 B：引入 Pigeon 代码生成替代全部 MethodChannel**
  - *放弃原因*：现有后台提醒租约、验证浏览器与备份桥接包含精细的异步线程编排（`reminderExecutor` / `leaseExecutor`）与向后兼容错误码契约；全量重写为生成代码风险高且收益有限，通过 `PlatformChannels` 集中注册 + 跨语言契约单测即可零风险锁死一致性。

## 后果（Consequences）

- 新增或修改任何领域模型不再隐式拉起网络解析器或存储协调器，Agent 并行修改不同模块时的冲突半径收敛到单一职责目录。
- 任何违反分层方向、引入循环依赖、新增未对齐通道常量或新增版本号快照测试文件的改动，均会在本地快检与 CI 的毫秒级单测中立即报红阻断。
