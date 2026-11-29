# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同一阶段中间小提交无需重复刷写）；只保留最近 5 条，更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前 commit 与状态 / 下一步待办，每段 1–2 句。
> 只写下一个 AI 接手需要的结论与证据指针（commit、APK SHA-256、构建/截图目录路径各一次），不写操作流水、逐项实测叙述和原始日志；详细测试记录留在构建目录或对应计划/验收文档。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取下一项真实小修、普通 UI 迭代、数据或同步任务，在对应收口记录中填写四项：需求到可用的总时长、维护者实际投入时长、因遗漏返工的轮数、验收后回退或补修的次数。复用 Git、CI、会话和验收记录，补记模型、任务难度、设备或 CI 等待时长及首轮 MuMu 的设计方向结果。用相同口径与改造前同类任务比较，缺失项标为「未测」；已采集第 1 项跨模块 UI+性能+分发综合样本。

- **工作流迁移（2026-11-29）**。`main` 的 PR 和必需 CI 已由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)执行。同范围审查共用记录，压缩后重读项目入口与授权。本机 T3 派发脚本的额度回归、Magpie 新连接与工具路由冒烟均通过。后续正常 PR 核对合并门禁，并继续按上面的口径记录 L0/L1/L2 用时。
- **门禁补验**。按[发版技能](../../.agents/skills/release-chaoxing-journal/SKILL.md)验过 1.94.0 国内 APK 匿名完整下载及哈希，并直接核对了既有 MuMu 每日计划原图；P0/P1 返工按风险和回归证据决定核销。T3 托管 ACP 1.5.17 分别按三个实例配置新建会话，Pro-1、Pro-2、Ultra 的 `available_commands_update` 各返回 75、82、80 个条目，四项核心技能均各出现一次（仅建会话，未请求推理）。中性「继续」的隔离回放已验证恢复钩子；真实会话自然压缩后是否主动重读仍待补证。

- **样本 ①（2026-11-28，v1.93.0+136 跨模块 UI/Clawd/统计/热路径与 Gitee 自动镜像，高风险档）**：需求到双渠道上线约 `10h`（含 30 min 海外 Runner 上传 Gitee 超时等待、维护者网页补传及会话切换恢复）；维护者投入约 6 次短操作（授权、切模型、问询与网页传 Gitee 附件）；Codex `gpt-6.2-sol` 拦截 1 轮返工清零（4 阻断 + 4 中级）后由 Gemini 4 复审补齐 4 条非空 `Isolate.run` 单测与 3 处轻提示；首轮 MuMu 早预览（`1.92.4+135`）即 `OVERALL: PASS` 0 方向回退，终版 MuMu（`1.93.0+136`）0 崩溃/0 溢出，发布后 0 回退/0 补修。

- **样本 ②（2026-11-28，v1.93.1+137 Wave A，高风险档）**：从授权到 MuMu 早预览及审图约 50 分钟，维护者补充 1 次模型约束。Pro-1 Hydrogen 执行 UI 并独立审图，Codex 完成底层和合流验证。合流补齐连续拖拽写盘交错回归，并更新 1 处旧间距断言；原签名预览首轮审图通过，包无返工。

- **样本 ③（2026-11-28，v1.93.1+137 Wave B，高风险档）**：本次接续到终版 APK 与 UTC 全量检查通过约 30 分钟，到 MuMu 终验约 49 分钟，含等待旧会话释放。维护者授权释放设备 1 次，实际投入时长未测。M4、M5 并行，GPT 首审触发 1 轮返工，终版 MuMu 实测 0 崩溃、0 溢出。

## 2026-11-29 · v1.93.3 (1.93.3+139) 七项功能修复与双端预览验收

- 已完成改动：统一每日计划勾选与计数，接入日历议程滑动，完善课程列表结构兼容与脱敏诊断。新增本学期登录增量同步、早间临界提醒与紧急色条、白天轮询档位及可预览的反馈附件，SQLite v11 统一旧档位候选的计数与分类。
- 当前 commit 与状态：预览源码 `48ebea426871889d6f10d6e128f5a2e30365ee01` 通过 Smart 增量复审、UTC Flutter 2306 项（跳过 1）、Python 150 项、Android JVM 90 项、隔离 SQLite 实际迁移 13 项、PostgreSQL 10 项与 Deno 8 项。原签名双 ABI APK SHA-256 `a822cd74b0189521a9aabb3b8ca945217e63d3313ecf944fb4fe3614856be70b` 与 MuMu、华为 CDY-AN00 安装包一致，双端保数据覆盖，华为真实刷新完成并扫描 15 门、跳过 25 门；设备证据见 `D:/cx_build_1933_48ebea4/`，测试日志见 `D:/cx_1933_migration_red/`。
- 下一步待办：已随 `1.94.0+140` 发布，详见[正式验收记录](../reviews/2026-11-29-v1.94.0-今日计划增量同步提醒与反馈正式发布验收记录.md)。原故障机型的响应样本、自然后台投递与新增托管诊断列待验证。两个实测设备均从较早的 v11 预览包覆盖，v10→v11 已在隔离旧库夹具验证。

## 2026-11-29 · v1.93.2 (1.93.2+138) FB-017 托管与飞书验收

- 已完成改动：目标 Supabase 部署反馈迁移、`pg_net` 和飞书 Edge Function。服务端 API key 名称统一为 Supabase 接受的 `feedback_notifier`，Deno 6 项回归通过。
- 当前 commit 与状态：两个独立出口核对来源，客户端自带来源头的测试在网关被拒绝，临时探针已清理。MuMu 原签名联调包 SHA-256 为 `c04950b11ed230c55c54f65aeb3826e7485339e3c5eebf95ee49d6e13ca204bf`，保数据覆盖后收到合成回执 `RPT-261128-YSKZ8KGB`，数据库仅一行且通知为 `sent`，维护者确认飞书只有一张同回执卡片。测试后匿名写入口关闭，合成行标记 `ignored`，托管日志未出现合成正文或提交键，证据见 `D:/campus-tools/build-work/fb017-tools/`。
- 下一步待办：托管只读保活 HTTP 200，Actions 参数已配置。[PR #74](https://github.com/arrry-07/chaoxing-journal/pull/74) 最新 HEAD 通过 CI 后合入 `main`，核对主分支 CI 及保活手动、定时运行。

## 2026-11-28 · v1.93.2 (1.93.2+138) FB-017 隔离验收与 MuMu 预览

- 已完成改动：[FB-017](../archive/plans/2026-11-28-v1.93.2-FB017统一反馈系统与Supabase飞书接入方案.md) 从帮助中心提供完整安全预览、直发回执与备用渠道。后端迁移默认关闭匿名写入口，隔离环境已验证限流、幂等、签名通知和只读保活。
- 当前 commit 与状态：源码 `d63007c0ef760de61ba34a3875f9e2cc605dd4ea` 的 UTC 全量 Flutter 2240 通过、1 跳过，Dart 分析 0 问题，Python 150 项、PostgreSQL 8 项、Deno 6 项与 PostgREST/飞书替身联测通过，代码复审核销两项 P1。MuMu「学习通」保数据覆盖且设备 APK SHA-256 与原签名预览包相同（`2d801a2bae23d2c151626fed97bab7280555123815354c5e6bcc0e527d4ca861`），浅深主题预览、直发关闭时留稿、复制、邮件兜底及协议实测通过，凭据拦截与 GitHub Issues 跳转已确认，Gemini 抽审 11 屏通过，证据见 `D:/campus-tools/build-work/fb017-tools/mumu-1.93.2/`。
- 下一步待办：该预览包未注入托管公钥。真实直发、飞书及默认分支保活的后续状态见上条。

## 2026-11-28 · v1.93.1 (1.93.1+137) Wave A / B 与终验通过

- 已完成改动：[v1.93.1 方案](../archive/plans/2026-11-28-v1.93.1-置顶拖拽精修热路径轻债两大文件拆缝与架构图刷新方案.md) 的 Wave A 已于 `c27894f` 推送。Wave B 将学习通客户端 `3319 → 219` 行、通知服务 `2464 → 243` 行，补齐 `9010` 止损和活动、学期边界，保留 v3 渠道与双代 Journal，同步刷新总图、数据流和漫游。
- 当前 commit 与状态：构建源码 `13d2a94`，架构产物 `9484c2e`，UTC Flutter `+2224 ~1`、Python `146`、Dart 分析 0 问题，Android JVM `83`、仪器代码编译及 Lint 通过。GPT 首审两项 P1 和四项 P2 已修复，Pro-1 Hydrogen 复审和双主题审图 `OVERALL PASS`。原签名双 ABI APK 与设备包 SHA-256 均为 `a7a934afd33386b090f20770efcaedda4aaa2805d0ce4c6e8aefd48224751366`，证据见 `D:/cx_build_1931_final/`。
- 下一步待办：终版 MuMu 保数据覆装、单次真实刷新、置顶拖拽冷启和浅深 Star 复制均通过，本轮收口至 `dev`。自然触发的 `9010` 和极早期 `legacyUnknown` 活动仍待真实样本补证。

## 2026-11-28 · v1.93.0 (1.93.0+136) 正式发布、MuMu 终验 PASS、Gitee APK 主链双同步与全套文档收口

- 已完成改动：承接归档 [v1.93.0 方案](../archive/plans/2026-11-28-v1.93.0-UI精修Clawd舞台统计口径性能热路径与Gitee自动镜像发布方案.md) 完成 M1–M6（暖纸无阴影细边与「我的」页降噪及 GitHub Star 引导、`31dp` 屋顶净空带 Clawd 文字舞台与四主页统一 `34dp`、无 `courseKey` 三层学期归属与 `noticeOnly` 统计隔离及 `45°` 斜纹进度条、LRU 拼音零分配排序/单槽首页记忆化/`> 32 KiB` 解析与持久化 `Isolate.run`、Gitee 两步同步脚本与工作流），`1.92.4+135` MuMu 早预览与 Codex→Gemini 4 两轮审查清零后冻结 `1.93.0+136`（`4f11a54`），`TZ=UTC verify_local_gate.py --mode full --release`（`+2185 ~1` / 143 Python / 0 分析问题）及 `PR #72` / `main` / Tag `v1.93.0` CI（Run `46052963766` / `46054365770` / `46056043992`）全部 `success`；自干净 ASCII 目录 `D:\cx_build_1930\local_app` 构建双架构原签名包 `D:\cx_build_1930\chaoxing-journal-1.93.0.apk`（`64,738,962` B，SHA-256 `59e542626b59de951681232e27eec7fa26b975862fcda98c7b4e12ae5006eefe`）于 MuMu「学习通」（`127.0.0.1:16448`，`firstInstallTime=2026-11-04 19:05:10`，`base.apk` 一致）采集 `D:\cx_build_1930\shots` 12 屏浅/深截图经 Gemini 4 视觉审图 `OVERALL: PASS`，公开 GitHub Release `460984901`（`latest`）完成五方哈希核验；自动镜像 `46097216629` 建 Gitee Release `1378249` 后因海外 Runner 限速 `19 KB/s` 超时，经维护者网页补传同包后运行 `gitee-release-sync` Run `46102148560`（`mode=latest, retention=3, promote_stable=true`）`success`，匿名回下载 Gitee APK 与 `update-manual.json` / `update-stable.json` 均验证切至 `1.93.0+136`（Gitee 主链 + GitHub 备用，`--retention 3` 留存 `v1.7.5` / `v1.7.52` / `v1.93.0`；`site-release-dispatch` Run `46097216594` 因缺 `SITE_DISPATCH_TOKEN` 明确失败）。
- 当前 commit 与状态：发布代码与 annotated Tag `v1.93.0`（`5f4b3f32`）固定于 `e7e3408151cc161a35f69a2f9ae1c0888a5e020b`（不动 Tag）；本 `[skip ci]` 收口提交完成方案与第三旧验收归档、[1.93.0 验收记录](../reviews/2026-11-28-v1.93.0-UI精修Clawd屋顶舞台统计口径性能与Gitee自动镜像正式发布验收记录.md)落盘及全套状态/路线图/台账/架构/指南更新并同步至 `origin/main` 与 `origin/dev`。
- 下一步待办：业务研发下一 `dev` 修订自 `1.93.1+137` 起步，优先立项 Supabase `FB-017`/`FB-015` 与收口 `chaoxing_local_client`/`Isolate.run`/`ClawdTitleStage` 测量缓存/小组件自然日差轻债。
