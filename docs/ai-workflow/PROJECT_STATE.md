# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.8.0+179）

- **2.8.0+179** 已在 GitHub 公开为 latest，Gitee 稳定与手动双清单均为 `2.8.0+179`（Gitee 镜像主链 + GitHub 备用链，两处匿名完整下载与官网 `release.json` 一致）。完成 FB-019（#121）更新弹窗暖纸圆角主视区与旧客户端首屏友好发布说明、LS-001（#115）与 `ReminderDatabaseMigrationTest` 零点窗固定时钟夹具（`DailyPlanScreen` 可选 `clock` + 20 Dart / 9 Android 测试）及 FB-018（#120）隔离 AVD 取证裁决（维持现状 L1）。沿用 Stage 1 跨厂商复审 `PASS`（Codex Astra + Gemini 4 Neon），本地 UTC `--release` 与 PR/main/Tag CI 全绿，MuMu 保数据浅/深主题覆装与隔离 AVD（`2.6.0→2.8.0` 线上「发现新版本」原图）全过（华为真机未连接已单列）。[正式验收记录](../reviews/2026-12-11-v2.8.0-更新弹窗升级与固定时钟加固正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录无头隔离 AVD `-gpu swiftshader_indirect` 解黑帧、旧客户端 `140–180px` 视窗首屏精简发布说明、PS5.1 独立脚本防剥引号及官网 Pages 队列等待核验四项防再犯。[发布复盘](../reviews/2026-12-11-v2.8.0-发布复盘与防再犯清单.md)
- 原 `2.6.0` 验收与复盘已滚动归档至 `docs/archive/reviews/`，当前阶段发版彻底收口。
- dev 本轮集成候选包含提醒详情隐私核验、提醒历史事务批写及 #128。独立复审、集成验收和顺延项见 [dev 本地状态](DEV_STATE.md)。

## 最近 2 个正式发布版本

- **2.8.0+179（2026-12-11）**。冻结 PR #122 合入 `eef913ca`，附注 Tag `v2.8.0`（`78f845da`）与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.8.0)
- **2.7.0+178（2026-12-09）**。冻结 PR #110 合入 `a62ba596`，附注 Tag `v2.7.0`（`785536d1`）与正式包绑定该提交。[正式验收记录](../reviews/2026-12-09-v2.7.0-多账号异常恢复重设计正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.7.0)

## 待补证与按需入口

- 华为真机补验、长理功能入口便捷化、11–16 节真机样本、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
