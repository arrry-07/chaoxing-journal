# ADR-0019：按 fixture role 拆分 test assembler

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0017](0017-split-fake-journal-scope-by-contract.md)

## 背景

`test/support/test_assembler.dart` 约有 900 行，被约 137 个测试文件导入。它同时承载 `TestStorageSeeder` 和 `JournalTestHarness`。前者负责 SharedPreferences、secure storage 和仓储状态播种，后者负责 fake 依赖与 `JournalControllers` 装配。两者职责独立，却共享同一个物理维护区域。

## 决策

1. 保留 `test_assembler.dart` 作为唯一 import/export 入口，所有测试调用方和公开名称保持不变。
2. `test_storage_seeder.dart` 承载 `TestStorageSeeder` 的常量、raw seed、repository seed 和 secure storage seed 逻辑。
3. `journal_test_harness.dart` 承载 `JournalTestHarness` 的 fake 依赖、assembly 方法和独立 controller factory。
4. 两个文件使用 `part of 'test_assembler.dart';`，共享原有 library 作用域，不新增 import、转发层或新的测试 fixture API。
5. `test_assembler_layout_guard_test.dart` 锁定 part 声明和两个 class 的物理归属，防止 fixture role 重新聚合到入口文件。

## 被否决的方案

- 为两个 fixture 建立新的公开 import 文件。它会迫使 137 个测试迁移路径，并制造多个测试装配入口。
- 把 `TestStorageSeeder` 的每个 seed 方法继续拆成多个文件。它会分散存储播种规则，降低测试审查的局部性。
- 将 `JournalTestHarness` 的 factory 方法按领域拆分。它们共享同一 harness 状态和 fallback repository 语义，继续细拆会增加跨文件查找成本。

## 后果

- 存储播种和 controller 装配获得独立的物理维护范围，适合并行 Agent 按 fixture role 修改。
- 测试调用方、导出接口、raw seed 约束和装配行为保持不变。
- Dart `part` 仍然是一个 library 级编译单元。若未来需要独立 fixture package 或独立生命周期，应另行设计接口。

## 证据

- 拆分前代表性应用、路由、同步、云同步和仓储契约测试共 `102` 个通过。
- 拆分后同一组测试与物理归属守卫共 `103` 个通过。
- `dart analyze lib test` 通过。
