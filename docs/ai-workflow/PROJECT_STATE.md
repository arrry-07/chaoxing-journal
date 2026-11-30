# 当前工程状态

<a id="dev-当前迭代进度"></a>

## 当前迭代进度（正式版 1.94.0+140）

- **1.94.0+140** 已完成 PR #75、main 与 Tag CI，原签名双 ABI APK 在 MuMu 和华为 CDY-AN00 保数据覆盖通过。GitHub 和 Gitee APK 均通过匿名下载校验；手动更新使用 Gitee 主链和 GitHub 备用链，稳定索引为 `1.93.0+136`。[验收与发布记录](../reviews/2026-11-29-v1.94.0-今日计划增量同步提醒与反馈正式发布验收记录.md)
- **v1.94.1 Stage 1 通过，进入正式发布**。候选 `f2946df` 已修复缺 UID 时覆盖旧提交状态，通过 UTC 全量、原签名 `+149` MuMu 同哈希覆装与独立审查。维护者接受本轮真实快刷采集 9.447 秒、按钮于 10.235–10.901 秒恢复的结果，授权推进 1.95.0。[dev 本地状态](DEV_STATE.md)

## 最近 2 个正式发布版本

- **1.94.0+140（当前，2026-11-29）**。PR #75 合入 `00b3fa8`，Tag `v1.94.0` 指向该提交。交付每日计划、议程滑动、课程解析、本学期增量同步、早间截止提醒、后台检查档位及反馈诊断。[GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.94.0)
- **1.93.0+136（上一正式版，2026-11-28）**。PR `#72` 合入 `e7e3408`，`v1.93.0` 指向 `e7e3408`（汇入 `v1.92.1` 拆缝、`v1.92.3` 非 UI 修复及 M1–M6）：无阴影暖纸细边与「我的」页降噪及 GitHub Star 引导、首页 `31dp` 屋顶净空带 Clawd 文字舞台与 3 套新动作及四主页统一 `34dp` 尺寸、无 `courseKey` 三层学期归属根治跨学期「提交未知」并隔离纯广播分母、`45°` 斜纹逾期段与内嵌「各课程待处理 · 共 N 门」、LRU 拼音零分配排序/单槽投影缓存/`> 32 KiB` 解析与写盘校验移入 `Isolate.run` 及 Gitee 两步同步改造。[验收与发布记录](../reviews/2026-11-28-v1.93.0-UI精修Clawd屋顶舞台统计口径性能与Gitee自动镜像正式发布验收记录.md) · [GitHub Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.93.0)

## 待补证与按需入口

- 多校课程列表、自然 `9010`、作业改期和 `completeTime` 仍需核实真实样本。后续按反馈台账推进设备实测与 FB-015。[反馈台账](../待处理体验反馈.md) · [路线图](../ROADMAP.md) · [架构导航](../architecture/ARCHITECTURE.md)
- [仓库规则](../../AGENTS.md) · [文档路由](../README.md) · [验证范围](VALIDATION.md) · [历史工程状态](../archive/PROJECT_STATE_HISTORY.md)
