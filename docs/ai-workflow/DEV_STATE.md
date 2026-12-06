# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同一阶段中间小提交无需重复刷写）；只保留最近 5 条，更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前 commit 与状态 / 下一步待办，每段 1–2 句。
> 只写下一个 AI 接手需要的结论与证据指针（commit、APK SHA-256、构建/截图目录路径各一次），不写操作流水、逐项实测叙述和原始日志；详细测试记录留在构建目录或对应计划/验收文档。

## 2026-12-05 · v2.1.1 首页、云同步与长理校园服务

- 已完成改动。首页和日历普通卡片（含校园混排）恢复 v2.1.0 内嵌圆头竖条，首页置顶保留全高包边与暖光晕。Carbon 首审发现通知隐私、网关续期、周次及校园解析和页面缺口，返工已补相关离线回归。
- 当前提交与状态。竖条提交 `b4412c8b95bbb150730410e3b063e105a8bc804f` 已在 MuMu 保数据覆装并核对首页和日历原图。Carbon 首审对 `0549254d` 判定 BLOCK，返工增量全量复跑 2830 项通过、容量基准跳过 1 项，复用无变更输入的 Android 快检。原始证据位于 `D:/campus-tools/build-work/2026-12-05-v2.1.1-campus-evidence/`。
- 下一步。维护者确认保留七项校园服务，等取得宿舍电量独立客户端配置的校方官方来源再发。拿到来源后完成终版全量、设备核验及 Carbon 增量复审；正式冻结还需完成本机 Gitee 补传凭据预检。长沙理工七项真实校方在线接口待维护者本人首登核验。

## 2026-12-05 · v2.1.0+168 正式发布（「纸墨·轻陶」全面 UI 重构与流畅度升级）

- 已完成改动。完成全部 137/137 项「纸墨·轻陶」全面 UI/UX 重构、6 处 Sliver 虚拟化与冷启动优化、Android 14+ 预测性返回、宽屏可滚动 `NavigationRail` 及锁色防裁切桌面小组件，并经冻结 PR #96 合入 `main` 正式发布至 GitHub、Gitee 与官网；完成 MuMu 与华为真机双端保数据覆盖及 15 张浅/深色实机原图质检 `PASS`，发布后 MuMu 手动检查更新确认已是最新，已释放全部设备会话锁。
- 当前提交与状态。正式包与注解 Tag `v2.1.0`（`6b382efa`）绑定 `122bfc81d5222bf83a888204552666eb281d26fa`，APK `chaoxing-journal-2.1.0.apk`（`66,803,826` 字节，SHA-256 `aa32377a91c86dc523be5a7987159933accd31b4ac64d7e8cfec524b1b333b48`）；PR #96 CI（`47570778324`）、`main` CI（`47572014338`）、严格 Tag CI（`47573420994`）、Gitee Step A+B（`47574726771`）与官网同步部署（`47575162875`）全绿。完整证据、双端原图与复盘见[正式验收记录](../reviews/2026-12-05-v2.1.0-全面UI重构与性能升级正式发布验收记录.md)、[发布复盘](../reviews/2026-12-05-v2.1.0-发布复盘与防再犯清单.md)及本机 `D:/campus-tools/build-work/cx-v210-release/`。
- 下一步。随本次收口 PR 合入 `main` 并快进 `dev`；后续按[路线图](../ROADMAP.md)与[反馈台账](../待处理体验反馈.md)推进校园服务槽位接入、恢复副本自助导出与华为大字号 2 处轻度折行微调，手动通道观察一周后再议稳定晋升。

## 2026-12-05 · Batch 4 复审 P1 清零 + Batch 5 Wave 5A/5B 完工（Wave 5C 小组件 → Stage 1 终审 → v2.1.0+168 发版接力）

- 已完成改动。完成 Batch 4 Codex `gpt-6.2-sol` (`high`) 只读复审闭环（`f24292ac`：补齐全仓 12 处 `Semantics(excludeSemantics: true)` 交互按钮的 `onTap` 与禁用态并加永久静态守卫、防止每日计划撤销移出覆盖新添项并修聚焦项 `Container(color)` 遮挡 `CheckboxListTile` 断言与撤销用已卸载子项 `context` 缺陷、附件撤销删除复用 9 图/20 总上限校验）；完成 Batch 5 Wave 5A（`55f04149`：`UI-012` 首页/日历/待办/课程/变更/提醒历史 6 处长列表 `CustomScrollView + JournalSliverGroupedCard` 虚拟化与 180ms 课程搜索防抖+缓存拼音排序、`UI-032` 附件按 dpr×渲染宽 `cacheWidth` 降采样与去同步 `existsSync`、`UI-058` `prepareHomeClawdState` 复用首页投影缓存与 `_CourseStateLine` LRU 缓存、`UI-066` `HomeFilterSheet` 课程投影缓存与小视口 `SliverList` 虚拟化、`UI-091` 日历月度聚合/宽度缓存与清理不可达已完成分支、`UI-117` 冷启动 `Future.wait` 并行初始化，并顺手根治 `JournalPressableScale` 减弱动画下增删 `DecoratedBox` 致按钮失灵缺陷）；完成 Batch 5 Wave 5B（本提交：`UI-037` Clawd 滚动离屏 `TickerMode` 休眠与防双伙伴并发、坐标 `ValueNotifier`+`RepaintBoundary` 局部更新、无气泡不推锚点并顺手修吸顶气泡动作宽度偏移、`UI-039` 干净首页 2 秒窗口 `PopScope(canPop: true)` 交还 Android 14+ 预测性返回、`UI-049` `AppShell` `≥600dp` 切换左侧 `NavigationRail` 并移除宽屏 `floatingNavClearance`）。
- 当前提交与状态。Batch 4 P1 返工（`f24292ac`）通过 9 套 UTC 测试 `+135` 全绿；Wave 5A（`55f04149`）通过 14 套 UTC 测试 `+180` 全绿；Wave 5B 通过 `dart analyze --fatal-infos lib test` 0 问题与 14 套 UTC 测试 `+195` 全绿，设备锁为空（`open: []`），已推送 `origin/dev`。
- 下一步。在全新 0k 接力线程一气呵成完成：Batch 5 Wave 5C（仅剩 2 项 Android 桌面小组件 `UI-040` & `UI-118` + `python scripts/run_android_tests.py --local-fast`）→ Stage 1 全量 UTC 门禁（`verify_local_gate.py --mode full`）+ Codex `gpt-6.2-sol` (`high`/`xhigh`) 跨厂商终审 `PASS` → Stage 2 `v2.1.0+168` 正式发版、MuMu + 华为双端保数据终验、GitHub/Gitee/官网核验与自动复盘归档收口。

## 2026-12-05 · UI/UX 全面重构 Batch 4 全量完工（Wave 4E-1 + 4E-2 入仓 → Batch 4 复审、Batch 5 与正式发版接力）

- 已完成改动。在 `dev` 接续完成 Batch 4 全部剩余波次：Wave 4E-1（`f331f1af`：`UI-033`/`UI-034`/`UI-102`–`UI-114`/`UI-137` 槽位 A，含我的页全面收敛 `JournalGroupedCard + JournalGroupTile`、标题统一「我的手记」、危险退出双段短句弹窗、手记风关于弹窗、GitHub 复制/外链分离、预留「长沙理工校园服务」`JournalFeatureCard` 槽位 A、`LoginScreen` 密码显隐/`AutofillGroup`/`labelText`/文字勾选热区、`BackupScreen` 仅成功才清口令与动作枚举隔离 loading、`DisplaySettingsScreen` 密度示意收入卡内且 `excludeSemantics`、`CloudSyncScreen` 等宽恢复码/多行输入/报错上移、`ReminderSettingsScreen`/`SyncStatusScreen`/`HelpFeedbackScreen` 决策降噪与「白天后台检查」单一真源收敛、「死线」改「紧急截止」与可读错误文案、`TermArchivesScreen` 空名内联必填提示、`LocalRecordsScreen` 窄屏筛选折行、`OpenSourceScreen` `hasError` 与 `routeContext`、`UpdateDialog` 共享 `ScrollController` 与统一开关/按钮）及 Wave 4E-2（本提交：`UI-038` `lib/src/features/` 裸 `fontSize:` 与裸 `Color(0x` 清零至 0、`UI-133` 全站非双态 `Icons.*_outlined` 与非 rounded 图标统一收敛至 Rounded 家族并保留置顶双态配对、提前落盘 `UI-128` 像素伙伴色板进 `JournalPalette` 达 ≥3.0:1 浅色对比度并外包 `RepaintBoundary`，补齐永久设计系统防反弹守卫测试）。
- 当前提交与状态。Wave 4E-1（`f331f1af`）通过 `dart analyze --fatal-infos lib test` 0 问题与 23 套 UTC 测试全绿；Wave 4E-2 通过 `dart analyze --fatal-infos lib test` 0 问题与 16 套 UTC 回归测试（含 `ui_design_system_guard_test`、`journal_pixel_buddy_test`、`course_mark_test`、`home_redesign_test`、`architecture_guard_test`）全绿，设备锁为空（`open: []`），已推送 `origin/dev`。
- 下一步。在全新 0k 接力线程依次推进：Codex `gpt-6.2-sol` (`high`) 只读复审 `a1028289..Batch4_HEAD` 并修清 P0/P1 → Batch 5 剩余 11 项（`UI-012`/`UI-032`/`UI-037`/`UI-039`/`UI-040`/`UI-049`/`UI-058`/`UI-066`/`UI-091`/`UI-117`/`UI-118`，`UI-128` 已在 4E-2 落盘）→ Stage 1 全量 UTC 门禁 + 终审 `PASS` → Stage 2 `v2.1.0+168` 正式发版、MuMu/华为双端保数据终验、GitHub/Gitee/官网核验与自动复盘归档。

## 2026-12-05 · PG16 证据复用与 L9 函数预检

- 已完成改动。[验证规则](VALIDATION.md#按每项检查的输入决定复用)按套件核对外部夹具、入口和环境，固定 dev 推送命令和 SHA 回读，远端别名与 URL 同样受防删保护。[构建清理](../guides/开发与贡献.md#工作树与构建产物管理)要求目录与 APK 分开列清单，再逐项核准生成物。
- 当前提交与状态。本次以 `b883d4f2` 为基线，在隔离 PG16 上重跑[合成回归](../../supabase/tests/l9_catalog_test.mjs)，6 个场景全部通过，包含双方搜索路径和旧快照缺字段检查。上一轮 18 个函数签名及 40 项契约的原始日志保留在原验收目录。
- 下一步。后续数据库变更按新入口留存本轮证据。本轮本机原始测试日志、两端快照和对比结果在 Git 忽略的 `artifacts/2026-12-05-v2.0.0-L9-门禁回归/`，历史 L9 证据保留原样。

## 2026-12-04 · v2.0.0+166 正式发布

- 已完成改动。正式课业加密同步已发布，MuMu 和华为保数据覆盖通过。`dev` 文档收口已同步正式状态、使用边界和待补证进度，并建立[文档验收门禁](VALIDATION.md#docs-acceptance)。
- 当前提交与状态。正式包对应 `af81f15c3180b0a7391188b1a9a38fcc45d13dce`，原 Tag 已完成同 SHA 严格全量复验。发布收口 [PR #95](https://github.com/arrry-07/chaoxing-journal/pull/95) 合入 `41241b0d`，PR 与主线快检通过，正式包哈希、设备和三渠道证据见[正式发布验收](../reviews/2026-12-04-v2.0.0-正式课业加密同步正式发布验收记录.md)。
- 下一步。观察手动通道一周后再议稳定晋升。下阶段方向为移动端 UI，恢复副本自助导出和首登、自然 Doze 等缺证项见[路线图](../ROADMAP.md)与[反馈台账](../待处理体验反馈.md)。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取下一项真实小修、普通 UI 迭代、数据或同步任务，在对应收口记录中填写四项：需求到可用的总时长、维护者实际投入时长、因遗漏返工的轮数、验收后回退或补修的次数。复用 Git、CI、会话和验收记录，补记模型、任务难度、设备或 CI 等待时长及首轮 MuMu 的设计方向结果。用相同口径与改造前同类任务比较，缺失项标为「未测」；已采集第 1 项跨模块 UI+性能+分发综合样本。

- **2026-12-05 · 2.1.0+168（137/137 项全面 UI 重构 Stage 1 终审 + Stage 2 全自动正式发布，高风险档）**。Stage 2 从正式冻结（21:15 UTC）到 GitHub/Gitee/官网三渠道公网核验全绿（22:09 UTC）仅耗时 **54 分钟**（其中冻结 PR CI + `main` CI + 严格 Tag CI 约 38 分钟，其余构建/双端 15 图质检/草稿认证回下载均与 CI 重叠完成），维护者在 Stage 2 投入为 **0 次中途人工干预**；Stage 1 由 Codex `gpt-6.2-sol` (`high`) 拦截 3 轮并清零全部 4 项 P1 与 3 项 P2 后 `PASS`，正式包发布后业务回退与补修均为 **0 次**，MuMu 与华为真机 15 屏实机视觉质检首轮 `PASS`。[GitHub 发布记录](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.1.0)

- **2026-12-03 · 1.99.0+163（Stage 2 正式发布，沿用历史样本日期）**。GitHub 公开时间为 2026-12-04 01:39:47 UTC。从 Stage 2 启动到 GitHub 公开及 Gitee 索引生效约 82 分钟（含 GitHub Actions 官方降级致 `push main`/Tag 累计约 18 分钟额外入队延迟与 1 次因嵌套引号修复重跑 UTC 门禁），维护者发布阶段投入为 0 次中途人工干预；首次实测单次冻结 PR、并发草稿认证回下载与 Gitee 240s 快速熔断（Step B `6m05s` vs 上版 `32m16s`），业务回退与补修均为 0 次。[GitHub 发布记录](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.99.0)

- **2026-12-03 · 1.98.0+161（L2 设置同步与发布）**。从集成 PR 发起到 GitHub 可用约 81 分钟，需求起点至可用的总时长及维护者实际投入时长未测。Opus 5.5 首审触发 1 轮阻断返工，Gemini 4 Carbon 增量复审通过。维护者接受首轮 1.97.2 首页方向，正式保数据覆装通过，发布核验期间业务回退和补修均为 0 次。

- **工作流迁移（2026-11-29）**。`main` 的 PR 和必需 CI 已由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)执行。同范围审查共用记录，压缩后重读项目入口与授权。本机 T3 派发脚本的额度回归、Magpie 新连接与工具路由冒烟均通过。后续正常 PR 核对合并门禁，并继续按上面的口径记录 L0/L1/L2 用时。
- **工作流规则（2026-11-30）**。长周期任务按单据难度选档，逐单验收后用实际合流 SHA 做集成审查。必需审查或证据缺失记为待验证。MuMu 同号中间预览记录实际构建输入与 APK 哈希，细则见[协作与发布审读](VALIDATION.md#协作与发布审读)和[MuMu 自测包](../guides/开发与贡献.md#mumu-自测包)。

- **门禁补验**。按[发版技能](../../.agents/skills/release-chaoxing-journal/SKILL.md)验过 1.94.0 国内 APK 匿名完整下载及哈希，并直接核对了既有 MuMu 每日计划原图；P0/P1 返工按风险和回归证据决定核销。T3 托管 ACP 1.5.17 分别按三个实例配置新建会话，Pro-1、Pro-2、Ultra 的 `available_commands_update` 各返回 75、82、80 个条目，四项核心技能均各出现一次（仅建会话，未请求推理）。中性「继续」的隔离回放已验证恢复钩子；真实会话自然压缩后是否主动重读仍待补证。

- **样本 ①（2026-11-28，v1.93.0+136 跨模块 UI/Clawd/统计/热路径与 Gitee 自动镜像，高风险档）**：需求到双渠道上线约 `10h`（含 30 min 海外 Runner 上传 Gitee 超时等待、维护者网页补传及会话切换恢复）；维护者投入约 6 次短操作（授权、切模型、问询与网页传 Gitee 附件）；Codex `gpt-6.2-sol` 拦截 1 轮返工清零（4 阻断 + 4 中级）后由 Gemini 4 复审补齐 4 条非空 `Isolate.run` 单测与 3 处轻提示；首轮 MuMu 早预览（`1.92.4+135`）即 `OVERALL: PASS` 0 方向回退，终版 MuMu（`1.93.0+136`）0 崩溃/0 溢出，发布后 0 回退/0 补修。

- **样本 ②（2026-11-28，v1.93.1+137 Wave A，高风险档）**：从授权到 MuMu 早预览及审图约 50 分钟，维护者补充 1 次模型约束。Pro-1 Hydrogen 执行 UI 并独立审图，Codex 完成底层和合流验证。合流补齐连续拖拽写盘交错回归，并更新 1 处旧间距断言；原签名预览首轮审图通过，包无返工。

- **样本 ③（2026-11-28，v1.93.1+137 Wave B，高风险档）**：本次接续到终版 APK 与 UTC 全量检查通过约 30 分钟，到 MuMu 终验约 49 分钟，含等待旧会话释放。维护者授权释放设备 1 次，实际投入时长未测。M4、M5 并行，GPT 首审触发 1 轮返工，终版 MuMu 实测 0 崩溃、0 溢出。
