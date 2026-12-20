# ADR-0014：Clawd 伴生角色几何测量的标准接缝

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0002](0002-enforceable-architecture-and-test-seam-hygiene.md)、[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md)

## 背景

`calendar_screen.dart`、`profile_screen.dart` 和 `stats_screen.dart` 各自持有同一组 `GlobalKey`、`ScrollController`、滚动偏移 `ValueNotifier` 和 Clawd cameo 锚点 `ValueNotifier`。三页还重复了 RenderBox 有效性检查、标题行与 cameo 底部取最大值、滚动偏移修正、0.5 像素变更阈值、post-frame 测量和资源释放。

页面之间真正变化的是 Clawd 页面快照、业务状态和布局内容。几何资源的生命周期和测量规则属于同一个可复用接缝。重复实现会让坐标修正、滚动阈值或销毁时序的修改扩散到三页。

## 决策

1. 在 `app/clawd_cameo_anchor.dart` 保留唯一的 `ClawdCameoAnchorController` 实现。
2. 该模块拥有三枚布局 `GlobalKey`、一个滚动控制器、滚动偏移和锚点投影，并提供 `measureNow`、`scheduleMeasure` 和 `dispose` 三个行为入口。调用方只负责把 key 和滚动控制器接入自己的布局，以及读取两个 `ValueListenable` 和当前值。
3. 滚动变化、RenderBox 附着与尺寸检查、标题行与 cameo 几何合并、0.5 像素阈值、post-frame 去重和资源释放全部由该模块维护。页面不再复制这些规则。
4. 页面继续拥有 `ClawdPageContextSnapshot`、业务控制器、Clawd 环境同步和视觉布局。该模块不依赖页面领域状态，也不改变气泡的位置计算规则。

## 被否决的方案

- 在三个页面之间继续复制私有方法。它保留了当前重复风险，修改一次规则仍需同步三处。
- 用 mixin 或顶层辅助函数抽取几何计算。资源所有权仍会泄漏到页面，滚动监听和销毁时序不能被统一验证。
- 把页面快照和 Clawd 业务状态一起搬入几何模块。这样会扩大接缝并反转领域状态所有权，违反 `JournalScope` 与领域控制器的既有职责。

## 后果

- 三页共享同一套坐标和滚动生命周期实现，后续修正集中在一个文件。
- 新模块的接口仍需要布局 key 和滚动控制器，这是布局接缝的必要知识。页面不需要了解 RenderBox 检查和 post-frame 调度细节。
- 现有页面测试、架构守卫和新增的几何模块测试共同保护行为。该批不改变 UI 视觉参数或 Clawd 页面业务语义。

## 证据

- `ClawdCameoAnchorController` 的定向测试覆盖滚动偏移、标题行与 cameo 锚点测量、未挂载调用和销毁后的安全调用。
- `calendar_scope_test.dart`、`profile_screen_test.dart` 和 `statistics_screen_test.dart` 共 52 个定向测试通过。
- `dart analyze lib test`、`architecture_guard_test.dart` 和 `ui_design_system_guard_test.dart` 通过。
