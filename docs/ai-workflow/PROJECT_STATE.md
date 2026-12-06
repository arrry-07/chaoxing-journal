# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 2.3.0+173）

- **2.3.0+173** 已在 GitHub 与 Gitee 公开，官网已同步。修复长沙理工 WebVPN 代理版 CAS 认证与 `encrypt.js` AES-128-CBC 加密、401 错误映射与 `307/308` 重定向护栏、电控复合楼栋/房间值、大物实验单页分页与防截断、MOOC 空作业课程严检总数，并补齐并发 `gradeDetail()` 代次守卫（核销 2.2.0 顺延 P2）；全部 7 项校方真实在线接口与活跃会话复用已完成真号端到端实测通过。原签正式包经 MuMu 与华为真机双端保数据覆盖及 8 张原图质检 `PASS`，GitHub/Gitee 公网匿名完整下载与官网 `release.json` 字节数及 SHA-256 一致。手动通道为 **2.3.0+173**（Gitee 国内主链、GitHub 备用），稳定通道维持 **1.95.0+150**。[正式验收记录](../reviews/2026-12-06-v2.3.0-长理校园真实在线协议修复与并发成绩守卫正式发布验收记录.md) · [dev 本地状态](DEV_STATE.md)
- 复盘记录 WebVPN/CAS 实网偏差与 OpenSSL 金标向量、外部接口空页/分页声明严检、异步明细代次守卫及 Windows PowerShell 独立脚本防转义四项总结。[发布复盘](../reviews/2026-12-06-v2.3.0-发布复盘与防再犯清单.md)
- 正式包与注解 Tag `v2.3.0` 绑定冻结 PR #100 合入 `main` 的 `f578dc2d`；原 `2.1.0` 验收与复盘已滚动归档。

## 最近 2 个正式发布版本

- **2.3.0+173（2026-12-06）**。冻结 PR #100 合入 `f578dc2d`，Tag 与正式包绑定该提交。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.3.0)
- **2.2.0+171（2026-12-06）**。冻结 PR #98 合入 `7254af6b`，Tag 与正式包绑定该提交。[正式验收记录](../reviews/2026-12-06-v2.2.0-长理校园服务云同步与首页精修正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)

## 待补证与按需入口

- 桌面小组件拖拽、完整首登提速、自然 Doze、其余 OEM 投递、多校课程列表与自然 `9010` 按台账推进；手动通道观察一周后再议稳定晋升。[反馈台账](../待处理体验反馈.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
