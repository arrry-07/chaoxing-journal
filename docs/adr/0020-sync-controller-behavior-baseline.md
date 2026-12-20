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

## 结果与下一步

- 新增 `sync_behavior_baseline_test.dart` 后，`sync_behavior_baseline_test.dart`、`sync_controller_test.dart` 和 `sync_commit_order_test.dart` 共 `14` 个定向测试通过。
- `dart analyze lib test` 通过。
- 当前矩阵证明了可观察的行为顺序，但还没有证明可安全提取独立生产协调模块。下一阶段应先比较 `_syncForTrigger`、`_performCoordinatedSync` 和 `_syncAssignmentsBody` 的依赖闭包，再决定是否存在深模块 seam。
