# ADR-0017：按 JournalScope 契约拆分测试夹具

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0015](0015-split-journal-scope-adapters-by-cohesion.md)

## 背景

`test/support/fake_journal_scope.dart` 约有 2,590 行。它同时定义 `TestJournalScope`、`StubJournalScope`、8 个 `Delegating*` 实现和 8 个私有 `_Stub*` 实现。8 组实现分别对应 `JournalScope` 的稳定契约，却共用一个高冲突文件。约 130 个测试直接导入该文件，改变物理路径会放大调用方迁移成本。

## 决策

1. 保留 `fake_journal_scope.dart` 作为唯一 import 入口，所有现有调用方和 public helper 名称保持不变。
2. 根文件继续持有导入、通用 pulse helper、`TestJournalScope` 和 `StubJournalScope` 的装配与状态。
3. 8 个 part 文件分别对应 Session、Display、Sync、Reminder、CloudSync、Home、CourseCatalog 和 ManualNotebook 契约。每个文件同时承载该契约的 `Delegating*` 与私有 `_Stub*` 实现。
4. 所有 part 文件使用 `part of 'fake_journal_scope.dart';`，不新增 import、公开接口、转发层或新的测试夹具体系。
5. `fake_journal_scope_guard_test.dart` 锁定 part 声明顺序和 class 物理归属，防止契约 pair 回流根文件或在错误文件复制。

## 被否决的方案

- 为每个契约建立新的 import 文件。它会迫使约 130 个测试迁移路径，并形成新的装配入口。
- 将 Delegating 与 Stub 实现拆到两套目录。这样同一契约的测试接缝会被分散到两个维护位置，增加查找成本。
- 按方法或字段继续细拆。它会把一个稳定契约切成多个浅文件，降低可读性而不减少接口复杂度。

## 后果

- 每个 `JournalScope` 契约获得独立的物理维护范围，适合按契约分配并行 Agent 的写入归属。
- 测试调用方、生命周期、状态所有权和运行时行为保持不变。
- Dart `part` 仍然是一个 library 级编译单元，不能代替独立接口或独立 package。未来若需要改变测试夹具接口，必须另开迁移决策。

## 证据

- GOV-009 迁移前的 5 个代表性测试文件共 `91` 个测试通过。
- 迁移后同一组测试加物理归属守卫共 `92` 个测试通过。
- `dart analyze lib test` 通过。
