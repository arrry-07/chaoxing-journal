# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.5.0+176）

- **2.5.0+176** 已在 GitHub 公开为 latest，Gitee 稳定与手动清单均为 2.5.0+176，使用 Gitee 镜像主链和 GitHub 备用链。两处匿名下载的完整 APK 与官网 `release.json` 一致。交付构建与 CI 拆分、测试装配、界面基础件及 P2 第一部分存储接口与契约测试。原签正式包经 MuMu 和华为保数据覆盖验证。[正式验收记录](../reviews/2026-12-08-v2.5.0-工程治理正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录通知测试日期过期、Windows 实际时区证据和 Git 导出校验。问题 b 按本版授权留待后续修复，详见验收记录。[发布复盘](../reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- **在途 `dev` 治理进度**：P2（C2）已合入 `origin/dev`（`d3319ba2`）并完成 C2 设备证据；P3（`refactor/p3-domain-controllers`，代码 `a2c5b34b`）已完成 `C3.1`–`C3.5` 全部 5 轮跨厂商复审 `PASS` 与三项串行门禁全绿，现按维护者硬停点停在 **C3 设备验收与推 `dev` 前**待续接（未开启 P4/P5/发版）。[P3 交接单](handoffs/2026-12-08-v2.5.1-P3状态层重构收口与续接交接单.md) · [治理方案摘要](../plans/2026-12-07-v2.4.1-工程治理与架构重构执行方案.md)

## 最近 2 个正式发布版本

- **2.5.0+176（2026-12-08）**。冻结 PR #106 合入 `8988fdef`，附注 Tag `v2.5.0` 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.5.0)
- **2.4.0+175（2026-12-06）**。PR #102/#103 合入 `a77bf3a6`，Tag 与正式包绑定该提交。[正式验收记录](../reviews/2026-12-06-v2.4.0-多页视觉周课表升级与更新通道全版本直达正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)

## 待补证与按需入口

- 长理功能入口便捷化、11–16 节真机样本、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
