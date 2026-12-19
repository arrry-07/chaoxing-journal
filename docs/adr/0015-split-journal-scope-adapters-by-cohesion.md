# ADR-0015：按契约职责拆分 JournalControllers 的 scope adapter

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md)

## 背景

`JournalControllers` 同时承担领域控制器装配、19 阶段恢复流程、快照投影、错误汇总和 8 个 `JournalScope` adapter。8 个 adapter 从文件中段延伸到末尾，约占 1,000 行。它们各自实现一个稳定契约，内部只持有同一个 `JournalControllers` 根对象，却和装配流程混在同一物理文件中。

单文件实现保持了私有字段可见性，却让页面契约的局部修改和根装配修改共享同一个冲突区域。按 adapter 职责分文件能够改善维护局部性和 Agent 的写入归属，同时保留 Dart library 级的私有可见性。

## 决策

1. `JournalControllers` 保留装配、恢复、快照构建、错误汇总和生命周期管理。
2. 8 个私有 adapter 分别放入同目录的 `part` 文件。文件按 `Session`、`Display`、`Sync`、`Reminder`、`CloudSync`、`Home`、`CourseCatalog` 和 `ManualNotebook` 契约命名。
3. 所有 part 文件使用 `part of 'journal_controllers.dart';`。它们继续访问根对象的私有成员，不新增公开类型、转发接口或依赖方向。
4. `architecture_guard_test.dart` 锁定每个 adapter 类只存在于指定 part 文件，防止后续维护重新把 adapter 聚合回根文件。

## 被否决的方案

- 保持 2,000 多行单文件。它继续把 8 个独立契约的维护冲突集中到装配根。
- 将 adapter 改成独立公开接口文件。它会扩大模块接口并制造不必要的公开类型，现有 `JournalScope` 已经是对页面的稳定接口。
- 为每个 adapter 新建独立 Dart 包。它会暴露根对象私有状态，增加依赖和装配复杂度，收益不足。

## 后果

- 领域库仍只有一个 `JournalControllers` 接口和一个运行时库，数据流、状态所有权和对外契约不变。
- 每个 scope adapter 获得独立的物理维护范围，适合并行 Agent 分工和局部审查。
- `part` 文件不是独立编译模块，真正的接口隔离仍由 `JournalScope` 契约提供。后续若需要独立实现或改变装配所有权，应重新设计接口并单独记录决策。

## 证据

- `dart analyze lib test` 通过。
- `test/services/test_assembler_contract_test.dart`、`test/guards/architecture_guard_test.dart` 和 `test/app/app_shell_test.dart` 共 25 个定向测试通过。
- 新增架构守卫确认 8 个 adapter 类各自位于指定 part 文件，且不再出现在根文件中。
