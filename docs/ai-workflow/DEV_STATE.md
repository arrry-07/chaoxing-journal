# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同阶段中间小提交无需重复刷写）；只保留最近 5 条主记录且全文件 ≤55 行（由 `scripts/check_docs_freshness.py` 机检），更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前提交与状态 / 下一步，每段 1–2 句，只留结论与证据指针。

## 2026-12-10 · v2.7.1（暂定）Stage 1：FB-018 取证裁决、FB-019 更新弹窗与 LS-001/零点窗固定时钟

- 已完成改动。按原文合入 3 份 Bot 补丁（`docs/待处理体验反馈.md` 新增 FB-018/FB-019、`docs/问题库.md` 合入 LS-001 至 LS-052）；完成 FB-018 隔离 AVD 空闲态 v2.6.0 vs v2.7.0 实测（`quickManual` 端到端 `+3.0%`、本机段 `+6.3%` 均在门 1 线内，冷启动 `+16.4%`/`+284ms`，升级首刷 `38.5s` 标未核实推测），经维护者拍板保持现状维持 L1；FB-019 改版 `update_dialog.dart` 凸显「更新内容」圆角纸面主视区、常显滚动条与动态高度（`ui_radius_literals` 降至 `56`）并补 12 态含 2× 未滚首帧布局断言；LS-001 与零点窗补齐 `DailyPlanScreen` 唯一可选 `clock` 接缝、改造 20 个 Dart 测试与 9 个 Android 仪器测试（含 `ReminderDatabaseMigrationTest` 与 `ReminderTestTime` 消除 `applyPlan` 2030 失效边界）。
- 当前提交与状态。基于 `origin/dev @ f8df7497` 完成 L1 合批施工与闭环跨厂商审查（Codex Astra 首审 `BLOCK` 检出 `P1-1`/`P1-2`/`P1-3` → Codex 续修 `P1-1` `e6a9f07f` 由新开 Neon 复核 `PASS`；Neon 补齐 `P1-2`/`P1-3`/`P2` `6cb83bc1` 由新开 Codex Astra 复核 `P1-3`/`P2` 与全部视觉技术项 `PASS`，经维护者拍板接受 12 态真实 `UpdateDialog`+文楷渲染原图与 MuMu 真浅/深/1.3× 大字/保数据实机原图作为 Stage 1 等效验收，单列「真实公网发现新版本设备视图」为未测边界留待 Stage 2 升级链路自然复验）；全量 UTC 门禁（`+2604 ~1` 含 28 张金样零漂移、棘轮与 Pigeon 全绿）、5 时区 POSIX `TZ` 跨日跨零点（`UTC`/`CST-8`/`KST-9`/`PST8`/`PDT7`）、Android `--local-fast`、隔离 AVD 全量 23 类（135/135）与 9 个日期敏感类三时刻（`2026-11-20 00:30`/`12:00` 及 `2031-01-15 00:30` 均 72/72）全绿，MuMu 与隔离 AVD 均已释放。
- 下一步。本轮已合入并推送 `origin/dev`；待维护者确认是否发起 Stage 2 正式冻结发版（版本号 `2.7.1`/`2.8.0` 及真实公网「发现新版本」设备视图于 Stage 2 升级链路自然复验）。

## 2026-12-10 · 阶段迭代彻底收尾与全仓文档系统统一刷新

- 已完成改动。完成 P0.0 主仓物理搬迁至英文路径 `D:\codex\chaoxing-journal` 与 `v2.7.0+178` 阶段彻底收尾；新增 [ADR-0012](../adr/0012-account-switch-recovery-and-logout-fence.md) 固化多账号异常恢复与登出围栏契约并在 `ADR-0002` 补录演进说明，刷新全部 4 份 Archify JSON、对应渲染 `.html`/`.svg` 与 [架构导航](../architecture/ARCHITECTURE.md)（锚定 `v2.7.0` `a62ba596` 消除基线告警），全面核对并更新全部现行指南、验证规则、发版 Skill/手册、路线图、反馈台账与子目录 `README`（统一 Orca 设备命令、清理已退役 `AssignmentStore` 与旧候选/镜像口径、核销台账问题 b 并滚动归档 P3 记录）。
- 当前提交与状态。基于 `origin/main == origin/dev @ 8ba5c869`（PR #111/#112/#113 已全绿合入）完成纯文档与架构图系统整理；经 `codex/gpt-6.2-sol (high)` 两轮跨厂商独立只读审查（首审拦截 4 P1 + 5 P2，复核核销 P1-1/P1-3 与全部 5 P2，最后两处 P1-2/P1-4 措辞边界对照源码补齐并经维护者确认按方案 ① 直接放行），4 项本地机检全绿（`check_docs_freshness.py` 0 架构基线告警 / 0 断链、`check_release_metadata.py`、`check_repo_safety.py --worktree` 与 `git diff --check`），已提交并推送 `origin/dev`。
- 下一步。当前阶段迭代已彻底收尾，主干无在途方案与交接；后续按维护者安排从干净 `v2.7.0+178` 基线开启下一阶段（优先方向见[路线图](../ROADMAP.md)与[反馈台账](../待处理体验反馈.md)）。

## 2026-12-09 · v2.7.0+178 多账号异常切号恢复重设计正式发布

- 已完成改动。完整交付问题 b Phase 1 + Phase 2（Policy 1A/2A、`W0`–`W9` 前向隔离、四仓储统一围栏、同号受损归档登出 `retained_` 槽与非字符串容错、云同步双引擎三阶段回退对账、Stage 7/8 提醒与夜间个人日程守门、云同步页单槽核验与移除 UI）；经 Codex Astra (`xhigh`) R1–R3b 跨厂商深审 + 方案 A 续修（`900f076f`）与 Gemini 4 Neon 独立复核 `PASS`，23/23 同块严格变异与 4 道 SHA 门禁（含 Windows POSIX 真三偏移多时区）全绿。
- 当前提交与状态。冻结 PR #110（head `ac9ae298`）合入 `main` `a62ba596`，附注 Tag `v2.7.0`（`785536d1`）与正式双 ABI 原签包（`72,936,941` B，SHA-256 `2987f810…`）绑定该提交；PR CI（`48345383450`）、`main` CI（`48348035483`）与 Tag CI（`48350790923`）全绿，MuMu 保数据覆装（含浅/深主题、云同步健康态与公网「检查更新」）及隔离 AVD（公网 `2.4.0→2.7.0` 系统安装器直升、校园页及 `run-as` XML `<int>` 归档/登出围栏）全过（17 图 `PASS`，华为真机未连接已记账）；GitHub Release `475496067`、Gitee 双清单（本机 `--local-apk` 补传切换 Gitee 主链 + GitHub 备用链，两处匿名完整下载均一致）与官网 `release.json`（`48351655563`）均已上线 `2.7.0+178`。[验收](../reviews/2026-12-09-v2.7.0-多账号异常恢复重设计正式发布验收记录.md) · [复盘](../reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- 下一步。收口 PR #111/#112/#113 已合入 `main` 并对齐 `origin/dev == origin/main`（`8ba5c869`），P0.0 主仓英文路径物理搬迁（`D:\codex\chaoxing-journal`）与全仓文档系统刷新已承接至上方 2026-12-10 收尾记录。

## 2026-12-08 · v2.6.0+177 工程治理终态正式发布

- 已完成改动。冻结并正式发布 Route A 全周期终态（P2 存储收口、P3 领域控制器、P4 11 通道 / 88 方法 Pigeon 27.3.0 化与 7 文件单锁 `ReminderDatabase` 拆分、P5 终态 ADR 0007–0011、棘轮封顶与 Archify 架构图刷新），附带在 `a5cea46a` 修复 `pigeon 27.3.0` `useJni` 未定义参数并使本地 `verify_local_gate.py` 纳入 `pigeons/` 对齐 CI。
- 当前提交与状态。PR #108（head `876a42f4`）合入 `main` `f5394b57`，附注 Tag `v2.6.0`（`b4c5ad7a`）与正式双 ABI 原签包（`72,674,749` B，SHA-256 `663ee990…`）绑定该提交；PR CI（`48170075643`）、`main` CI（`48171964178`）与 Tag CI（`48174127186`）全绿，华为真机、MuMu 保数据与隔离 AVD `2.4.0→2.6.0` 直升全过（12 图 `PASS`），GitHub/Gitee 双源匿名整包下载与官网 `release.json` 一致。[验收](../reviews/2026-12-08-v2.6.0-工程治理终态正式发布验收记录.md) · [复盘](../reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- 下一步。收口 PR 已合入 `main` 并对齐 `dev`，旧工作树已清理；问题 b 与 P0.0 英文路径搬迁均已由上方 2026-12-09 / 2026-12-10 记录接续完成。

## 2026-12-08 · Route A 治理迭代阶段 P5 文档、ADR、棘轮终值与架构图收口（待跨厂商复审与正式冻结）

- 已完成改动。P5.1 在 4 个纯 Dart 包入口及 `local_app/lib/src/{domain,platform}/` 共 16 个公共入口文件顶部固化纯注释模块级不变量说明（零 `library;` 指令、零业务逻辑改动）；P5.2 定稿入库 5 份新 ADR（`0007`–`0011`），在 `ADR-0001` 标注演进替代关系并更新 [文档索引](../README.md)；P5.3 将 `scripts/governance_ratchets.json` 阶段封顶为 `P5-final` 并登记 `pigeon_version: 27.3.0`（全项实测阈值零放松）；P5.4 刷新 4 份 Archify JSON、11 份渲染 `.html`/`.svg` 与 [架构导航](../architecture/ARCHITECTURE.md)（基线锚定合并 `v2.5.0` 祖先的 `47176fac`，0 断链、0 基线告警）。
- 当前提交与状态。执行分支 `docs/p5-governance-closeout`（已合并 `origin/main` 补齐 `v2.5.0` 祖先），三项串行门禁（文档与棘轮、UTC 全量 `+2546 ~1`、Android `--local-fast`）及 R2 增量格式/分析/文档复验均已通过（留痕于 `D:/campus-tools/release-evidence/p5-work/`）；`docs/plans/` 归档与 `freeze_release.py` 冻结按分工在 R2 复审 `PASS` 后进入 Stage 2 执行。
- 下一步。交由 `codex/gpt-6.2-sol (high)` 执行 P5 独立跨厂商复审，通过后合入 `dev` 并按正式发版授权推进 `v2.6.0+177` 冻结、三端升级验收与发布。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取典型小修、常规 UI、数据/同步任务记录总时长、维护者投入、返工轮数与发布后补修次数（缺失项标「未测」，历史更早样本见 Git 历史与归档验收）：

- **2026-12-09 · 2.7.0+178（问题 b 多账号异常恢复重设计与 Stage 2 发布，L2）**。跨厂商复审（Codex Astra R1–R3b + 方案 A `900f076f` + Gemini 4 Neon 复核 `PASS`）关闭 9+3 项阻断及 Windows UCRT 真多时区/变异同块校验缺口；PR #110 与 `main` CI 均一次 6/6 全绿，Tag CI 复用 `main` 秒过；MuMu 与 AVD 12 图 `PASS`（视觉 QA 拦截浅/深主题缺口后补齐），GitHub/Gitee 双清单与国内镜像/官网全绿同步完成，发布后回退 **0 次**。[发布复盘](../reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.6.0+177（Route A P3–P5 收口与 Stage 2 发布，L2）**。跨厂商复审（Astra/Sol）拦截 P4A 取消竞态、P4B 前驱/惰性读取与 P5 纯注释三类问题并清零；本地额外拦截 `pigeons/` CI 分析盲点使 PR #108 一次 6/6 全绿；Tag 47s 复用 `main` 重型任务，三端实测+82/82 仪器用例与三渠道公网核验全绿，发布后回退 **0 次**。[发布复盘](../reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md)
- **2026-12-08 · 2.5.0+176（工程治理与 Stage 2 发布）**。冻结 PR 因固定日期通知用例失败返工一次，修复经 Gemini 4 Neon 跨厂商复审通过。Tag 复用最终 main CI 的重型任务，双端覆盖与三渠道验收通过。总活动耗时与维护者投入未测。[发布复盘](../archive/reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md)
- **2026-12-06 · 2.4.0+175（多页视觉/16 节周课表/升级快刷/更新通道全版本直达 + Stage 2 发布，L2）**：Neon 执行 + GPT-6.2-Sol 跨厂商复审（首审拦截 1 P1 + 1 P2 → 增量 `PASS`）；推 Tag 前实机原图质检拦截长理周日首列课表错位 1 天并经 PR #103 重打最终包一次 `PASS`；Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `2m51s` 完成双清单国内主链切换，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.4.0)
- **2026-12-06 · 2.3.0+173（长理 7 项校方真实在线协议修复 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **68 分钟**（三条完整 CI 占 37 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `4m17s` 补传全绿）；Stage 1 经 Astra 三轮跨厂商复审 `PASS` 且 7/7 真实在线接口实测通过，双端 8 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.3.0)
- **2026-12-06 · 2.2.0+171（长理 7 项校园服务 + 云同步无感化 + Stage 2 发布，L2）**：冻结到三渠道公开核验全绿约 **65 分钟**（三条完整 CI 占 48 分钟，Gitee Step B 低速熔断后经凭据卡 1 次人工投喂 `GITEE_TOKEN`、本机 `1m54s` 补传全绿）；Stage 1 经 Astra + Carbon 双跨厂商复审拦截 3 P0 + 7 P1 并清零后双 `PASS`，双端 10 图首轮 `PASS`，发布后回退 **0 次**。[Release](https://github.com/arrry-07/chaoxing-journal/releases/tag/v2.2.0)
- **规则基线（2026-11-29 ~ 11-30）**：`main` 由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)强制 PR + CI；长周期按单据定档，同号中间预览绑定构建输入与 SHA-256；真实自然压缩后主动重读仍待补证。
