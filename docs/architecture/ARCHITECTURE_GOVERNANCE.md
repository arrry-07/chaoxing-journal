# 架构治理台账

## 目的与事实边界

本文记录架构治理任务中的源码核实结果、候选问题、已完成批次和后续任务池。`docs/architecture/ARCHITECTURE.md` 负责稳定的架构导航，领域不变量由对应 ADR 和源码维护，本文不复制那些事实。`2.11.0+182` 的生产回退校正见 ADR-0021。

本轮基线是 `dev` 的 `4b440fa9f29f283157d97c8d859ef8974fca3810`。治理工作在独立的 architecture-governance worktree 中进行。主工作区的未跟踪目录和其他 worktree 不属于本轮写入范围。

## 已核实的系统地图

### 技术栈与模块

| 模块 | 事实 | 主要所有权 |
| --- | --- | --- |
| `local_app` | Flutter 应用、Dart 领域控制器、SharedPreferences 仓储、Pigeon 桥和 Android 宿主 | 交互编排、状态投影、本机持久化和平台接入 |
| `journal_core` | 纯 Dart 领域模型、时间信任、排序、提醒策略和合并规则 | 不依赖 Flutter 的业务规则 |
| `journal_data` | 纯 Dart 仓储接口、存储异常和契约测试套件 | 数据访问接口与行为契约 |
| `chaoxing_client` | 纯 Dart 学习通会话、传输、课业、考试和解析客户端 | 学习通协议和外部数据入口 |
| `campus_client` | 纯 Dart 长沙理工校园协议客户端 | 校园协议、认证和校园数据入口 |
| `scripts` | Python 门禁、发布、Android 测试和仓库安全脚本 | 工程流程与可执行约束 |
| `.github/workflows` | CI、分发和站点联动 | 远端验证与发布编排 |
| `supabase/migrations` | 云同步 RPC、鉴权、限流、密文和历史窗口 | 服务端数据契约 |
| `references/xuexitong-cli` | 只读上游协议参考 | 参考资料，不参与构建 |

基线跟踪文件共 1,298 个。Dart 579 个，约 305,859 行。`local_app/lib` 有 177 个文件，约 100,592 行。Android Kotlin 共 95 个文件，约 31,886 行。仓库还包含 198 个 Flutter 测试文件和 4 个纯 Dart 包的测试套件。

### 包依赖方向

依赖方向保持单向。

```text
journal_core
    ↑
journal_data        chaoxing_client        campus_client
    ↑                    ↑                     ↑
    └────────────────────┴─────────────────────┘
                         local_app
```

源码和 `pubspec.yaml` 核实到的约束如下。

- 四个纯 Dart 包不依赖 Flutter、`flutter_test` 或 Android 插件。
- `journal_data`、`chaoxing_client` 和 `campus_client` 只向 `journal_core` 依赖仓内业务包。
- `local_app` 通过包接口依赖四个纯 Dart 包。
- `architecture_guard_test.dart` 对纯包依赖 DAG、Flutter 依赖禁入和 `local_app/lib` 文件级循环依赖执行检查。

### `local_app` 分层与允许的接缝

| 层 | 主要职责 | 当前稳定接缝 |
| --- | --- | --- |
| `bootstrap` | 生产装配和依赖注入 | 向 `domain`、`services`、`local` 和 `platform` 注入具体实现 |
| `domain` | 领域控制器和状态所有权 | 通过 `scope` 暴露窄接口，通过协作 hooks 连接其他领域控制器 |
| `features` | 页面和交互 | 通过 `domain/scope` 读取状态，通过 `app` 使用设计系统和通用交互组件 |
| `app` | 应用壳、设计系统、动效、版本和伴生角色 | `Journal`、`JournalPalette`、`Journal` 内的布局与通用组件、`ClawdCompanionController` |
| `services` | 外部服务编排、通知、备份、更新和后台网关 | 通过 `local` 仓储实现、`platform` 生成通道和纯 Dart 规则交互 |
| `local` | SharedPreferences 仓储和恢复状态机 | `journal_data` 仓储接口、`StorageKeyRegistry` 和 `ScopedPrefDriver` |
| `platform` | Pigeon 生成通道和平台凭据 | `pigeons/` schema 生成的强类型接口 |
| `models` | 受控模型和序列化 | 只允许模型内部依赖 |

源码依赖扫描得到的主要跨层边如下。它们是已有 ADR 明确允许或由装配职责导致的边，暂不当作违规。

- `features → app` 143 条，主要指向 `app/journal.dart` 的设计系统入口。
- `features → domain/scope` 37 条，页面通过窄接口读取领域投影。
- `domain → services` 38 条，主要集中于 `JournalControllers` 和协作 hooks。
- `bootstrap → local` 7 条，属于生产装配。
- `services → local` 4 条，属于仓储实现接缝。
- `services → platform` 11 条，属于平台通道接入。

### 状态所有权

| 业务状态 | 权威所有者 | 对外读取方式 | 持久化或外部接缝 |
| --- | --- | --- | --- |
| 登录账号、会话代次、恢复围栏 | `SessionController` | `SessionAuthActions` 和 `SessionContext` | `AccountSessionRepository`、凭据平台接口 |
| 课业同步、课业快照、同步报告和返回检查 | `SyncController` | `SyncStatusFeed`、`HomeCourseworkFeed` | `CourseworkRepository`、`SyncMetadataRepository`、`chaoxing_client` |
| 个人待办、笔记、课程偏好和课程目录投影 | `PersonalController` | `HomeCourseworkFeed`、`CourseCatalogActions`、`ManualNotebookActions` | `PersonalStateRepository`、`journal_core` 规则 |
| 提醒设置、健康、历史和后台检查状态 | `ReminderController` | `ReminderSettingsActions` | `ReminderSettingsRepository`、`NotificationLedgerRepository`、Pigeon 和 SQLite |
| 显示偏好 | `DisplayPreferencesController` | `DisplayPreferencesActions` | `DeviceSettingsAndFenceRepository` |
| 待办云同步状态和云端冲突 | `CloudSyncController` | `CloudSyncActions` | 云同步引擎、`CloudSyncRepository`、Supabase RPC |
| 校园绑定和校园数据 | `CampusController` | `JournalScope` 的校园接口 | `CampusCacheRepository`、`CampusCredentialsHostApi`、`campus_client` |
| 更新检查与忽略版本 | `AppUpdateController` | 更新相关页面接口 | `AppUpdateService`、设备设置和原生安装接口 |
| 页面可见投影与窄接口装配 | `JournalControllers` | `JournalScope` 八组接口 | 只做组合和事件转发，不拥有底层存储 |

### Single Source of Truth 清单

| 概念 | 权威来源 | 机器约束 |
| --- | --- | --- |
| SharedPreferences 物理键和动态前缀 | `journal_data` 的 `StorageKeyRegistry` | 架构守卫、调试期断言和运行时键子集测试 |
| Flutter 与 Android 平台通道 | `local_app/pigeons/*.dart` | `verify_pigeon_freshness.py` 和架构守卫 |
| 领域错误类型和展示文案 | `domain_errors.dart` 及各领域错误文件 | Dart 类型系统和领域测试 |
| UI 色板、字体、间距、圆角和动效 | `app/journal.dart`、`journal_tokens.dart`、`journal_motion.dart` | `ui_design_system_guard_test.dart` 和棘轮检查 |
| 更新源环境配置 | `journal_core` 的 `BuildEnvConfig` | `fromEnvironment` 集中化守卫 |
| 纯领域排序、截止时间和提醒策略 | `journal_core` 服务与模型 | 纯 Dart 测试和 Flutter 架构守卫 |
| 云同步 RPC 与服务端字段 | Supabase migration | migration 测试、契约测试和架构守卫 |
| 本地门禁编排 | `scripts/verify_local_gate.py` | `scripts/test_justfile.py` 和 CI 调用方 |

## 规范偏离与复杂度清单

### 已完成

| 编号 | 问题 | 处理 | 证据 |
| --- | --- | --- | --- |
| GOV-001 | `Justfile` 使用已经删除的 `--quick`，完整 recipe 依赖错误的默认 quick 模式 | 迁移两个真实 recipe 到 `verify_local_gate.py --mode quick/full`，删除旧调用并添加契约测试 | `88357517dd8ccbb166c0e4365b469a67248f149b`、ADR-0013 |
| GOV-002 | 三个页面复制 Clawd cameo 的滚动、RenderBox 测量和资源生命周期 | `2.10.0` 的生产拆分在 `2.11.0` 回退，当前保留原有实现。后续若重新抽取，必须先完成真实首页和数据链路验收 | ADR-0014 为历史提案；ADR-0021；回退候选定向回归 |
| GOV-004 | `JournalControllers` 将 8 个 scope adapter 与装配根放在同一文件，形成约 1,000 行高冲突维护区 | `2.10.0` 的 8 个 `part` 文件生产拆分已回退，当前保留单一实现以恢复稳定行为。重新拆分需另立候选并完成真实调用方迁移与设备验收 | ADR-0015 为历史提案；ADR-0021 |
| GOV-010 | 反馈读取测试清空环境后，合成重定向 handler 仍隐式创建 HTTPS context，完整门禁依赖宿主运行时环境 | 在测试接缝显式注入一次 `TEST_SSL_CONTEXT`，保留敏感环境隔离和生产网络实现不变 | ADR-0016；8 个 Python 测试与 UTC 完整门禁 |
| GOV-009 | `fake_journal_scope.dart` 将 8 组页面契约的 Delegating/Stub 测试实现聚合在约 2,590 行单文件中 | 按 8 个 `JournalScope` 契约拆为 part 文件，每个文件成对承载 Delegating 与 Stub 实现，保留唯一 import 路径和 public helper 名称，并增加物理归属守卫 | ADR-0017；92 个定向测试与 Dart 分析 |
| GOV-007 | `app/journal.dart` 将主题、布局和通用 widget 角色聚合在约 1,304 行设计系统入口中，形成 UI 改动共享冲突区 | `2.10.0` 的主题、布局和 widget 拆分已回退，当前保留 `app/journal.dart` 的已验证实现。新的拆分必须先通过真实首页与升级兼容性验收 | ADR-0018 为历史提案；ADR-0021 |
| GOV-011 | `test_assembler.dart` 将测试存储播种器和 Journal 控制器装配 harness 聚合在约 900 行单文件中，被 137 个测试文件共享 | 保留唯一 import/export 入口，按 fixture role 拆为 `TestStorageSeeder` 和 `JournalTestHarness` 两个 part 文件，并增加物理归属守卫 | ADR-0019；103 个定向测试与 Dart 分析 |
| GOV-003 | `SyncController` 同时编排请求、状态发布、持久化、提醒计划和取消竞态，缺少同一条可读行为证据链 | 完成公共 seam 行为矩阵、三个协调函数依赖闭包和 Deletion Test，锁定成功提交顺序与同账号取消后的晚到响应。确认当前不应拆生产模块，不改变生产实现 | ADR-0020；14 个同步定向测试、PR/main CI 6/6、最终 APK 与设备验收见 `DEV_STATE.md` |

### 待治理任务池

| 优先级 | 编号 | 证据和现状 | 推荐动作 | 风险 |
| --- | --- | --- | --- | --- |
| P1 | GOV-003 | `SyncController` 约 3,271 行，公开操作、后台检查、外部对账、预览投影和同步提交混在一个实现中。现有 `SyncCollaborationHooks` 有 30 余个回调 | 已完成同步行为基线和依赖闭包评估。当前不直接提取生产模块，后续只在证明窄纯决策 seam 能减少调用方知识后再迁移真实调用方。保持 `SyncStatusFeed` 不变 | 高。涉及学习通请求、账号代次、提醒提交和 `9010` 语义 |
| P2 | GOV-005 | `local_assignment_repository.dart` 约 2,682 行，覆盖多个仓储接口、恢复兼容和原子提交。它是 SharedPreferences 9 文件棘轮中的最大实现 | 以仓储契约为 seam，按持久化子域拆内部实现，禁止改变键注册、写租约、恢复副本和 CAS 行为 | 高。涉及存量数据、账号隔离和跨引擎时序 |
| P2 | GOV-006 | `architecture_guard_test.dart` 约 3,012 行，包含依赖 DAG、键注册、Pigeon、测试接缝和多类词法守卫 | 先提取共享扫描器，再按约束类别拆成独立守卫文件。保留一个总入口或 CI 汇总 | 中。守卫本身是工程契约，拆分必须先做等价回归 |
| P2 | GOV-008 | 生产 Dart 代码存在 72 个 `catch (_)`, 分布在更新、日志、通知、恢复、解析和页面 IO 路径。许多是有意的 best-effort 兼容处理 | 按失败语义逐处分类，先给真实失败点补日志或结构化错误，再增加禁止新增无说明 silent catch 的守卫 | 中高。盲目替换会改变容错和升级兼容 |

### 待确认事项

- 是否允许把 `SyncController` 的内部实现拆为多个文件或内部模块。其对外 `SyncStatusFeed` 可以保持不变，但内部协作 hooks 的所有权需要维护者认可。
- 是否继续保留 `SharedPreferences` 作为本地后端。ADR-0008 已明确推迟换引擎，本轮不重开该决策。
- `JournalControllers` adapter 的 part 拆分已回退。后续若要改变装配所有权，需另开 ADR，并先完成真实数据链路与设备验收。

## 验证基线

已运行并通过以下确定性检查。

- `python scripts/check_governance_ratchets.py --print-json`
- `python scripts/check_docs_freshness.py`
- `python scripts/verify_pigeon_freshness.py`
- `python scripts/check_repo_safety.py --worktree`
- `python scripts/test_justfile.py`
- `python scripts/test_verify_local_gate.py`
- `python scripts/check_repo_safety.py --staged`，用于首批提交

GOV-010 修复前，`python scripts/verify_local_gate.py --mode full` 在 `scripts/test_read_feedback_reports.py` 的 HTTPS 测试上下文构造处受宿主环境影响。修复后在独立进程设置 `TZ=UTC` 的条件下运行 `python -B -X utf8 scripts/verify_local_gate.py --mode full --flutter-timeout 900 --concurrency 2`，全量门禁通过，Flutter 测试 `2746` 个全部通过，另有 `1` 个既有跳过项，退出码为 `0`。`test_read_feedback_reports.py` 的 8 个测试也在完整流程中通过。

该批次只修复测试接缝。生产 `scripts/read_feedback_reports.py`、凭据校验、重定向策略和真实网络行为均未修改。测试的 `clear=True` 环境隔离保留为防回归约束，合成 handler 必须显式持有测试 context，详见 ADR-0016。

GOV-009 的行为基线包含 5 个代表性 widget/navigation 测试文件，共 `91` 个测试。拆分后同一组测试与新增物理归属守卫共 `92` 个通过，`dart analyze lib test` 无问题。随后在独立 `TZ=UTC` 进程中完成完整门禁，Flutter `2747` 个测试全部通过，另有 `1` 个既有跳过项。调用方继续导入 `support/fake_journal_scope.dart`，没有新增平行测试夹具或公开接口。

GOV-007 的行为基线覆盖 UI 设计系统、字体角色、动效和代表性布局，共 `66` 个测试。迁移后同一组测试与新增物理归属守卫共 `67` 个通过，`dart analyze lib test` 无问题。随后在独立 `TZ=UTC` 进程中完成完整门禁，Flutter `2748` 个测试全部通过，另有 `1` 个既有跳过项。`app/journal.dart` 仍是 116 个调用方的唯一 import 入口，主题值和视觉参数未变。

GOV-011 的行为基线覆盖应用壳、路由、同步状态、云同步和仓储契约，共 `102` 个测试。拆分后同一组测试与新增物理归属守卫共 `103` 个通过，`dart analyze lib test` 无问题。随后在独立 `TZ=UTC` 进程中完成完整门禁，Flutter `2749` 个测试全部通过，另有 `1` 个既有跳过项。两个测试 fixture class 的 public API、存储播种语义和 assembly 语义保持不变。治理棘轮 allowlist 同步登记两个 part 路径，raw seeding 指标保持原有 `0/29` 基线。

GOV-003-B0 建立了同步行为矩阵。成功路径断言 `state running → request start/finish → reminder pending → merge → sync timestamps → success report → reload journal → reminder plan → idle success` 的相对顺序。同账号取消路径断言取消发生在请求结束前，晚到响应完成后不再 merge、应用提醒计划或写 success report，同时保留 cancelled report。账号切换晚到响应继续由既有 `sync_controller_test.dart` 覆盖，本批不复制该夹具。提交后依赖审查显示 `_syncForTrigger`、`_performCoordinatedSync` 和 `_syncAssignmentsBody` 分别绑定并发状态、会话租约与 35 个控制器私有成员，当前抽取会形成宽 façade，未建立生产 seam。

本轮完整收口已修复架构导航的 `v2.9.0` 基线指针，并从上游 `DanMo661/xuexitong-cli` 恢复只读参考文档缺失的 `shot_t0.png`、`shot_t1.png`、`shot_t2.png`、`shot_d0.png` 和 `shot_d2.png`。文档新鲜度检查不再报告这两类 warning。

`2.11.0` 回退校正恢复了 `v2.9.0` 的首页、控制器和页面生产文件，删除了 `2.10.0` 引入的 Clawd 几何、scope adapter、设计系统拆分文件。回退候选的生产文件与 `v2.9.0` 逐字节一致，版本元数据除外。`TZ=UTC flutter test --no-pub` 通过 `2747` 个测试，另有 `1` 个既有跳过项。

## 批次记录

| 批次 | 提交 | 范围 | 状态 |
| --- | --- | --- | --- |
| 1 | `88357517dd8ccbb166c0e4365b469a67248f149b` | Justfile 门禁入口和入口契约测试 | 已提交，定向测试通过，完整门禁受 SSL 环境问题阻断 |
| 2 | GOV-002 | `ClawdCameoAnchorController`、三页调用方、几何契约测试和 ADR-0014 | 已完成验证，随本批检查点提交，SHA 由任务状态记录 |
| 3 | GOV-004 | `JournalControllers` 的 8 个 part 文件、物理归属守卫和 ADR-0015 | 已完成验证并提交，SHA 由任务状态记录 |
| 4 | GOV-010 | 反馈读取测试的显式 HTTPS context、ADR-0016 和全量门禁复核 | 已完成验证，独立提交由任务状态记录 |
| 5 | GOV-009 | `fake_journal_scope.dart` 的 8 个契约 part 文件、物理归属守卫和 ADR-0017 | 已完成验证并提交，SHA 由任务状态记录 |
| 6 | GOV-007 | `app/journal.dart` 的主题、布局和 widget part 文件、物理归属守卫和 ADR-0018 | 已完成验证并提交，SHA 由任务状态记录 |
| 7 | GOV-011 | `test_assembler.dart` 的 seeder/harness part 文件、物理归属守卫、ADR-0019 和棘轮 allowlist | 已完成验证并提交，SHA 由任务状态记录 |
| 8 | GOV-003-B0 | `sync_behavior_baseline_test.dart`、ADR-0020、同步行为矩阵和协调函数依赖闭包评估 | 已完成验证并提交；当前不提取生产协调模块，下一步寻找窄纯决策 seam |
| 9 | GOV-002/GOV-004/GOV-007 rollback | ADR-0021、回退 `2.10.0` 生产拆分、版本 `2.11.0+182` 回退修复候选 | 已完成本地恢复与 UTC 全量测试，待正式发布验收 |

后续批次必须先补行为基线，再完成真实调用方迁移、删除被替代实现、运行受影响测试并独立核对。只增加新接口或新目录而不迁移调用方的改动不进入本表。
