# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.10.0+181）

- **2.10.0+181** 为工程稳定性与同步行为基线维护版冻结候选，包含 GOV-003 确定性测试矩阵、架构导航基线、参考资产修复和 CI 测试稳定化。正式 Tag、Release、Gitee 索引和官网状态将在 Stage 2 验证后回填。[dev 本地状态](DEV_STATE.md)
- 复盘记录 D 盘临时目录及时回收与 AVD 早停、`shutil.which` 解析 `.bat` 与 `window_dump.xml` 回退、`v2.8.0` 弹窗公网自然首验及清理 `pub get` 附带 iOS 改动四项防再犯。[发布复盘](../reviews/2026-12-13-v2.9.0-发布复盘与防再犯清单.md)
- 原 `2.7.0` 验收与复盘已滚动归档至 `docs/archive/reviews/`，当前阶段发版彻底收口。

## 最近 2 个正式发布版本

- **2.9.0+180（2026-12-13）**。冻结 PR #129 合入 `3479269a`，附注 Tag `v2.9.0`（`2e7106b9`）与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.9.0)
- **2.8.0+179（2026-12-11）**。冻结 PR #122 合入 `eef913ca`，附注 Tag `v2.8.0`（`78f845da`）与正式包绑定该提交。[正式验收记录](../archive/reviews/2026-12-11-v2.8.0-更新弹窗升级与固定时钟加固正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.8.0)

## 待补证与按需入口

- 华为真机补验、长理功能入口便捷化、11–16 节真机样本、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
