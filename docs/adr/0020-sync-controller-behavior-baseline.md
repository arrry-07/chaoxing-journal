# ADR-0020：SyncController 行为矩阵基线

- **状态**：已采纳（2026-12-20）
- **前置记录**：[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md)

## 背景

`SyncController` 约有 3,271 行，同时负责学习通请求、同步状态投影、持久化提交、提醒计划、取消、账号代次围栏和 `9010` 续接。既有 `sync_controller_test.dart` 与 `sync_commit_order_test.dart` 分别覆盖失败时序和部分提交顺序，但调用请求、状态发布和跨模块副作用的证据分散在不同测试中。

## 本阶段观察 seam

本阶段只通过公共接口观察行为。

| seam | 观察内容 | 当前证据 |
| --- | --- | --- |
| `JournalControllers.syncController.syncAssignments()` | 手动同步成功、取消和最终报告 | 新增矩阵 2 tests，既有取消/提交顺序测试补充 |
| `SyncController.stateListenable` | `running`、`success`、`cancelled` 与 busy 状态发布 | 新增矩阵记录状态转移 |
| `ChaoxingLocalClient.fetchAssignmentsWithOptions` | 请求开始、完成和可控晚到响应 | 测试边界 adapter |
| `CourseworkRepository` / `SyncMetadataRepository` | merge、watermarks、attempt/data timestamp、report、reload | 测试边界 adapter |
| `BackgroundReminderGateway` | pending 标记和 reminder plan 应用 | 测试边界 adapter |

## 决策

1. 先建立行为基线，不修改 `SyncController`、`SyncStatusFeed`、仓储实现或提醒实现。
2. 成功矩阵只断言跨 seam 的相对顺序，不锁定私有函数或具体内部文件结构。
3. 取消矩阵使用同账号的可控晚到响应，断言业务写入和提醒计划被取消围栏阻断，同时允许合法的 cancelled report 持久化。
4. 账号切换晚到响应继续复用现有 `sync_controller_test.dart` 的独立覆盖，避免复制测试夹具和形成第二套事实源。
5. 只有在矩阵稳定后，才评估是否存在能隐藏请求协调复杂度的纯同步协调模块。当前不引入新接口或转发层。

## 行为矩阵

| 场景 | 已断言顺序 | 保留边界 |
| --- | --- | --- |
| 成功 | state running → request start/finish → reminder pending → merge → data timestamp → success report → journal reload → reminder plan → idle success | 具体 timing 数值不属于契约 |
| 同账号取消 | request start → cancel → late response finish，且无 merge、无 reminder plan、无 success report，存在 cancelled report | cancelled report 是当前合法恢复语义 |
| 账号切换晚到响应 | 由既有 `sync_controller_test.dart` 断言取消报告不能越过 session epoch | 本批不重复实现 |

## 依赖闭包评估

基线提交后对三个协调函数做了只读依赖审查，结论是当前不存在可安全直接提取的纯同步协调模块。

| 函数 | 规模与直接依赖 | 评估 |
| --- | --- | --- |
| `_syncForTrigger` | 99 行，直接读写 `_syncInFlight`、`_syncRequests`、`_syncCancelled` 和会话对象，并负责去重、合并等待与 timing | 负责并发入口策略，不能脱离 `SyncController` 的取消和账号代次状态。 |
| `_performCoordinatedSync` | 216 行，直接协调会话快照、租约获取/释放、串行队列、错误发布、版本标记和验证重试 | 这是跨域副作用编排，抽取后需要把会话、租约、状态和 hooks 重新暴露成宽接口。 |
| `_syncAssignmentsBody` | 704 行，直接引用 35 个控制器私有成员，调用 `ChaoxingLocalClient` 29 个成员、仓储 7 个成员、`SyncCollaborationHooks` 8 个回调、会话 5 个成员和同步元数据 2 个成员 | 同时包含请求、课程保存、作业合并、时间戳、水印、报告、reload、提醒前置标记和错误恢复。抽取会形成转发层并泄漏提交顺序。 |

Deletion Test 的结果是，删除一个新建的协调模块后，当前复杂性会以同样的会话门、存储提交和提醒时序扩散回 `SyncController`，而不是消失。当前阶段不拆生产类、不引入 façade 或新的内部接口。后续若继续治理，应先从已捕获的同步结果和现有快照中找一个只返回提交决策的窄纯函数，并用独立值测试证明它减少调用方知识，再考虑迁移真实调用方。

## 结果与下一步

- 新增 `sync_behavior_baseline_test.dart` 后，`sync_behavior_baseline_test.dart`、`sync_controller_test.dart` 和 `sync_commit_order_test.dart` 共 `14` 个定向测试通过。
- `dart analyze lib test` 通过，UTC 完整门禁通过，Flutter `2751` 个测试通过，另有 `1` 个既有跳过项。
- 依赖闭包评估没有找到可安全直接提取的纯同步协调模块。下一阶段入口是寻找只接收不可变同步结果和现有快照、只返回提交决策的窄纯函数，禁止先建立宽 façade 或平行实现。

## 交付闭环

- PR #133 将本阶段变更合入 `main` 提交 `0bd56ebdec0d59baa58042ddf30d2503a39bed04`。PR CI `50567518759` 与 main CI `50568435063` 的 6 个 required checks 均通过。
- 最终主分支构建并核验 `2.9.0+180` 原签双 ABI APK，大小 `73,068,141` B，SHA-256 为 `4ac9fbc690cc0454841cccd91774f371a06999766cc89766a565120335300996`。Huawei CDY-AN00 的 `adb install -r` 保留 `firstInstallTime`，应用启动与主导航冒烟通过。
- 本阶段只包含行为测试、文档与参考资产治理，没有产品版本变化。沿用已存在的 `v2.9.0` Tag/Release，不创建同版本新发布对象。后续模块拆分仍是待确认的独立治理任务。
