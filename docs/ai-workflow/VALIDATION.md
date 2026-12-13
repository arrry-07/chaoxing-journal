# 持续迭代与验证范围

本规则约束开发、验收与正式发布门禁，目标是以明确检查覆盖明确风险、让有效证据跨节点复用；开发中定向测试通过不等于正式包可发布。

## 先确定本次终点

- **风险分档与默认顺延**：统一遵循全局 `staged-release-gate`；少文件若触及账号、存储、同步、时间、签名或跨模块契约仍按 L2 高风险处理。门 1 定稿的默认顺延项（既有历史问题与 P2 低概率边缘/体验项）记入 [DEV_STATE.md](DEV_STATE.md) 与[反馈台账](../待处理体验反馈.md)，不擅自返工、不阻塞收口；视觉改动在首个可运行代表页做 [MuMu 早预览](../guides/开发与贡献.md#mumu-自测包)。
- **防高频刷接口触发 `9010`**：涉及学习通请求跳过、归档、降级或解析边界时，先用离线合成夹具把所有边界跑绿，最后在 MuMu 集中做 **1 次**真实账号端到端刷新验证。
- **性能目标前置实测**：含明确耗时、帧率或体积指标的需求，在首个可运行预览即实测（关键阶段耗时、帧时间、目标 APK 字节数），超标立即定位原因。
- **包名、签名与 Gitee 联动边界**：沿用现有包名与体验签名。公开 GitHub Release 自动触发 Gitee Step A 推进两份清单（指向 GitHub 保底地址）；APK 镜像默认由本机 `--local-apk` 上传切换国内主链，或按需手动触发 `workflow_dispatch`。若当次要求仅发 GitHub，须先披露此联动，明确禁写 Gitee 时须在公开前解决冲突。独立手动写索引、手动晋升稳定清单、上传镜像、变更仓库可见性/签名/渠道策略或外传凭据、用户数据均须另行授权。
- **单清单推进**：范围明确直接执行，只在新增耗时检查或扩大范围时说明依据；同一交付范围沿用一份任务/验收记录，不随新消息、压缩或 Git 节点重复建清单。
- 复杂写任务按[任务状态与本地检查点](TASK_STATE.md)在首改前 `init`，每阶段留下结论、验证输入和下一步。缺原文、版本归属未核、验证失败或独立复核未过时记录阻塞，不得 `finish`。改动该工具运行 `python scripts/test_task_state.py -v`，本地门禁和 CI 自动发现该套件。
- 跨树交接按 [MA-1213 接入说明](TASK_STATE.md#用户级协作设施接入) 分别核对项目状态、共享记录和实际提交。

<a id="local-checks"></a>

## 开发阶段按影响选检查（本地快检）

涉及 MA-1213 工作流、任务恢复或交接时，在仓库根执行以下检查。个人同步器仅限已安装的可信环境，缺失时记录未测，CI 无须安装。

```powershell
if (Test-Path "$HOME/.config/magpie/sync_global_rules.py") { python "$HOME/.config/magpie/sync_global_rules.py" --check }
python scripts/test_task_state.py -v
python scripts/check_docs_freshness.py
python scripts/check_repo_safety.py --worktree
git diff --check
```

共享流程变更另用隔离仓库两棵树验证同 ID、漂移拒绝、交接确认和提交可达性。项目单测不覆盖用户工具。分别报告实测、模拟和未测，配置一致不能证明客户端已加载。

- **纯文档 / 静态文案**：核对最终 Diff、受影响链接与命令/边界一致性；应用文案核查实际显示场景与断言。
- **局部业务改动**：在 `local_app` 按范围格式与分析，运行 `flutter test --no-pub --timeout 30s test/<相关用例>.dart`（主仓现已位于英文路径 `D:\codex\chaoxing-journal`；若克隆在含中文路径下用 `dart analyze <目标>`，勿裸跑 `flutter analyze`）。需统一编排、Python 脚本测试或进程树超时时，跑 `python scripts/verify_local_gate.py --tests <相关测试>`（含格式、静态分析、安全、文档新鲜度与自动发现的 `scripts/test_*.py`；默认单测 30s、外层定向 300s / 全量 900s，Windows 全量默认 `--concurrency 2`，全步 UTF-8）。
- **共享契约与集成前重跑全量**：触及主题、全局路由、公共组件、共享 Store、更新或提醒策略，或影响范围未明时，Stage 1 收口前须对最终源码重跑全量 UTC 门禁。日常集成 PR 与正式冻结 PR 前同样核对各自最终输入的全量 UTC 结果（有效证据可复用，正式冻结加 `--release`）。三时区套件与完整 Android 矩阵由 PR、`main` 与 Tag CI 承接。

<a id="pwsh-utc-gate"></a>

### PowerShell UTC 门禁

在仓库根目录用独立 PowerShell 7 进程执行（结束后退出以免污染后续 `$env:TZ`；任一步非零即停）：

```powershell
$env:TZ = 'UTC'
python scripts/verify_local_gate.py --mode full
```

正式冻结 PR 检查：

```powershell
$env:TZ = 'UTC'
python scripts/verify_local_gate.py --mode full --release
```

- **截图基线测试（强制 `TZ=UTC`）**：单独运行 28 张页面/画廊截图测试在 `study_assistant-1.1.0/local_app` 执行 `$env:TZ = 'UTC'; flutter test --no-pub test/goldens/`（Git Bash 用 `TZ=UTC flutter test --no-pub test/goldens/`）；非 UTC 进程会被前置守卫立即打红，本地全量门禁默认全跑，Ubuntu CI 通过 `--exclude-tags golden` 排除（细则与已知限制见[界面设计规范](../guides/界面设计规范.md)）。
- **Android/Kotlin 本地缓存快检**：涉及 `android/`、Kotlin、Manifest 或通知/后台桥接改动，Stage 1 与返工推送前统一执行 `python scripts/run_android_tests.py --local-fast`（自动增量同步至持久化 ASCII 缓存目录、离线 `flutter pub get` 后重写转义 `android/local.properties` 根除 `[PropertyEscape]`，一次跑通 `:app:testDebugUnitTest`、`:app:compileDebugAndroidTestKotlin`、`:app:lintDebug`；支持 `--clean-cache` 与 `--gradle-tasks`）。
- **旧通知点击兼容（30 天退役计时红线）**：正式版自 `1.6.72+54` 起由 `ReminderClickActivity` 接新通知，但旧通知仍可能指向 `ReminderClickReceiver`。从**稳定通道**晋升至 `1.99.0` 或更高版本起，至少再发布 **2 个正式版且满 30 天**后，方可先原样迁移三个 Intent 常量到 Activity/Router 并更新调用方，再删除 Receiver、Manifest 声明与测试。[ADR-0006](../adr/0006-reminder-click-receiver-retirement.md)

定向回归起点（涉及共享状态、跨模块依赖或影响不明时主动扩大）：

| 改动 | 开发时先验证 | 扩大范围的信号 |
| --- | --- | --- |
| 文档、说明、工作约定 | 最终 Diff、链接、命令与边界一致性 | 命令、权限、发布顺序或 CI 变化不止查拼写 |
| 局部 UI、日期标题和卡片 | 相关组件、排序不变、语义及受影响的窄屏/大字场景 | 共享控件、导航、筛选/排序变化扩大调用方回归 |
| 登录、同步、持久化、共享 Store | 原问题与失败边界（取消/注销、旧数据保留、并发提交） | 账号代次、数据库、共享状态或解析变化须做集成回归 |
| 截止时间、状态、提醒 | 分类边界、未知状态与日历/统计/提醒调用方 | 时间/时区处理变化补上海/洛杉矶跨时区证据 |
| Android 原生、后台、Manifest/依赖 | `python scripts/run_android_tests.py --local-fast` 及平台场景 | API 兼容、迁移、系统行为或工具链变化扩大设备原生验证 |
| 更新源、清单、分发脚本或工作流 | 受影响的 Dart/Python/PowerShell/工作流契约与回退 | 版本身份、校验或安装边界变化补产物与更新路径验证 |

- 缺陷修复保留能复现原问题的行为回归（移除防线须真实报红），按功能模块就地维护测试；架构分层与禁止按版本新建快照测试由 `architecture_guard_test.dart` 机检，UI 规范由 `ui_design_system_guard_test.dart` 机检。Kotlin 行为须跑真实原生编译与单测，禁止以源码文本匹配替代。

<a id="docs-acceptance"></a>

## 文档验收门禁

1. **日常收口**：按最终 Diff 的用户行为、数据边界、命令、权限与发布阶段，对照[文档事实源](../README.md#ssot)同步受影响文档，在任务记录写明更新项或核对准确依据。
2. **全量整理**：以 `git ls-files -- '*.md'` 及其他跟踪说明/许可建立基线清单，逐份核对现行文档；归档与只读上游摘取仅核分类、链接与历史标签，保留原版本事实。
3. **可复核记录**：每份现行文档标注「已更新 / 核对后仍准确 / 缺证待补」及真源（源码/测试/Git/CI/回执/设备原证），确保跟踪清单无漏项。
4. **机检与审查**：运行 `python scripts/check_docs_freshness.py`、`python scripts/check_repo_safety.py --worktree` 与 `git diff --check`；涉及版本/分发时补对应契约检查。全量整理或实质修改核心边界/发布授权/门禁规则时，安排 1 次独立只读审查（有同范围审查则合并），返工后对新候选 SHA 增量复审。
5. **放行条件**：现行文档遗漏、关键事实缺证、口径冲突、机检失败或缺少适用独立审查 PASS 时停在本地（产品已知缺证按台账如实注明）。

<a id="dev-日常推送门禁"></a>

### dev 日常推送门禁

本地阶段检查点及限定本地的任务不进入本节。复杂任务的检查点授权不含远端操作。另有日常集成授权时，先核对待推范围内每笔提交均可交付，禁止夹带其他本地任务。符合条件的 `dev` 日常集成完成改动、通过适用检查与复核并提交后直接轻量推送（无需重复请示）。

0. **按阶段同步状态**：核对[文档验收门禁](#docs-acceptance)；阶段收口或中断交接更新 [DEV_STATE.md](DEV_STATE.md)（≤5 条），里程碑/打包/发版同步 `PROJECT_STATE.md`。同阶段规则更新与验收补记集中推送；PR 在跑 CI 时非紧急文档等下次推送（影响合并/发布/安全判断的更正及时推并核新 HEAD CI）。
1. **安全检查**：核对 `git status` 与提交 Diff，由 `scripts/check_repo_safety.py` 与 `.githooks/` 底层拦截凭据、Cookie、账号响应、敏感日志、`docs/feedback/`、`scripts/demo-video/`、`docs/Gemini的迭代优化方案/` 与 `.apk`。
2. **分支与 SHA 核对**：确认 `git symbolic-ref --quiet HEAD` 为 `refs/heads/dev` 且 `git rev-parse HEAD` 与已验提交一致后，执行 `git push origin HEAD:refs/heads/dev`（`.githooks/pre-push` 拦截删除任意远端目标的 `dev`），再运行 `git ls-remote --exit-code origin refs/heads/dev` 逐字回读远端 SHA；不一致即停并复验。
3. **回复末尾固定两行**：最新 `origin/dev` 完整 SHA 与简短信息；`https://github.com/arrry-07/chaoxing-journal/compare/main...dev` 及核心修改文件的 `dev` 直达链接。

<a id="版本号与迭代分级规则"></a>

## 版本号与迭代分级规则

- **格式与机检**：正式版与 `dev` 包统一使用无前导零三段整数 `X.Y.Z+build`（Tag `vX.Y.Z`，禁 `-dev.N`，`Y <= 99`；历史 `v1.8.01–v1.8.09` 仅由 `gitee_release_sync.py` 兼容）。格式、`AppVersion` 与正式文档一致性由 `check_release_metadata.py` 机检；`docs/plans/` 与 `handoffs/` 命名及 `dev` 态禁提前冠名未授权 `Z==0` 正式版号由 `check_docs_freshness.py` 机检。
- **构建号与同修订预览**：新修订、Stage 1 终版候选与正式发布递增 `+build`（正式版高于此前全部正式与 `dev` 包）；同一 `dev` 修订内仅本地 MuMu 原签名覆盖的中间预览可同号，按 [MuMu 自测包](../guides/开发与贡献.md#mumu-自测包)绑定构建输入与 APK SHA-256。纯文档、调研、方案、重复跑测或跨提交不构成升版理由。

| 递增位 | 适用阶段 | 示例 | 同步范围与清单联动 |
| --- | --- | --- | --- |
| **修订号 `Z`**（`Z+1`） | `dev` 自测与日常集成 PR（每 1–3 个修订可开集成 PR 跑全量 CI） | `2.1.0+168 → 2.1.1+170` | 仅同步 `pubspec.yaml`、`AppVersion` 与 `DEV_STATE.md`；正式文档与 Gitee 清单维持当前正式版不变；CI 传 `--allow-dev` 豁免未标记的 `Z>0` |
| **次版本号 `Y`**（`Y+1` 且 `Z=0`，上限 `99`） | Stage 2 正式发布（须维护者明确指令） | `2.1.1 → 2.2.0` | 冻结全套正式文档（`CHANGELOG`/`README`/安装指南），公开后自动推进 `update-stable.json` 和 `update-manual.json` |
| **主版本号 `X`**（`Y=99` 进位或跨代跃迁） | Stage 2 跨代正式发布 | `1.99.0 → 2.0.0` | 同上 |

## 集成验收与正式发布

- **重验原则与 CI 范围**：最终集成验收须在集成输入上核对真实需求、Diff、调用方与原始日志，不以代理摘要或总测试数替代。`flutter-checks.yml` 响应目标为 `main` 的 PR、`push main`、正式 Tag 与手动运行（日常 `dev` 不触发），拆分为 `gate-scope-and-metadata`、4 个并行重型任务（`pure-dart-packages`、`flutter-app-tests`、`android-native-checks`、`android-apk-abi-packaging`）与规则集必过同名汇总任务 `Analyze, test and build Android`（`if: always()`）。仅含 `docs/`、`.agents/` 与白名单根文件时自动走文档快检（具体白名单见 [CI 定义](../../.github/workflows/flutter-checks.yml)）；非 Tag 运行 `--allow-dev`，Tag CI 严格运行 `--tag <tag>` 并解引用校对 `HEAD`，仅当同一 `main` push `run_id` + `run_attempt` 的 4 个重型任务与汇总任务全绿时才允许 fail-closed 复用重型矩阵；既有 Tag 工作流缺陷复验按[发布手册 v2.0.0 案例](../../.agents/skills/release-chaoxing-journal/references/release-runbook.md#lessons-from-v200)记录。
- **产物与绑定**：正式 APK 须来自最终 `main` 的干净构建输入、锁定依赖、正常入口与原签名，打完后运行 `python scripts/verify_apk_and_report.py <apk> --expected-version <X.Y.Z+CODE>`（可附 `--write-sha256sums`）一次性校验包身份/双 ABI/16 KiB 对齐/CRC/v2 签名/SHA-256。候选包仅在全部构建输入（含版本、签名配置、参数与提交派生元数据）与最终 `main` 一致且哈希未变时可绑定，否则重建；CI Debug APK 不能替代正式 Release APK。构建目录与清理见[工作树与构建产物管理](../guides/开发与贡献.md#工作树与构建产物管理)。
- **两阶段门禁**（完整逐步骤手册见[发版技能](../../.agents/skills/release-chaoxing-journal/SKILL.md)、[发布手册](../../.agents/skills/release-chaoxing-journal/references/release-runbook.md)与[Gitee 分发细则](../../.agents/skills/release-chaoxing-journal/references/gitee-distribution.md)）：
  - **Stage 1（开发、验收与日常集成）**：日常停在已验证的 `dev`。「做到发布前」须对最终输入核对[本地 UTC 全量门禁](#pwsh-utc-gate)（有效证据可复用），再创建/续用 `dev → main` PR 并跟进 CI 与审查。GitHub [规则集](https://github.com/arrry-07/chaoxing-journal/rules/28336562)对 `main` 强制 PR + `Analyze, test and build Android` 零绕过：**严禁对 `main` PR 使用 `[skip ci]`，发版收口文档亦严禁直推 `main`**。获合并授权并验绿 `main` CI 后，冻结与发布归 Stage 2。
  - **Stage 2（正式发布，须维护者明确指令）**：业务源码与测试严格只读，发现缺陷即退回 `dev` 修复重审。
    1. **预检与单次冻结 PR**：一次性核对远端 Tag/Release/设备构建号、`GITEE_TOKEN` 可达（绝不回显）与官网备用同步授权；当 `origin/main` 已是已审 `dev` 祖先时，直接在 `dev` 补 `CHANGELOG.md` 并跑 `python scripts/freeze_release.py --apply --mode formal --version <X.Y.Z+build>`（写入 `# formal-release:` 标记；后续 `--mode dev` 自动移除），只开一轮冻结 PR（对比 `<已审dev_SHA>..HEAD` 仅改版本与发布文档可复用原审查）并过[正式冻结 UTC 门禁](#pwsh-utc-gate)。Hotfix 从最新正式 Tag 起步并回流 `main` 与 `dev`。
    2. **隔离双端与设备会话**：双端同步与断网（飞行模式/关 WLAN）固定用成对隔离 AVD（`cx-journal-iso35` + `cx-journal-fb015-peer35`），单端破坏性测试用单台隔离 AVD，**严禁对依赖 TCP 桥接的 MuMu 断网**。在 `main` CI 期间可预检保数据设备连接与华为锁屏，打双 ABI 正式包并完成保数据覆盖验收后，对保数据设备执行 `orca emulator kill` 释放设备辅助进程（临时隔离 AVD 用 `orca emulator shutdown`）。
    3. **Tag 并发与 Gitee 索引+本机默认镜像**：推不可变 Tag 触发严格 Tag CI（元数据与解引用必跑；仅同一 `main` push `run_id`/`run_attempt` 全量绿灯时复用重型矩阵），同时可建 Draft Release 传资产并验证认证回下载。Tag CI 全绿后方可公开并设 `latest`，随后验证 GitHub 匿名下载。`release: published` 自动触发 Gitee Step A（`--mode index --promote-stable`）秒级推进双清单到 GitHub 保底地址；随后默认在本机运行 `--mode latest --local-apk <已验正式包> --upload-missing --promote-stable` 上传镜像并切换国内主链（或按需网页补传 + `workflow_dispatch(mode=latest, promote_stable=true)`）。回读两份清单的版本、Gitee 主链、GitHub 备用链，并匿名完整下载镜像核对字节数和 SHA-256。`SITE_DISPATCH_TOKEN` 跳过时按授权触发官网备用工作流并回读 `release.json`。
- **发布后自动复盘（长期授权，无需提醒）**：每次正式发布并核验完自动在 `docs/reviews/` 产出 `YYYY-MM-DD-vX.Y.Z-发布复盘与防再犯清单.md`（从状态页与发布手册链接），仅将可复用门禁写回 `release-runbook.md`（范例见 `Lessons from v2.1.0`），随收口文档走正常 `dev → main` PR，并在最终回复逐项列出复盘改动供维护者否决；用户偏好、授权边界与模型路由未经明确要求绝不修改。收口归档按[发布收口与归档](../README.md#发布收口与归档)执行。

## 协作与发布审读

- **派工前核权限与防套娃**：派独立审查前先确认执行方具备只读 Git/文件及必要日志截图访问权。仅在独立勘察、零交集并行实现或冻结差异审查有收益时并行，先划定文件/缓存/设备归属；写改与审查禁子代理套娃（仅跨 10+ 文件复杂执行可放行只读勘察孙代理）。
- **审查记录与四要素留白**：同范围同候选共用一份记录（风险档、基线、候选 HEAD、审查员、结论、阻断项、证据缺口；复审聚焦 P0/P1 与直接调用方）。给强推理审查模型的提示词只给四要素：目标、事实源（Diff 锚点与真源）、硬红线（只读/禁扫归档/禁再派）、输出标准，不塞死板清单或上游主观解释。
- **发布审读复用**：独立审查已覆盖最终源码 HEAD 且后续仅冻结版本/发布文档时，默认沿用 PR 终审结论，无需重复发版后审读；仅打包参数/文档实质偏离或维护者点名时补审并单列「发布审读」。

## 按每项检查的输入决定复用

| 证据 | 必须核对的输入或对象 |
| --- | --- |
| 测试、静态分析 | 实际读取的源码、依赖、测试/夹具、资源、锁文件、命令与工具环境（Git 敏感命令另核 Git 范围） |
| 构建 | 全部构建源码、资源、版本、锁文件、构建参数/环境、签名身份与现存输出哈希 |
| 安装与设备运行 | 精确 APK 哈希、设备/API、数据/权限状态与测试场景 |
| CI、Tag、Release、Gitee 索引与镜像 | 当前提交、Tag 指向与实时远端状态（本地缓存不能代替远端回读） |

- **按输入复用、保守扩大**：仅在成功、原始日志完整且输入可证实时复用，区分「本轮新跑 / 核对后复用 / 失败 / 未验证或跳过」；绝不伪造缓存指纹或谎称命中工具缓存，依赖不明时保守重跑。
- **PG16 契约按套件复用**：逐套核对入口、迁移顺序、前置 SQL、PG16 小版本/扩展/角色、Node 与 `pg` 版本、环境开关（如 `FB017_TEST_WITHOUT_LOCK`）及跨目录夹具（如[反馈套件](../../supabase/tests/feedback_reports_test.mjs)读取 `study_assistant-1.1.0/local_app/test/fixtures/` 下的 `feedback_text_cases.json`、`recovery_code_cases.json`、`sync_diagnostics_w8.json`、`sync_diagnostics_verification_enums.json`）；仅重跑输入变化套件，无法划清时全跑相关套件。

### L9 数据库函数指纹预检

L9 数据库函数指纹采集与对比的完整 PowerShell 命令清单已统一归档至[发布手册 L9 章节](../../.agents/skills/release-chaoxing-journal/references/release-runbook.md#l9-数据库函数指纹预检)（使用[采集 SQL](../../scripts/l9_catalog.sql)与[离线对比入口](../../scripts/compare_l9_catalog.mjs)）。

## 停止条件与长期维护

- **必停与顺延**：本版承诺、必需验证、CI、数据安全、签名或升级兼容失败/缺证时立即停止对应发布动作；范围外历史问题、P2 低概率边缘项与缺自然样本按门 1 约定入 `DEV_STATE.md` 与[反馈台账](../待处理体验反馈.md)顺延并如实披露（合成/故障注入/自然观察分标）。
- **外部失败先查状态**：环境/网络故障保留错误并核查远端对象后再决定重试或换法，防止重复发布；重试次数不是跳过门禁的理由。Gitee 同步失败仅阻断双渠道完成声明，不覆盖已验 GitHub 发布结果。MuMu 足以满足常规验收，真机/Doze 等缺口按范围披露（不做 TalkBack）。
- **测试质量与成效记录**：新增测试须覆盖真实行为或失败边界，绝不靠扩大 skip 或削弱断言提速。阶段收口在 [DEV_STATE.md](DEV_STATE.md#工作流成效观察) 补记真实成效样本。

具体命令见[开发与贡献](../guides/开发与贡献.md)，历史结果见[验收导航](../验收.md)，日常 `dev` 推进见 [AGENTS.md](../../AGENTS.md)。正式发布以维护者当次明确指令为准。
