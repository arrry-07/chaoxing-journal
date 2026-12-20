# ADR-0021：回退 v2.10.0 生产架构拆分

- 状态：已采用
- 日期：2026-12-20
- 适用版本：`2.11.0+182`

## 背景

`2.10.0+181` 发布后出现首页布局变形、课程数据不可见和核心数据链路异常反馈。该版本在 `Clawd` 伴侣几何、`JournalControllers` scope adapter 和 `Journal` 设计系统三个生产区域进行了集中拆分。现有发布前测试覆盖了结构、顺序和静态约束，却没有覆盖真实账号首页与后端数据链路的完整升级验收。

## 决策

从 `v2.10.0` 的最终 `main` 恢复以下生产文件到 `v2.9.0` 已发布实现，并删除本次拆分新增的生产文件：

- `app/journal.dart`
- `domain/journal_controllers.dart`
- `features/calendar_screen.dart`
- `features/profile_screen.dart`
- `features/stats_screen.dart`
- `app/clawd_cameo_anchor.dart`
- `app/journal_layout.dart`
- `app/journal_theme.dart`
- `app/journal_widgets.dart`
- `domain/journal_controllers_*_scope.dart`

回退包使用 `2.11.0+182`。版本名和构建号递增是 Android 覆盖升级的必要条件，应用包名、体验签名、本地数据格式和更新协议保持不变。发布说明明确说明这是回退修复版。

`ADR-0014`、`ADR-0015` 和 `ADR-0018` 保留为历史决策记录，当前不再代表生产实现。后续若重新尝试这些拆分，必须先补真实数据链路、首页布局、存量覆盖安装和多设备验收，再单独进入候选发布。

## 验证

- 回退后的生产文件与 `v2.9.0` 对应文件逐字节一致，版本元数据除外。
- `flutter analyze lib test --no-pub` 通过。
- `TZ=UTC flutter test --no-pub` 通过，`2747` 个测试通过，`1` 个既有跳过项。
- APK、设备覆盖安装和公开发布结果记录在对应的 `2.11.0` 验收记录中。

## 影响

已经安装 `2.10.0+181` 的用户不能安装低版本 `2.9.0+180`。发布 `2.11.0+182` 后，应用内更新检查会将其识别为更高版本，并在更新弹窗中展示回退修复说明。应用没有远程推送能力，因此“通知”依赖用户打开应用后的更新检查和手动检查更新。
