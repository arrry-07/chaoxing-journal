# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 1.96.0+152）

- **1.96.0+152** 已通过冻结 PR、main 和 Tag CI。MuMu 原签名覆盖保留账号和数据，GitHub 与 Gitee 匿名下载、官网、手动清单均已核对。手动更新使用新版 Gitee 主链和 GitHub 备用，稳定通道为 1.95.0+150。[验收与发布记录](../reviews/2026-11-30-v1.96.0-登录首刷本机完成与飞书诊断正式发布验收记录.md)
- 隔离设备真实账号首登自动扫描全部学期，共 7 门。生产飞书已验证合成反馈展开诊断和按回执读取完整日志。[dev 本地状态](DEV_STATE.md)

## 最近 2 个正式发布版本

- **1.96.0+152（当前，2026-11-30）**。PR #79 合入 `5ccadd4`，Tag `v1.96.0` 指向该提交。交付换号或空库全量首刷、统计下钻本机完成按钮与飞书脱敏诊断。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.96.0)
- **1.95.0+150（上一正式版，2026-11-30）**。PR #77 合入 `892bcce`，Tag `v1.95.0` 指向该提交。交付快速增量与单课刷新、分组状态保留、置顶与设置精修、反馈直发、Clawd 快捷操作和新版更新说明。[验收与发布记录](../reviews/2026-11-30-v1.95.0-快速刷新反馈直发与Clawd正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.95.0)

## 待补证与按需入口

- 多校课程列表（含畅享 70X）、自然 `9010`、作业改期、`completeTime`、自然后台投递与长期定时保活仍需补证。后续按反馈台账推进设备实测与 FB-015。[反馈台账](../待处理体验反馈.md) · [路线图](../ROADMAP.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
