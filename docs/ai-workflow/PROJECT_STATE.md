# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 1.95.0+150）

- **1.95.0+150** 已通过 PR #77、main 与 Tag CI，原签名双 ABI APK 已在 MuMu 保数据覆盖，GitHub 匿名下载与设备包同哈希。官网与 Gitee 镜像已核对正式包大小和哈希。手动与稳定索引均为 1.95.0+150，Gitee 为主链，GitHub 为备用链。[验收与发布记录](../reviews/2026-11-30-v1.95.0-快速刷新反馈直发与Clawd正式发布验收记录.md)
- v1.94.1 Stage 1 已收口。维护者接受真实快刷采集 9.447 秒、点击到按钮恢复 10.235–10.901 秒的样本，2–4 秒留作后续优化。[dev 本地状态](DEV_STATE.md)
- v1.95.1 已通过本地 UTC 全量门禁、独立代码验收、MuMu 保数据验收、隔离设备真实账号首登和生产飞书诊断验收。真实首登自动扫描全部学期，共 7 门。集成门禁见 [PR #78](https://github.com/arrry-07/chaoxing-journal/pull/78)。[dev 本地状态](DEV_STATE.md)

## 最近 2 个正式发布版本

- **1.95.0+150（当前，2026-11-30）**。PR #77 合入 `892bcce`，Tag `v1.95.0` 指向该提交。交付快速增量与单课刷新、分组状态保留、置顶与设置精修、反馈直发、Clawd 快捷操作和新版更新说明。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.95.0)
- **1.94.0+140（上一正式版，2026-11-29）**。PR #75 合入 `00b3fa8`，Tag `v1.94.0` 指向该提交。交付每日计划、议程滑动、课程解析、本学期增量同步、早间截止提醒、后台检查档位及反馈诊断。原签名双 ABI APK 在 MuMu 和华为 CDY-AN00 保数据覆盖通过，GitHub 和 Gitee APK 均通过匿名下载校验。[验收与发布记录](../reviews/2026-11-29-v1.94.0-今日计划增量同步提醒与反馈正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.94.0)

## 待补证与按需入口

- 多校课程列表（含畅享 70X）、自然 `9010`、作业改期、`completeTime`、自然后台投递与长期定时保活仍需补证。后续按反馈台账推进设备实测与 FB-015。[反馈台账](../待处理体验反馈.md) · [路线图](../ROADMAP.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
