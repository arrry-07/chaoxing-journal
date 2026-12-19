# ADR-0018：按职责拆分 Journal 设计系统入口

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0015](0015-split-journal-scope-adapters-by-cohesion.md)

## 背景

`app/journal.dart` 约有 1,304 行，同时承载主题基础类 `Journal`、主题扩展 `JournalPalette`、布局工具 `JournalLayout` 和 `JournalTabTitleScale`、`JournalHeading`、`CourseMark` 三个通用 widget 角色。约 116 个 lib/test 文件通过同一入口使用这些公开类型。设计系统职责稳定，却共享一个物理维护区域。

## 决策

1. 保留 `journal.dart` 作为唯一 import/export 入口，所有调用方和公开类型名称不变。
2. `journal_theme.dart` 承载 `JournalRadius`、`Journal` 和 `JournalPalette`，保持主题常量、字体角色和颜色投影在同一实现中。
3. `journal_layout.dart` 承载 `JournalLayout` 的布局断点、间距和动效读取规则。
4. `journal_widgets.dart` 承载 `JournalTabTitleScale`、`JournalHeading`、`courseIconFor`、`_courseIconRules` 和 `CourseMark`。
5. part 文件使用 `part of 'journal.dart';`，不新增 import、转发层、公开接口或设计系统实现。
6. `journal_module_layout_guard_test.dart` 锁定 part 声明和类型、课程图标规则的物理归属，防止职责重新聚合到根文件。

## 被否决的方案

- 为主题、布局和 widget 建立新的公开 import 文件。它会迫使 116 个调用方迁移路径，并制造多个设计系统入口。
- 将 `JournalPalette` 的字段和颜色规则继续拆成多个文件。它会分散同一主题扩展的语义，降低颜色与字体规则的局部可读性。
- 仅按代码行数搬迁而不设置职责守卫。这样无法阻止后续修改重新聚合到根文件。

## 后果

- UI 设计系统获得主题、布局和 widget 三个清晰的物理维护范围，适合并行 Agent 按职责修改。
- 公开契约、import 路径、主题值、视觉参数和运行时行为保持不变。
- Dart `part` 仍然是一个 library 级编译单元。若未来需要独立替换设计系统实现，应另行设计接口和迁移方案。

## 证据

- 拆分前代表性设计系统与布局测试共 `66` 个通过。
- 拆分后同一组测试与物理归属守卫共 `67` 个通过。
- `dart analyze lib test` 通过。
