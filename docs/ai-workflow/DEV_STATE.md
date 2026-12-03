# dev 本地状态

> 阶段收口或停机交接提交时更新本文件（同一阶段中间小提交无需重复刷写）；只保留最近 5 条，更早记录随发布收口归档。
> 每条固定三段：已完成改动 / 当前 commit 与状态 / 下一步待办，每段 1–2 句。
> 只写下一个 AI 接手需要的结论与证据指针（commit、APK SHA-256、构建/截图目录路径各一次），不写操作流水、逐项实测叙述和原始日志；详细测试记录留在构建目录或对应计划/验收文档。

## 2026-12-03 · v1.98.1 系统性架构降熵与模块归一治理（隔离 worktree 收口）

- 已完成改动。在隔离工作树 `D:/campus-tools/build-work/cx-arch-governance`（分支 `refactor/v1.98.1-arch-governance`）完成 7 轮架构降熵闭环：清零全 `lib/` 4 组文件级循环依赖、`models/` 向上依赖与 35 处 `*_test.dart` 测试互引；统一超星 HTML 实体解码/UTF-16 截断、会话内存重置 SSOT、跨语言 `PlatformChannels`/`DeadlineChannelIds` 与独立 `SupabaseEndpointConfig`；修复课程中心 `/assignments/:id` 路由错误、云同步页同号冻结、每日计划/会话恢复跨账号 `accountEpoch` 隔离、变更日志损坏崩溃、脱敏规则漂移及原生 APK 主线程 I/O 与提醒桥线程归属；落地严格 Lint 与毫秒级 `test/architecture_guard_test.dart` 防回归守卫。
- 当前提交与状态。分支基于 `dev` (`fc8a8c0`) 分批独立提交并经独立只读审查首轮拦截修复与增量复核通过；`TZ=UTC python scripts/verify_local_gate.py --mode full`（自动发现 12 个 Python 套件 + 2,636 个 Flutter 用例 + `dart analyze lib test tool` 零告警 + L0 行数预算 62/80）与 `python scripts/run_android_tests.py --local-fast`（含新增 `JavaPoliciesTest.kt`）全部实测通过，方案与决策见 [治理方案](../plans/2026-12-03-v1.98.1-系统性架构降熵与模块归一治理方案.md)、[ADR-0001](../adr/0001-layered-module-dag-and-cross-language-ssot.md)、[ADR-0002](../adr/0002-enforceable-architecture-and-test-seam-hygiene.md)。
- 下一步。待维护者审阅确认隔离分支 `refactor/v1.98.1-arch-governance` 后快进合入 `dev` 并做 MuMu 保数据覆盖实测；Supabase 服务端云同步密钥辅助函数与未挂载路由去留按方案第五节待确认清单单独决策。

## 2026-12-03 · 发布提速三项改造与跨宿主/T3 工作流优化

- 已完成改动。① 门 1 开工约定默认顺延边界（P0/本轮承诺及新引入无争议 P1 必修，既有问题与 P2 默认记账顺延）；② 双端断网固定走成对隔离 AVD（`cx-journal-iso35` + `cx-journal-fb015-peer35`），单端破坏性可用单台隔离 AVD，验收后主动 `device_close(shutdown=false)` 释放锁；③ `gitee-release-sync.yml` Step B 改单次有界上传（`--upload-retries 0 --upload-timeout 240` + 低速熔断），`gitee_release_sync.py` 禁用 Windows GCM 阻塞、限定 askpass 仅响应 `https://gitee.com` 并拒绝 `--mode index` 混传补传参数，`flutter-checks.yml` 补纯文档 `--no-renames` fail-closed 快速通道与 Stage 2 直进单冻结 PR，同步跨宿主（Claude/Codex/Antigravity 全 9 实例/Magpie）规则及 `wait_t3_tasks.py` 百分号 ID 兼容修复。
- 当前提交与状态。首轮双审（Opus 5.5 `high` + GPT-6.2 Sol `xhigh`）拦截与 GPT-6.2 Sol (`high`) 增量复审的跨目录重命名、`--mode index` 防呆、askpass 主机校验（含 `.cmd`/`.sh` 双分支子进程实跑）、worktree 清理顺序及单/双端 AVD 口径对齐均已修复核销；本地门禁、清单 70 项与 T3 调度 68 项全绿并推送 `origin/dev`。
- 下一步。下次 PR/发版时在 GitHub Actions 线上核验 `full_ci=false` 快速通道与真实 Gitee 跨境单次熔断表现。

## 2026-12-03 · v1.98.0+161 正式发布

- 已完成改动。交付首页置顶与课程设置加密同步、首页整理和同步报告误报修复。主 MuMu 与华为正式包保数据覆装通过。
- 当前提交与状态。Tag 指向正式构建输入 `a8b1b60e48981034d73124620fa7753363c4fd80`，APK SHA-256 `7279fa30bf69778c0d3b78505144deeadd5f93ba89476e67767224036661b4c6`。分发状态和本机证据路径见[正式验收记录](../reviews/2026-12-03-v1.98.0-置顶与课程设置加密同步正式发布验收记录.md)。
- 下一步。后续云同步范围、Clawd 气泡与自然样本按[反馈台账](../待处理体验反馈.md)推进。旧隔离 MuMu 索引 4 的本机同步设置待设备恢复后重置。

## 2026-12-03 · v1.97.4 FB-015 第二阶段验收

- 已完成改动。置顶与课程配置端到端加密同步。生产迁移、双端置顶顺序、课程归档、离线字段合并、删除回读及暂停恢复重置通过。
- 当前提交与状态。预览源码 `333f3e3`，原签名 APK SHA-256 `d68b2af264b7501f6b6c645748c0734b13d43f65ad5f91728500420291f77ca8`，主 MuMu 和华为保数据覆装通过。隔离验收与回执见 `D:/campus-tools/build-work/cx-v1974/acceptance-ledger.md`。
- 下一步。Stage 1 收口至 dev。正式发布按验证规则单独推进。独立 MuMu 索引 4 的 ADB 仍离线，验收由新建的 Android 35 隔离模拟器接替。

## 2026-12-03 · v1.97.3 A 收口与 FB-015 第二阶段合流（等待维护者勾选）

- 已完成改动。A：R1b 的 a（首页左边条范围、置顶优先、日历恢复 1.97.0）和 b（逾期组按账号）合入 dev；2 条时区依赖测试、1.97.2 引入的夜间气泡测试、过期 formal-release 标记和 5 个未格式化文件一并修正；L1 审查（GPT-6.2 Sol）核销 a、b，P2 已修，判 BLOCK 的 P1 为 1.97.0 即有的 Clawd 气泡遮挡筛选胶囊。B：服务端 39 片置顶整组 CAS 与客户端在本地分支 `fb015-phase2`（worktree `D:/campus-tools/build-work/cx-fb015-p2-int`）合流，L2 审查（Opus 5.5）P0（提交尾部暂停致内存与磁盘分叉）已修，增量复审（Gemini 4 Carbon）PASS。另确诊 v1.6.72 起存在的"同步状态记录需要处理"误报，复现用例在诊断 worktree 提交 `a852f06`。
- 当前提交与状态。dev `2f7dd2b`（1.97.3+159），UTC 全量 2545 通过；原签名预览 `D:/campus-tools/build-work/cx-v1973/preview-d745623/chaoxing-journal-1.97.3.apk`（SHA-256 `36a905de388db5fed0d29bb56214262b418875acdb3b61abd83fe1a69bec5d18`）已保数据覆盖 MuMu。`fb015-phase2` HEAD `f513961`，UTC 全量 2594 通过、PG16 设置 11/11 与待办 11/11；生产迁移未部署，`fb015-phase2` 未推送远端。
- 下一步。待维护者决定：A 的气泡遮挡是否豁免、误报是否本轮修；B 的 P2-1 至 P2-5 修哪些。之后 A 开 `dev → main` PR，B 返工后申请单独授权部署生产迁移并做隔离双端验收，正式版仍须维护者另行下达发版指令。

<a id="工作流成效观察"></a>

## 工作流成效观察

各取下一项真实小修、普通 UI 迭代、数据或同步任务，在对应收口记录中填写四项：需求到可用的总时长、维护者实际投入时长、因遗漏返工的轮数、验收后回退或补修的次数。复用 Git、CI、会话和验收记录，补记模型、任务难度、设备或 CI 等待时长及首轮 MuMu 的设计方向结果。用相同口径与改造前同类任务比较，缺失项标为「未测」；已采集第 1 项跨模块 UI+性能+分发综合样本。

- **2026-12-03 · 1.98.0+161（L2 设置同步与发布）**。从集成 PR 发起到 GitHub 可用约 81 分钟，需求起点至可用的总时长及维护者实际投入时长未测。Opus 5.5 首审触发 1 轮阻断返工，Gemini 4 Carbon 增量复审通过。维护者接受首轮 1.97.2 首页方向，正式保数据覆装通过，发布核验期间业务回退和补修均为 0 次。

- **工作流迁移（2026-11-29）**。`main` 的 PR 和必需 CI 已由 GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)执行。同范围审查共用记录，压缩后重读项目入口与授权。本机 T3 派发脚本的额度回归、Magpie 新连接与工具路由冒烟均通过。后续正常 PR 核对合并门禁，并继续按上面的口径记录 L0/L1/L2 用时。
- **工作流规则（2026-11-30）**。长周期任务按单据难度选档，逐单验收后用实际合流 SHA 做集成审查。必需审查或证据缺失记为待验证。MuMu 同号中间预览记录实际构建输入与 APK 哈希，细则见[协作与发布审读](VALIDATION.md#协作与发布审读)和[MuMu 自测包](../guides/开发与贡献.md#mumu-自测包)。

- **门禁补验**。按[发版技能](../../.agents/skills/release-chaoxing-journal/SKILL.md)验过 1.94.0 国内 APK 匿名完整下载及哈希，并直接核对了既有 MuMu 每日计划原图；P0/P1 返工按风险和回归证据决定核销。T3 托管 ACP 1.5.17 分别按三个实例配置新建会话，Pro-1、Pro-2、Ultra 的 `available_commands_update` 各返回 75、82、80 个条目，四项核心技能均各出现一次（仅建会话，未请求推理）。中性「继续」的隔离回放已验证恢复钩子；真实会话自然压缩后是否主动重读仍待补证。

- **样本 ①（2026-11-28，v1.93.0+136 跨模块 UI/Clawd/统计/热路径与 Gitee 自动镜像，高风险档）**：需求到双渠道上线约 `10h`（含 30 min 海外 Runner 上传 Gitee 超时等待、维护者网页补传及会话切换恢复）；维护者投入约 6 次短操作（授权、切模型、问询与网页传 Gitee 附件）；Codex `gpt-6.2-sol` 拦截 1 轮返工清零（4 阻断 + 4 中级）后由 Gemini 4 复审补齐 4 条非空 `Isolate.run` 单测与 3 处轻提示；首轮 MuMu 早预览（`1.92.4+135`）即 `OVERALL: PASS` 0 方向回退，终版 MuMu（`1.93.0+136`）0 崩溃/0 溢出，发布后 0 回退/0 补修。

- **样本 ②（2026-11-28，v1.93.1+137 Wave A，高风险档）**：从授权到 MuMu 早预览及审图约 50 分钟，维护者补充 1 次模型约束。Pro-1 Hydrogen 执行 UI 并独立审图，Codex 完成底层和合流验证。合流补齐连续拖拽写盘交错回归，并更新 1 处旧间距断言；原签名预览首轮审图通过，包无返工。

- **样本 ③（2026-11-28，v1.93.1+137 Wave B，高风险档）**：本次接续到终版 APK 与 UTC 全量检查通过约 30 分钟，到 MuMu 终验约 49 分钟，含等待旧会话释放。维护者授权释放设备 1 次，实际投入时长未测。M4、M5 并行，GPT 首审触发 1 轮返工，终版 MuMu 实测 0 崩溃、0 溢出。
