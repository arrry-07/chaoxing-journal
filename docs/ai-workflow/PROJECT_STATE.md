# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.6.0+177）

- **2.6.0+177** 已在 GitHub 公开为 latest，Gitee 稳定与手动双清单均为 2.6.0+177（Gitee 镜像主链 + GitHub 备用链），两处匿名完整下载 APK 与官网 `release.json` 一致。完成 Route A 工程治理终态收口：P2 声明式 `StorageKeyRegistry` 与存储收口、P3 领域控制器去上帝类、P4 全量 11 通道 / 88 方法 Pigeon 27.3.0 化（含 `HeadlessWorkerShutdownCoordinator` 与 7 文件单锁 `ReminderDatabase` 拆分）、P5 ADR-0007–0011/棘轮封顶/架构图刷新。原签正式包经华为真机、MuMu 保数据覆装、隔离 AVD `2.4.0→2.6.0` 直升与 11 类 Android 仪器测试（82/82）验证，12 张终版原图质检 `PASS`。[正式验收记录](../reviews/2026-12-08-v2.6.0-工程治理终态正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录本地 `pigeons/` 分析缺口对齐 CI、跨厂商复审拦截并发竞态与测试接缝、视觉 QA 纠偏测试按钮误点及 `main` 祖先回并四项防再犯。[发布复盘](../reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- 原 `2.4.0` 验收/复盘、已完工治理方案与 P3 交接单已滚动归档；问题 b 独立分支（`b5bd70cd`）与 P0.0 英文路径搬迁留待后续专项处理。

## 最近 2 个正式发布版本

- **2.6.0+177（2026-12-08）**。冻结 PR #108 合入 `f5394b57`，附注 Tag `v2.6.0`（`b4c5ad7a`）与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.6.0)
- **2.5.0+176（2026-12-08）**。冻结 PR #106 合入 `8988fdef`，附注 Tag `v2.5.0` 与正式包绑定该提交。[正式验收记录](../reviews/2026-12-08-v2.5.0-工程治理正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.5.0)

## 待补证与按需入口

- 长理功能入口便捷化、11–16 节真机样本、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
