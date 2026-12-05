# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同一阶段中间小提交无需重复刷写）；只保留最近 5 条，更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前 commit 与状态 / 下一步待办，每段 1–2 句。
> 只写下一个 AI 接手需要的结论与证据指针（commit、APK SHA-256、构建/截图目录路径各一次），不写操作流水、逐项实测叙述和原始日志；详细测试记录留在构建目录或对应计划/验收文档。

## 2026-12-05 · UI/UX 全面重构 Batch 0–Batch 3 复审闭环（Batch 4 接力检查点）

- 已完成改动。在 `dev` 完成 Batch 0（`e885f387`）、Batch 1（`7c691ec0`）、Batch 2（`f9a5a303`）、双端早预览 P1 修复（`c62323c0`）、Batch 3（`a1028289`）及 Codex `gpt-6.2-sol` (`high`) Batch 2–3 跨厂商复审全部 6 项 P1 + 5 项 P2 修复（`292c1faa`：本机完成不再混入「今日已交完」、Option X 与置顶禁用叠加 `tap`/`clawdCheer` 反馈、矮屏+键盘筛选弹窗整页滚动回退、240dp 窄屏菜单安全 `clamp`、吸顶四键补齐 Override 1 11sp 图文标签与 48dp 热区、`JournalPillButton` 真实 48dp 命中区与置顶拖拽柄 48×48dp、`InteractionSoundBridge.kt` 临时 WAV 锁串行化、`JournalSwipeTile` 指针入场边缘排除与左滑无声 `swipeThreshold`、`JournalMotion.isReducedMotion` 纳入 `accessibleNavigation` 与单源收敛、`HomeCourseFilterRow` 语义 `onTap` 与对称排版，以及 Option X / 手动撤销失败提示）。
- 当前提交与状态。Batch 2 预览包 `2.0.1+167`（`D:/campus-tools/build-work/cx-v201-b2-preview/chaoxing-journal-2.0.1-b2-preview.apk`，SHA-256 `72cebd7ebe86793f851e6567da28b82b22d1594ce721a3d6743d94edc763c810`，原图同目录 `evidence/`）双端保数据校验完并已释放全部设备锁（`open: []`）；`292c1faa` 通过 `dart format`、`dart analyze --fatal-infos lib test` 零问题、13 套 Flutter 套件 `+175`（另 4 套核心 UTC 复跑 `+61` 全绿）及 `python scripts/run_android_tests.py --local-fast` `BUILD SUCCESSFUL`，已推送 `origin/dev`。
- 下一步。在全新 0k 接力线程按分波节奏依次完成：Batch 4（59 项中剩余全部项 + `UI-038` 硬编码清零 + `UI-133` Rounded 图标族 + 槽位 A）→ Codex `gpt-6.2-sol` (`high`) 跨厂商只读复审（一并覆盖 `a1028289..Batch4_HEAD` 验证 Batch 3 修复与 Batch 4 全量）→ Batch 5（12 项含虚拟化/`UI-040`/`UI-049`/`UI-118` 零延期）→ Stage 1 UTC 全量门禁（`verify_local_gate.py --mode full`）+ `--local-fast` + 终版跨厂商复审 `PASS` → Stage 2 `v2.1.0+168` 正式发版、双端保数据终验、GitHub/Gitee/官网核验与自动复盘归档收口。

## 2026-12-05 · PG16 证据复用与 L9 函数预检

- 已完成改动。[验证规则](VALIDATION.md#按每项检查的输入决定复用)按套件核对外部夹具、入口和环境，固定 dev 推送命令和 SHA 回读，远端别名与 URL 同样受防删保护。[构建清理](../guides/开发与贡献.md#工作树与构建产物管理)要求目录与 APK 分开列清单，再逐项核准生成物。
- 当前提交与状态。本次以 `b883d4f2` 为基线，在隔离 PG16 上重跑[合成回归](../../supabase/tests/l9_catalog_test.mjs)，6 个场景全部通过，包含双方搜索路径和旧快照缺字段检查。上一轮 18 个函数签名及 40 项契约的原始日志保留在原验收目录。
- 下一步。后续数据库变更按新入口留存本轮证据。本轮本机原始测试日志、两端快照和对比结果在 Git 忽略的 `artifacts/2026-12-05-v2.0.0-L9-门禁回归/`，历史 L9 证据保留原样。

## 2026-12-04 · v2.0.0+166 正式发布

- 已完成改动。正式课业加密同步已发布，MuMu 和华为保数据覆盖通过。`dev` 文档收口已同步正式状态、使用边界和待补证进度，并建立[文档验收门禁](VALIDATION.md#docs-acceptance)。
- 当前提交与状态。正式包对应 `af81f15c3180b0a7391188b1a9a38fcc45d13dce`，原 Tag 已完成同 SHA 严格全量复验。发布收口 [PR #95](https://github.com/arrry-07/chaoxing-journal/pull/95) 合入 `41241b0d`，PR 与主线快检通过，正式包哈希、设备和三渠道证据见[正式发布验收](../reviews/2026-12-04-v2.0.0-正式课业加密同步正式发布验收记录.md)。
- 下一步。观察手动通道一周后再议稳定晋升。下阶段方向为移动端 UI，恢复副本自助导出和首登、自然 Doze 等缺证项见[路线图](../ROADMAP.md)与[反馈台账](../待处理体验反馈.md)。

## 2026-12-04 · v1.99.2+165 候选收口

- 已完成改动。L8s 双端通过，L9 两份生产迁移已部署和精确清理测试数据。L10 双 ABI 候选完成隔离生产冒烟、MuMu 和华为保数据覆盖，以及华为强制深度 Doze 投递验证。
- 当前提交与状态。候选 `9072cf36fb038cfe400706996f6ffb24e00d75aa`，APK SHA-256 `8dd284a14f870f7defaab9adfd49f201f7c4f2ac5c3ff742574afc8403e30048`。验收、截图及缺证项见 [L10 报告](<D:/campus-tools/build-work/cx-v1991/evidence/l10/2026-12-04-v1.99.2-L10-候选终验与W7真机证据.md>)。
- 下一步。候选已随 2.0.0 正式发布。首登第二轮被人工验证中断，在自然低频窗口补证。W6 冷态 8,971 ms / 88 请求，暖态中位 5,939 ms / 71 请求。

## 2026-12-04 · v1.99.0+163 正式发布（UTC）

- 已完成改动。PR #89 发布 `v1.99.0`，当时 GitHub、Gitee 手动清单及官网同版，稳定清单保留 `1.95.0+150`。MuMu 与华为保数据覆盖、MuMu 真实刷新和更新检查、成对隔离 AVD 双端云同步、断网合并、删除零复活和密钥重置通过，已释放设备会话。
- 当前提交与状态。Tag `v1.99.0`（`3936e07f`）指向最终 `main` `05f32f1cdb473090a71e14402a0ec168c28ce149`，正式 APK SHA-256 `14eb8b4b2db2e6ca5fa719dc9a20cc7066d4203a4942f3ccbc28955a5bb84e4a`（`65,939,370` 字节）。完整证据与双渠道/四端设备记录见[正式验收记录](../reviews/2026-12-03-v1.99.0-架构降熵稳定性修复与发布提速正式发布验收记录.md)及 `D:/campus-tools/build-work/cx-v1990/`。
- 下一步。正式作业与课堂活动的 F1 已随 2.0.0 交付，L8s、L9 与候选终验见上方记录。

## 2026-12-03 · v1.98.1 系统性架构降熵与模块归一治理

- 已完成改动。在隔离工作树 `D:/campus-tools/build-work/cx-arch-governance`（分支 `refactor/v1.98.1-arch-governance`）完成 7 轮架构降熵闭环：清零全 `lib/` 4 组文件级循环依赖、`models/` 向上依赖与 35 处 `*_test.dart` 测试互引；统一超星 HTML 实体解码/UTF-16 截断、会话内存重置 SSOT、跨语言 `PlatformChannels`/`DeadlineChannelIds` 与独立 `SupabaseEndpointConfig`；修复课程中心 `/assignments/:id` 路由错误、云同步页同号冻结、每日计划/会话恢复跨账号 `accountEpoch` 隔离、变更日志损坏崩溃、脱敏规则漂移及原生 APK 主线程 I/O 与提醒桥线程归属；落地严格 Lint 与毫秒级 `test/architecture_guard_test.dart` 防回归守卫。
- 当前提交与状态。`dev` 快进至 `7bb5d011d8a45198a968e499a6017657731ced77`，GPT-6.2 Sol 跨厂商抽检未发现新增阻断，合流后定向测试 72 项通过；核对并复用 `68c148d` 同代码的 UTC 全量（Flutter 2,636 通过、1 项容量基准按配置跳过，Python 12 套通过、静态分析零告警）和 Android 本地快检。原签名双 ABI 预览 [1.98.1+162](<D:/campus-tools/build-work/cx-v1981-preview/chaoxing-journal-1.98.1.apk>) 仅在独立构建目录覆盖版本元数据，SHA-256 `0cc94d6fce88dcbdb06ceee7d13af7f0ca73921cbf2d7d5238a704723dc17499`；两端保数据覆盖和包哈希核对通过，MuMu 五页及一次真实刷新通过，华为首页和四条通知渠道体检通过，设备会话均已释放，原图和安装核验记录位于同目录 `evidence/`。
- 下一步。已随 `1.99.0+163` 正式发布。当时顺延项见[归档治理方案](../archive/plans/2026-12-03-v1.98.1-系统性架构降熵与模块归一治理方案.md)。本次预览覆盖云同步页渲染与通知渠道状态。后续云同步写入证据见上方正式版记录，自然后台投递仍待补证。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取下一项真实小修、普通 UI 迭代、数据或同步任务，在对应收口记录中填写四项：需求到可用的总时长、维护者实际投入时长、因遗漏返工的轮数、验收后回退或补修的次数。复用 Git、CI、会话和验收记录，补记模型、任务难度、设备或 CI 等待时长及首轮 MuMu 的设计方向结果。用相同口径与改造前同类任务比较，缺失项标为「未测」；已采集第 1 项跨模块 UI+性能+分发综合样本。

- **2026-12-03 · 1.99.0+163（Stage 2 正式发布，沿用历史样本日期）**。GitHub 公开时间为 2026-12-04 01:39:47 UTC。从 Stage 2 启动到 GitHub 公开及 Gitee 索引生效约 82 分钟（含 GitHub Actions 官方降级致 `push main`/Tag 累计约 18 分钟额外入队延迟与 1 次因嵌套引号修复重跑 UTC 门禁），维护者发布阶段投入为 0 次中途人工干预；首次实测单次冻结 PR、并发草稿认证回下载与 Gitee 240s 快速熔断（Step B `6m05s` vs 上版 `32m16s`），业务回退与补修均为 0 次。[GitHub 发布记录](https://github.com/arrry-07/chaoxing-journal/releases/tag/v1.99.0)

- **2026-12-03 · 1.98.0+161（L2 设置同步与发布）**。从集成 PR 发起到 GitHub 可用约 81 分钟，需求起点至可用的总时长及维护者实际投入时长未测。Opus 5.5 首审触发 1 轮阻断返工，Gemini 4 Carbon 增量复审通过。维护者接受首轮 1.97.2 首页方向，正式保数据覆装通过，发布核验期间业务回退和补修均为 0 次。

- **工作流迁移（2026-11-29）**。`main` 的 PR 和必需 CI 已由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)执行。同范围审查共用记录，压缩后重读项目入口与授权。本机 T3 派发脚本的额度回归、Magpie 新连接与工具路由冒烟均通过。后续正常 PR 核对合并门禁，并继续按上面的口径记录 L0/L1/L2 用时。
- **工作流规则（2026-11-30）**。长周期任务按单据难度选档，逐单验收后用实际合流 SHA 做集成审查。必需审查或证据缺失记为待验证。MuMu 同号中间预览记录实际构建输入与 APK 哈希，细则见[协作与发布审读](VALIDATION.md#协作与发布审读)和[MuMu 自测包](../guides/开发与贡献.md#mumu-自测包)。

- **门禁补验**。按[发版技能](../../.agents/skills/release-chaoxing-journal/SKILL.md)验过 1.94.0 国内 APK 匿名完整下载及哈希，并直接核对了既有 MuMu 每日计划原图；P0/P1 返工按风险和回归证据决定核销。T3 托管 ACP 1.5.17 分别按三个实例配置新建会话，Pro-1、Pro-2、Ultra 的 `available_commands_update` 各返回 75、82、80 个条目，四项核心技能均各出现一次（仅建会话，未请求推理）。中性「继续」的隔离回放已验证恢复钩子；真实会话自然压缩后是否主动重读仍待补证。

- **样本 ①（2026-11-28，v1.93.0+136 跨模块 UI/Clawd/统计/热路径与 Gitee 自动镜像，高风险档）**：需求到双渠道上线约 `10h`（含 30 min 海外 Runner 上传 Gitee 超时等待、维护者网页补传及会话切换恢复）；维护者投入约 6 次短操作（授权、切模型、问询与网页传 Gitee 附件）；Codex `gpt-6.2-sol` 拦截 1 轮返工清零（4 阻断 + 4 中级）后由 Gemini 4 复审补齐 4 条非空 `Isolate.run` 单测与 3 处轻提示；首轮 MuMu 早预览（`1.92.4+135`）即 `OVERALL: PASS` 0 方向回退，终版 MuMu（`1.93.0+136`）0 崩溃/0 溢出，发布后 0 回退/0 补修。

- **样本 ②（2026-11-28，v1.93.1+137 Wave A，高风险档）**：从授权到 MuMu 早预览及审图约 50 分钟，维护者补充 1 次模型约束。Pro-1 Hydrogen 执行 UI 并独立审图，Codex 完成底层和合流验证。合流补齐连续拖拽写盘交错回归，并更新 1 处旧间距断言；原签名预览首轮审图通过，包无返工。

- **样本 ③（2026-11-28，v1.93.1+137 Wave B，高风险档）**：本次接续到终版 APK 与 UTC 全量检查通过约 30 分钟，到 MuMu 终验约 49 分钟，含等待旧会话释放。维护者授权释放设备 1 次，实际投入时长未测。M4、M5 并行，GPT 首审触发 1 轮返工，终版 MuMu 实测 0 崩溃、0 溢出。
