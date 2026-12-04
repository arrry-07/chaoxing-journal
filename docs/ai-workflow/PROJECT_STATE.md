# 当前工程状态

<a id="dev-当前迭代进度"></a>

**2.0.0+166** 已冻结，正式包经两台设备保数据覆盖和 GitHub 草稿回下载核验。原注解 Tag 的自动运行和手动重跑均遇到 CI 浅检出引用冲突，发布保留在草稿。此前候选已通过隔离双端复测、生产迁移、冒烟和华为强制 Doze，完整首登提速仍待补证。[dev 本地状态](DEV_STATE.md)

## 当前迭代进度（正式版 1.99.0+163）

- **1.99.0+163** 已于 GitHub 与 Gitee 双渠道发布（`latest`），交付系统性架构降熵、课程中心路由与云同步页刷新修复、跨账号隔离及原生加固；主 MuMu、华为保数据覆装、MuMu 单次真实刷新与更新检查、成对隔离 AVD 正式包双端云同步及断网合并重置均通过。手动通道为 1.99.0+163（Gitee 主链 + GitHub 备用），稳定通道为 1.95.0+150，官网已同步至 1.99.0。[正式验收记录](../reviews/2026-12-03-v1.99.0-架构降熵稳定性修复与发布提速正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)

- 本轮复盘记录了 Windows 嵌套引号致 `TZ=UTC` 失效、JDK 17 显式固定、GitHub Actions 降级应急与 Gitee 240s 熔断。[发布复盘与防再犯清单](../reviews/2026-12-03-v1.99.0-发布复盘与防再犯清单.md)

## 最近 2 个正式发布版本

- **1.99.0+163（2026-12-04）**。单次冻结 PR #89 合入 `05f32f1`，Tag 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.99.0)
- **1.98.0+161（2026-12-03）**。冻结 PR #87 合入 `a8b1b60`，Tag 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.98.0)

## 待补证与按需入口

- 多校课程列表（含畅享 70X）、自然 `9010`、作业改期、`completeTime`、自然后台投递与长期定时保活仍需补证。后续按反馈台账推进设备实测与 FB-015 后续范围。[反馈台账](../待处理体验反馈.md) · [路线图](../ROADMAP.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
