# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.1.0+168）

- **2.1.0+168** 已在 GitHub 与 Gitee 公开，官网已同步。完成 137/137 项「纸墨·轻陶」全面 UI/UX 重构与流畅度升级（全站浅/深色手记主题与主副页重构、6 处 Sliver 虚拟化与冷启动并行、Android 14+ 预测性返回、宽屏可滚动 `NavigationRail` 及锁色防裁切桌面小组件）。原签安装包经 MuMu 与华为真机双端保数据覆盖及 15 张实机原图质检通过，公网两套下载字节数与 SHA-256 一致。手动通道为 **2.1.0+168**（Gitee 主链、GitHub 备用），稳定通道为 **1.95.0+150**。[正式验收记录](../reviews/2026-12-05-v2.1.0-全面UI重构与性能升级正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录测试替身 `MethodChannel` 隔离、小组件 `110dp` 实测布局测量、宽屏可滚动侧栏测试作用域与 PowerShell 引号防错四项总结。[发布复盘](../reviews/2026-12-05-v2.1.0-发布复盘与防再犯清单.md)
- 正式包与注解 Tag `v2.1.0` 绑定冻结 PR #96 合入 `main` 的 `122bfc81`。本轮收口文档随 `dev` 合入 `main`，仓内无在途方案或有效交接。下阶段方向与观测待办见[路线图](../ROADMAP.md)。

## 最近 2 个正式发布版本

- **2.1.0+168（2026-12-05）**。冻结 PR #96 合入 `122bfc81`，Tag 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.1.0)
- **2.0.0+166（2026-12-04）**。冻结 PR #93 合入 `af81f15c`，Tag 与正式包绑定该提交。[正式验收记录](../reviews/2026-12-04-v2.0.0-正式课业加密同步正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.0.0)

## 待补证与按需入口

- 华为大字号 2 处轻度折行微调、桌面小组件实机多尺寸拖拽、完整首登提速、W6 冷态归因、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进；手动通道观察一周后再议稳定晋升。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
