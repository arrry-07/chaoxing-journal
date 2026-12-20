# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同阶段中间小提交无需重复刷写）；只保留最近 5 条主记录且全文件 ≤55 行（由 `scripts/check_docs_freshness.py` 机检），更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前提交与状态 / 下一步，每段 1–2 句，只留结论与证据指针。

**已知风险，下一轮处理**

- 登出首笔原生清账号未生效时，旧闹钟仍可投递，开启详情时可能显示课程和标题。静态确认 `65d29dfc` 可按旧哈希重试，`4caa9d7f` 至 `ee2f5a46` 的匿名拒绝阻断了该恢复。本轮恢复已知旧目标在退出尾段或健康匿名冷启的清理。若故障持续至同号重登，待清须等该号再成功退出或由已验证的异号清理。基线既有的旧匿名请求误清同号接管风险与跨重启清理凭据方案顺延。本轮仍撤回登出暂停和撤投递兜底，仅暂停仍可被同代次后台重排解除。证据见 `D:/campus-tools/release-evidence/v2.8.1-privacy-history-batch/node-5-fix.md`。
- 启动探测原生桥失败时，登出可能跳过旧账号待清登记与原生告警，跨引擎写锁会关闭。是否属于 `65d29dfc` 基线既有行为未实测。
- `65d29dfc` 已可在旧投递批进入历史 Store 前丢失发起身份。同号换代并重新启用历史后，整批可能归到新 owner。Astra 节点 3b 确认按原范围施工，发起身份传递留待下一轮。证据见 `D:/campus-tools/release-evidence/v2.8.1-privacy-history-batch/node-3b-astra-verdict.md`。

## 2026-12-20 · 2.11.0+182 · 2.10.0 紧急回退修复候选

- 已完成改动。回退 `2.10.0` 引入的 Clawd 几何、JournalControllers scope adapter、Journal 设计系统拆分和三个页面生产改动，恢复到 `v2.9.0` 已验证实现。版本升至 `2.11.0+182`，更新说明明确这是回退修复版。
- 当前提交与状态。隔离工作树 `arrry-07/rollback-2.11.0`，基线 `origin/main` `34d7b61e`。`flutter analyze lib test --no-pub` 通过，UTC Flutter `2747` 个测试通过、`1` 个既有跳过项。尚未推送、合并、打 Tag 或公开发布。
- 下一步。构建并核验原签 APK，完成保数据覆盖安装和更新弹窗验证，待维护者确认后走正式 PR、main/Tag CI、GitHub Release、Gitee 双清单和发布后回读。

## 2026-12-20 · 2.10.0+181 · 工程稳定性与同步行为基线维护版正式发布

- 已完成改动。14 个定向测试锁定 `syncAssignments` 成功提交顺序、同账号取消与晚到响应，三个协调函数完成依赖闭包和 Deletion Test。反馈邮件测试、`v2.9.0` 导航和 5 张参考图片已补齐。
- 当前提交与状态。最终 main `600e8471`，Tag `v2.10.0`，GitHub Release `489656046`。main CI `50572207478`、Tag CI `50573099255`、正式 APK 验包和 Huawei CDY-AN00 保数据覆盖均通过。APK `73,068,141` B，SHA-256 `0a947bebafd90d9c98875e24b1bdc78d0318df968ad802ac8489c728eadd88e4`。Gitee Step A 和本机 Step B 均完成，匿名回下载同哈希；官网派发因 `SITE_DISPATCH_TOKEN` 未配置跳过。证据见 `D:/campus-tools/release-evidence/v2.10.0/`。
- 下一步。2.10.0 正式发布已收口。后续 GOV-003 若继续，先为窄纯提交决策函数建立独立值测试，不改变现有同步实现。

## 2026-12-13 · v2.9.0+180 升级存量保全、提醒隐私与历史批写及多项体验修复正式发布

- 已完成改动。按 `VALIDATION.md` 冻结常规正式版 `2.9.0+180`（`6eece7bf`，5 份版本与发布文档；沿用覆盖 `24eb6f98` 各段 Stage 1 跨厂商复审 `PASS`），正式交付升级防误隔离与存量保全、提醒隐私核验与 SQLite v12 历史事务批写、FB-018/FB-005 刷新并发与首页筛选、FB-021 日历横线、FB-020 长理电费续期及 #128 统计数字字体与 README 截图。
- 当前提交与状态。冻结 PR #129 合入 `main` `3479269a`（与 `6eece7bf` 树哈希 `c1ab7eaf` 一致），本地 UTC `--release`（`+2743 ~1`，28 金样零漂移）、Android `--local-fast` 与 PR（`49067008248`）/`main`（`49067744696`）/Tag `v2.9.0`（`2e7106b9`，CI `49068714872`）全绿；干净导出构建原签双 ABI 包（`73,068,013` B，SHA-256 `d80ffdfe…`），MuMu 保数据覆装（`v12` 迁移、浅/深双主题、冷启单次快刷）与隔离 AVD `2.8.0→2.9.0` 线上新版弹窗全过（华为真机未连接单列）；GitHub Release `480100488`、Gitee Step A（`49068823631`）+ 本机 Step B 镜像（`1445410`，仅淘汰 `v2.6.0`，匿名回下载一致）及官网 `release.json`（`49069030329`）均已上线 `2.9.0+180`。[验收](../archive/reviews/2026-12-13-v2.9.0-升级存量保全提醒隐私历史批写与体验修复正式发布验收记录.md) · [复盘](../archive/reviews/2026-12-13-v2.9.0-发布复盘与防再犯清单.md)
- 下一步。本收口文档与复盘经 `dev → main` 普通 PR 合入并验绿后彻底收口，顺延风险与 Neon P2 留待下一轮。

## 2026-12-13 · Stage 1 · 提醒隐私核验与历史批写

- 已完成改动。隐藏通知详情须完成设备端核验，已知旧账号的待清理请求可在匿名状态恢复。原生提醒历史按事务批写，SQLite v12 按账号持久保存裁剪水位。
- 当前提交与状态。Gemini 4 Neon 对 `65d29dfc..852fe61c` 独立复审 `PASS`，九个提交逐项等价变基至 `c629377a`，源码候选为 `67f6e1d5`。集成门禁结果见 `D:/campus-tools/release-evidence/v2.8.1-privacy-history-batch/node-6-integration.md`。
- 下一步。已随 `2.9.0+180` 正式发布，Neon 三项 P2 按[已知边界](../待处理体验反馈.md#已知边界)顺延。

## 2026-12-12 · v2.8.1（暂定）Stage 1 · 升级防误隔离与存量安全保全

- 已完成改动。符合严格旧版默认档条件的升级保留原课业、课程和水位，已隔离存量仅在活跃域为空且有唯一可信的同账号全域佐证时恢复，并保留原槽和待核对状态。云同步页提示可能仅存本机副本，清理须勾选确认，满槽可逐槽清理解冻。
- 当前提交与状态。集成候选 `3f099ef6` 的后端经 Gemini 4 Neon 审查 `PASS`，UI 经 Codex Astra 增量复审 `PASS`。定向、UTC 全量（`+2709 ~1`）、旧变异 `23/23`、新变异 `12/12` 及原签隔离 AVD 17 路首冷启与两次重启均完成，实测取消及系统返回保槽、勾选后仅清理所选重复槽并解冻，原始证据见 `D:/campus-tools/release-evidence/v2.8.1-upgrade-quarantine/summary.md`。
- 下一步。已随 `2.9.0+180` 正式发布，Neon 四项 P2 按维护者裁定保持现有实现并[记账顺延](../待处理体验反馈.md#已知边界)。

<a id="工作流成效观察"></a>

## 工作流成效观察
各取典型小修、常规 UI、数据/同步任务记录总时长、维护者投入、返工轮数与发布后补修次数。缺失项标「未测」，更早样本见 Git 历史与归档验收。
- **2026-12-14 · [任务恢复全流程复查](../待处理体验反馈.md#已交付)（L1）**。Gemini 4 Neon 首审 `61f72de8` 发现 3 项 P1、3 项 P2，六项均实测复现。Neon 续修，Astra 独立复核 `61f72de8..3122e799` 全部 `PASS`。Windows 和 WSL Ubuntu 各 31/31，跨版本接续各 4/4，旧任务 49 条事件、7 笔提交核对通过。Windows Python 3.13 原入口与 3.12 预初始化 SSL 均 240/240。额外 Ubuntu 全量中，3.12.3 参数互斥及缺 `jq` 均在基线复现，借宿主 `jq` 复测保活 4/4。自然压缩、远端 CI 未测。本机原证见 `.ai/tasks/20261214-recovery-audit/` 的 `fixes.md`、`final-review.log`、`verified-history.log`、`ubuntu-verified.log`、`windows-native-all.log` 与 `ubuntu-baseline.log`。
- 2026-12-13 MA-1213 接入见[跨树流程](TASK_STATE.md#用户级协作设施接入)。项目状态回归 13 项通过，隔离树已验证共享 ID 和首次漂移，真实自然压缩未测。
- **2026-12-14 · [复杂任务恢复](TASK_STATE.md)（L1）**。`b0ba1e21` 修复三项 P2（23/23，历史 21 条可读，证据 `.ai/tasks/20261214-recovery-p2/`）。`dd723440..7e448880` 修复[后续两项观察](../待处理体验反馈.md#已交付)，两轮均经 Gemini 4 Neon 独立终审 `PASS`。本轮 Windows 与 WSL Ubuntu 各 25/25，四种 Git 搜索模式均命中原提交，预初始化 SSL 后 Python 234/234，文档、安全、棘轮及五目标同步通过。原证见 `.ai/tasks/20261214-recovery-observations/` 的 `task-gate.log`、`ubuntu-tests.log`、`verified-modes.log`、`all-ssl-initialized.log`、`gates.log` 与 `docs.log`。自然压缩和远端 CI 未测。
- **2026-12-13 · 2.9.0+180（升级存量保全、提醒隐私与历史批写及 FB-005/018/020/021/#128 + Stage 2 发布，L2）**。沿用 Stage 1 各段跨厂商复审 `PASS` 走单次冻结 PR #129，本地 UTC `--release`（`+2743 ~1`）、Android `--local-fast` 与 PR/main/Tag CI 一次全绿；干净导出原签包经 MuMu 保数据覆装（SQLite v12、双主题）与隔离 AVD `2.8.0→2.9.0` 线上新版弹窗全过，三渠道与官网 51s/92s 全绿上线，发布后回退 **0 次**。[发布复盘](../archive/reviews/2026-12-13-v2.9.0-发布复盘与防再犯清单.md)
- **2026-12-11 · 2.8.0+179（FB-019 更新弹窗、LS-001/零点窗固定时钟与 Stage 2 发布，L1）**。沿用 Stage 1 跨厂商复审 `PASS` 走单次冻结 PR #122，本地 UTC `--release` 与 PR/main/Tag 三条 CI 一次全绿；MuMu 保数据浅/深主题覆装与隔离 AVD `-gpu swiftshader_indirect` 实测 `2.6.0→2.8.0` 线上「发现新版本」原图全过，GitHub/Gitee 双清单镜像（2m6s）与官网全绿上线，发布后回退 **0 次**。[发布复盘](../archive/reviews/2026-12-11-v2.8.0-发布复盘与防再犯清单.md)
- **2026-12-09 · 2.7.0+178（问题 b 多账号异常恢复重设计与 Stage 2 发布，L2）**。跨厂商复审（Codex Astra R1–R3b + 方案 A `900f076f` + Gemini 4 Neon 复核 `PASS`）关闭 9+3 项阻断及 Windows UCRT 真多时区/变异同块校验缺口；PR #110 与 `main` CI 均一次 6/6 全绿，Tag CI 复用 `main` 秒过；MuMu 与 AVD 12 图 `PASS`（视觉 QA 拦截浅/深主题缺口后补齐），GitHub/Gitee 双清单与国内镜像/官网全绿同步完成，发布后回退 **0 次**。[发布复盘](../archive/reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.6.0+177（Route A P3–P5 收口与 Stage 2 发布，L2）**。跨厂商复审（Astra/Sol）拦截 P4A 取消竞态、P4B 前驱/惰性读取与 P5 纯注释三类问题并清零；本地额外拦截 `pigeons/` CI 分析盲点使 PR #108 一次 6/6 全绿；Tag 47s 复用 `main` 重型任务，三端实测+82/82 仪器用例与三渠道公网核验全绿，发布后回退 **0 次**。[发布复盘](../archive/reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.5.0+176（工程治理与 Stage 2 发布）**。冻结 PR 因固定日期通知用例失败返工一次，修复经 Gemini 4 Neon 跨厂商复审通过。Tag 复用最终 main CI 的重型任务，双端覆盖与三渠道验收通过。总活动耗时与维护者投入未测。[发布复盘](../archive/reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- **2026-12-06 · 2.4.0+175（多页视觉/16 节周课表/升级快刷/更新通道全版本直达 + Stage 2 发布，L2）**：Neon 执行 + GPT-6.2-Sol 跨厂商复审（首审拦截 1 P1 + 1 P2 → 增量 `PASS`）；推 Tag 前实机原图质检拦截长理周日首列课表错位 1 天并经 PR #103 重打最终包一次 `PASS`；Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `2m51s` 完成双清单国内主链切换，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)
- **规则基线（2026-11-29 ~ 11-30）**：`main` 由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)强制 PR + CI；长周期按单据定档，同号中间预览绑定构建输入与 SHA-256；真实自然压缩后主动重读仍待补证。
