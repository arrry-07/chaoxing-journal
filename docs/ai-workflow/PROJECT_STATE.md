# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.2.0+171）

- **2.2.0+171** 已在 GitHub 与 Gitee 公开，官网已同步。交付长沙理工 7 项全 HTTPS 校园服务（独立路由 `/campus`、加密凭据隔离、首页四源混排、日历圆点与 `campus_schedule_v1` 独立提醒）、无感化加密云同步调度与检查点故障恢复副本导出，以及首页置顶全高包边、长按首项完成与华为大字号 2 处折行微调。原签正式包经 MuMu 与华为真机双端保数据覆盖及 10 张实机原图质检通过，GitHub/Gitee 公网匿名完整下载与官网 `release.json` 字节数及 SHA-256 一致。手动通道为 **2.2.0+171**（Gitee 国内主链、GitHub 备用），稳定通道维持 **1.95.0+150**。[正式验收记录](../reviews/2026-12-06-v2.2.0-长理校园服务云同步与首页精修正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录双 SPA 官方脚本提取、Dart 3 `ParallelWaitError` 解包、隐私清理代次驱动跨 Store 重排、`agent-device` 新快照及 Gitee 本机直连补传五项总结。[发布复盘](../reviews/2026-12-06-v2.2.0-发布复盘与防再犯清单.md)
- 正式包与注解 Tag `v2.2.0` 绑定冻结 PR #98 合入 `main` 的 `7254af6b`。**长沙理工 7 项真实校方在线接口待维护者发版后在设备上使用本人账号首登核验**（已完成全套离线夹具、官方 `/plat/` 与 `/charge-app/` 脚本实网提取及双端未绑定态实机核验）。

## 最近 2 个正式发布版本

- **2.2.0+171（2026-12-06）**。冻结 PR #98 合入 `7254af6b`，Tag 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)
- **2.1.0+168（2026-12-05）**。冻结 PR #96 合入 `122bfc81`，Tag 与正式包绑定该提交。[正式验收记录](../reviews/2026-12-05-v2.1.0-全面UI重构与性能升级正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.1.0)

## 待补证与按需入口

- 长沙理工 7 项真实校方在线接口真号首登核验、并发成绩明细低概率写回边界（Astra 顺延 P2）、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进；手动通道观察一周后再议稳定晋升。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
