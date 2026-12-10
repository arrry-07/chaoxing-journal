# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.7.0+178）

- **2.7.0+178** 已在 GitHub 公开为 latest，Gitee 稳定与手动双清单均为 `2.7.0+178`（Gitee 镜像主链 + GitHub 备用链，两处匿名完整下载与官网 `release.json` 一致）。完成问题 b（多账号异常切号恢复重设计 Phase 1 + Phase 2）：Policy 1A/2A、`W0`–`W9` 前向隔离、登出 `retained_` 围栏与非字符串容错、云同步双引擎三阶段回退对账、Stage 7/8 夜间个人日程守门及云同步页单槽移除 UI。经 Codex Astra + Gemini 4 Neon 跨厂商复审 `PASS`、23/23 同块严格变异与 4 道 SHA 门禁全绿、MuMu 保数据覆装（含浅/深主题、云同步健康态与公网「检查更新」）及隔离 AVD（`2.4.0→2.7.0` 公网应用内下载与系统安装器升级、校园页及 `run-as` 真实 XML `<int>` 归档/登出围栏冷启隔离）验证，17 张终版原图质检 `PASS`（华为真机未连接已单列）。[正式验收记录](../reviews/2026-12-09-v2.7.0-多账号异常恢复重设计正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录 Windows UCRT IANA 时区回退改 POSIX 强断言、单点变异同 `[E]` 块栈帧校验、方案 A 跨厂商深审闭环及独立视觉 QA 拦截浅/深主题缺口四项防再犯。[发布复盘](../reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- 原 `2.5.0` 验收与复盘已滚动归档；P0.0 主仓已物理搬迁至英文路径 `D:\codex\chaoxing-journal`，`v2.7.0+178` 收口 PR #111/#112/#113 已全部合入（`main == dev`），且全仓文档系统、`ADR-0012` 与 Archify 架构图均已同步至 `v2.7.0` 终态，当前阶段迭代彻底收尾。

## 最近 2 个正式发布版本

- **2.7.0+178（2026-12-09）**。冻结 PR #110 合入 `a62ba596`，附注 Tag `v2.7.0`（`785536d1`）与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.7.0)
- **2.6.0+177（2026-12-08）**。冻结 PR #108 合入 `f5394b57`，附注 Tag `v2.6.0`（`b4c5ad7a`）与正式包绑定该提交。[正式验收记录](../reviews/2026-12-08-v2.6.0-工程治理终态正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.6.0)

## 待补证与按需入口

- 华为真机补验、长理功能入口便捷化、11–16 节真机样本、桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
