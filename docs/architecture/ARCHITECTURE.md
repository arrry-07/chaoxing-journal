# 学习通课业手记 · 架构导航（人机共用）

- **基线 Commit**　架构总图与同步数据流锚定 `88e352614b1ca5a75e24f446cd9503b368345191`（2.1.1 dev 业务候选）。SQLite v11 物理表图锚定 `48ebea4`，架构漫游锚定 `13d2a94`。
- **更新日期** 2026-12-05
- **图件与发布身份**。候选和已公开版本分别见[当前工程状态](../ai-workflow/PROJECT_STATE.md)。
- **适用范围**：`study_assistant-1.1.0/local_app/`（Flutter 业务层与 Android 原生宿主/后台层）、`scripts/` 与 `.github/workflows/` 门禁及分发链路；`references/xuexitong-cli/` 仅作只读上游协议参考

## 架构与数据流图入口

![项目架构图](./architecture.svg)

- 交互式架构总图：[打开交互式架构图](./architecture.html)

![课业同步与提醒数据流](./sync-reminder.dataflow.svg)

- 交互式同步与提醒数据流子图：[打开同步与提醒交互式数据流图](./sync-reminder.dataflow.html)

![原生提醒 SQLite v11 物理表结构](./reminder-db.erd.svg)

- [原生提醒 SQLite 物理表结构](./reminder-db.erd.html)结构定义见 [reminder-db.erd.json](./reminder-db.erd.json)。

![源码联动架构漫游（浅色首帧预览）](./architecture-tour-still-1-light.svg)

- 源码联动架构漫游（39 秒，5 节拍串联前后台入口、时间信任、`mutationVersion` 与静音窗投递）：
  - Stage 交互式播放器：[打开架构漫游 Stage 播放器](./architecture-tour.stage.html)（分镜编排：[`architecture-tour.story.json`](./architecture-tour.story.json)）
  - 双主题动态 SVG：[浅色动态](./architecture-tour-light.svg) · [深色动态](./architecture-tour-dark.svg) ｜ 双主题静态首帧：[浅色静态](./architecture-tour-still-1-light.svg) · [深色静态](./architecture-tour-still-1-dark.svg)
  - 本地 1080p 60fps 演示短片位于 `scripts/demo-video/chaoxing-journal-architecture-tour.webm`。

<details>
<summary>根 README.md 可直接嵌入的双主题 &lt;picture&gt; 代码片段（不改动现有 README 结构）</summary>

```markdown
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/architecture/architecture-tour-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="./docs/architecture/architecture-tour-light.svg">
  <img alt="学习通课业手记 · 核心架构与防脏写提醒漫游" src="./docs/architecture/architecture-tour-light.svg">
</picture>
```

> 若目标渲染环境不支持动态 SMIL/CSS 动画 SVG，可将上述 `srcset` / `src` 替换为 `./docs/architecture/architecture-tour-still-1-dark.svg` 与 `./docs/architecture/architecture-tour-still-1-light.svg`。

</details>

---

## 一、分层与模块职责表

| 分层 / 模块 | 核心目录或入口文件 | 职责边界 |
| --- | --- | --- |
| 应用入口、壳层与导航路由 | `study_assistant-1.1.0/local_app/lib/main.dart`、`lib/src/app/study_assistant_app.dart`、`lib/src/navigation/app_router.dart` | `main.dart` 仅承载前台 `main` 与后台无界面 `backgroundMain` 双入口；`study_assistant_app.dart` 承载应用壳层、生命周期与通知深链解析；`app_router.dart` 单向管理 `GoRouter` 路由表与页面绑定 |
| 导航壳、主题与动效基础 | `study_assistant-1.1.0/local_app/lib/src/app/`（入口 `app_shell.dart`、`study_assistant_theme.dart`） | 管理 4 Tab 主壳、浅/深双主题设计系统、页面转场与预测性返回策略、Clawd 伴侣周期协调；严禁依赖 `local/`、`navigation/` 或外层业务页面 |
| 业务页面与公共组件 | `study_assistant-1.1.0/local_app/lib/src/features/`（含独立 `manual_entry_editor_screen.dart`）、`features/widgets/`（含 `home_course_picker_projection.dart`） | 覆盖首页、日历、统计、个人页、登录与设置。页面仅通过 `AssignmentStore` 与服务契约交互，严禁直连 `local/`，且 `widgets/` 严禁反向依赖外层页面 |
| 首页交互与列表 | `features/assignment_list_screen.dart`、同层 `widgets/` 下的 `home_action_bar.dart`、`home_filter_sheet.dart`、`home_list_sections.dart`、`home_timeline_list.dart`、`clawd_title_stage.dart` | 单槽缓存复用首页投影。置顶拖拽暂存顺序并按账号持久化。Clawd 屋顶标题舞台复用文字测量结果 |
| 课业协调中枢与纯领域包 | `study_assistant-1.1.0/packages/journal_core/`、`packages/chaoxing_client/`、`packages/campus_client/`、`local_app/lib/src/services/assignment_store.dart` | 三个纯 Dart 工作区包保持零 Flutter/插件依赖，承载领域模型、配置开关 `BuildEnvConfig`、纯计算策略及学习通/长理协议客户端；`AssignmentStore` 保留应用侧状态与事务协调 |
| Store · 个人状态 | `assignment_store_personal.dart`、`assignment_personal_state_coordinator.dart` | 编排个人待办、置顶、手动截止及课程设置的读写。协调器计算个人状态变更 |
| Store · 提醒 | `assignment_store_reminders.dart`、`assignment_reminder_coordinator.dart` | 编排提醒计划、历史、通知补偿和桌面小组件刷新。协调器提供提醒判断、取消结果和提醒解释 |
| Store · 同步 | `assignment_store_sync.dart`、`assignment_sync_coordinator.dart`、`sync_watermark_state.dart` | 编排选课、跨引擎租约、账号隔离的增量缓存、退避和报告 |
| Store · 会话 | `assignment_store_session.dart`、`assignment_session_coordinator.dart` | 编排恢复、登录、账号切换、退出和备份恢复。协调器提供会话转换及恢复决策 |
| 云同步设置页 | `lib/src/features/cloud_sync_screen.dart` | 提供开启/恢复/暂停/重置云同步入口，展示恢复码、待办与设置各自的同步状态及冲突副本提示 |
| 云同步引擎 | `lib/src/services/supabase_endpoint_config.dart`、`packages/journal_core/.../cloud_sync_crypto.dart`、`lib/src/services/cloud_sync_transport.dart`、`manual_cloud_sync_engine.dart`、`settings_cloud_sync_engine.dart` | 独立配置 Supabase 端点并派生账号绑定密钥加密载荷。待办增量合并与删除墓碑独立于设置三方合并和发件箱重放，双端共享版本上限守卫（常量见 `cloud_sync_transport.dart` 与 SQL 迁移） |
| 学习通公共接口与采集 | `packages/chaoxing_client/lib/src/`（`chaoxing_local_client.dart`、`chaoxing_coursework_client.dart`、`chaoxing_exam_client.dart`、`chaoxing_*_parser.dart`）与 `packages/journal_core/.../chaoxing_html_text.dart` | 公共类持有状态并保留可覆写接口；通过构造注入会话验证与日志钩子实现零 Flutter 依赖。`chaoxing_html_text.dart` 统一 HTML 实体解码、孤立代理项过滤与 UTF-16 安全截断 |
| 学习通会话与传输 | `packages/chaoxing_client/lib/src/chaoxing_session_client.dart`、`chaoxing_transport_client.dart`、`chaoxing_request_policy.dart` | 处理登录和验证回写、请求取消和熔断。纯策略判定 `9010` 与退避，安全验证返回时校对会话代次和 Cookie 域 |
| 本机课业与安全凭据仓 | `lib/src/local/local_assignment_repository.dart`、`lib/src/services/secure_session_store.dart`、`lib/src/platform/campus_credential_store.dart` | 按账号保存课业、待办、课程设置快照、云同步元数据与恢复副本。大快照在 isolate 中编码并校验。登录凭据、校园凭据与云同步主密钥由 Android Keystore 加密存储管理 |
| Supabase 云同步后端 | `supabase/migrations/202612010001_cloud_sync_manual_entries.sql`、`202612040002_cloud_sync_settings_history_coursework.sql` | 待办与设置分别保存密文。RPC 共用鉴权、限流和 vault 锁。设置按组验证置顶分片，课程和课业分别计容量（具体分片数与上限以源码与 SQL 迁移为准） |
| Flutter 本地通知 | `lib/src/services/local_notification_service.dart`、`local_notification_channels.dart`、`local_notification_transactions.dart`、`local_notification_schedulers.dart`、`notification_schedule_policy.dart` | 公共类保留渠道与排期入口。渠道负责迁移和系统兼容，事务通过两代 Journal 执行补偿恢复，纯策略负责时间窗、类别和隐私规则 |
| Android 原生宿主与安全桥 | `study_assistant-1.1.0/local_app/android/app/src/main/kotlin/com/example/studyassistant/MainActivity.kt`、`PlatformChannels.kt`、`.../java/com/example/studyassistant/` | 统一通过 `PlatformChannels` 暴露安全验证 WebView、外部链接、后台线程池 APK 原签名/ABI 校验安装、SAF 口令加解密备份（`BackupCrypto`）、通知权限体检与音效等 `MethodChannel`（Java 策略由 `JavaPoliciesTest.kt` 覆盖） |
| 后台检查与原生提醒引擎 | `study_assistant-1.1.0/local_app/android/app/src/main/kotlin/com/example/studyassistant/`（`FlutterCheckWorker.kt`、`BackgroundReminderBridge.kt`、`ReminderDatabase.kt`、`AssignmentAlarmScheduler.kt`、`AssignmentNotificationPublisher.kt`、`ChaoxingNotificationListener.kt`） | 统筹 WorkManager 后台检查、通知信号监听、跨引擎租约、SQLite 账号代次与提醒快照库、AlarmManager 精确闹钟与多版本有声通知渠道投递 |
| 桌面小组件 | `.../services/widget_snapshot_service.dart`、`.../android/.../AssignmentWidgetProvider.kt` | 同步账号认证态与待办范围快照，并在系统字号、暗黑模式或尺寸变化时渲染 Android 原生桌面小组件 |
| 应用更新与加密备份 | `.../services/app_update_service.dart`、`app_update_controller.dart`、`backup_service.dart` | 管理启动与手动双源（Gitee + GitHub）合并更新、分片下载校验，以及口令加密备份导入导出 |
| 意见反馈与脱敏日志 | `.../services/app_log_recorder.dart`、`privacy_redactor.dart`、`feedback_submission_service.dart`、`supabase/` | 前后台分别在应用私有目录滚动保存脱敏日志。用户可预览或关闭诊断附件。诊断通知升级后，新版附件可在飞书群展开或由维护者按回执读取 |
| 工程门禁、架构守卫与发布脚本 | `scripts/`（`verify_local_gate.py`、`check_governance_ratchets.py`、`run_android_tests.py`、`verify_apk_and_report.py` 等）、`local_app/test/guards/architecture_guard_test.dart`、`local_app/test/support/`、`docs/adr/` | 提供秒级架构不变量门禁（零循环依赖、单向分层 DAG、三纯包零 Flutter 守卫、治理棘轮、Dart↔Kotlin↔SQL 核心常量同步、零测试互引与零快照命名）、ASCII 缓存 Android 测试编译、APK 校验报告与并行 CI/分发同步 |
| 只读参考实现 | `references/xuexitong-cli/` | 上游超星协议只读对照参考，不参与构建且严禁直接修改 |

---

## 二、核心链路与数据流

校园总览和各查询页由 `CampusStore` 读取本机校园绑定。校园凭据走独立 Android Keystore 密钥与加密偏好文件，校方会话保存在内存。每项查询单独写入校验通过的结果，结果由校园绑定代次约束。考试、大物实验与校内网课投影到首页和日历，走独立校园通知渠道 `campus_schedule_v1`。解绑先持久化清理标记和新代次，再清凭据、缓存及通知。应用下次启动会完成未结束的清理。

首页发起学习通、加密云同步和校园高时效查询。加密云同步的前台定时器遵守本机账号代次和暂停状态，复用 Store 事务队列。检查点故障时可导出已验证归属的业务数据，文件使用独立口令加密。

1. **冷启动会话恢复与导航挂载链路**
   - 前台 `main` 初始化通知服务与 `AssignmentStore` 后，**先完成本机会话与快照恢复**，再挂载 `StudyAssistantApp` 与 `AppShell`（`GoRouter` + 4 主 Tab），保证通知点击深链与首页渲染不会读取到未恢复的空白状态。
2. **学习通多源采集、时间信任裁决与排序投影链路**
   - `AssignmentStore` 驱动 `ChaoxingLocalClient` 拉取课程、作业、考试、课堂与通知等接口响应 → 经各 `Parser` 与 `AssignmentGrouping` 归并 → `CourseworkDeadline` 与 `AssignmentQuery` 裁决官方可信时间、手动截止与展示范围 → 写入按账号隔离的 `LocalAssignmentRepository` 并驱动首页/日历/统计及桌面小组件更新。
   - 首页默认快速刷新。课表在同会话窗口内按策略复用，跳过明确已结课或归档且没有未完成课业的课程，保留人工恢复和召回。账号快刷的正式作业、课堂活动与考试按限流并发池读取；课堂列表可使用正式作业尾段空位，课堂详情与考试仍在正式作业采集结束后读取。课堂列表缺少个人提交状态，详情用于核对重开与补交，未读到详情时保留同一活动的旧记录。指纹未变且可信的作业详情在缓存有效期内复用，通知读取到已知页时停止回翻。单课刷新只合并所选课程，显式深度核对重读课表与详情。快速刷新遇到 `429`、`9010` 或打开的断路器会停止后续请求，保留已有课业快照。换号、新号或本机课业缓存为空时，登录后首刷扫描全部学期并重读详情；同号有缓存重登和白天轮询按本学期增量同步，自动检查沿用原有退避（具体缓存窗口与并发常量以源码策略类为准）。
3. **前后台双引擎检查与版本化原生提醒链路**
   - 触发源包括前台同步、WorkManager 定时检查（`FlutterCheckWorker` 拉起无界面 `backgroundMain`）及系统通知监听（`ChaoxingNotificationListener` 写入增量信号）。
   - 写入前先通过 `BackgroundReminderBridge` 获取跨引擎同步/写租约并校对 `sessionEpoch`，在原生 `ReminderDatabase` 标记挂起更新后再持久化 `SharedPreferences`，随后凭读取时的 `mutationVersion` 提交提醒计划并调度 `AssignmentAlarmScheduler`；闹钟到期后经原生二次校验资格与夜间静音窗，再通过版本化有声渠道投递或延后。
   - `DeadlineUrgencyPolicy` 提供非置顶色条和早间临界预警的截止策略。Flutter 合并同一时刻的普通和睡前提醒，SQLite v11 通过 `events.slot_kind` 保存身份供原生跨时区重排。
4. **待办与设置端到端加密云同步链路**
   - 用户在「我的 → 记录与备份 → 待办云同步」生成或输入 256-bit 恢复码，`CloudSyncRecoveryCode` 本机解析校验，`CloudSyncKeyMaterial` 经 HKDF-SHA256 绑定账号哈希派生 `vaultAuthKey` 与 `dataEncKey`；主密钥由 `SecureSessionStore` 经 Android Keystore 按账号哈希保存。
   - 本机仓储在保存 `ManualEntry` 时记录变更，并维护账号级 `cloud_sync_meta_v1` 元数据。它保存条目版本、墓碑、待推 ID 和本机写入证明所用的随机种子。`AssignmentStore` 保证同一账号同时只运行一次同步，`ManualCloudSyncEngine` 按拉取、合并、推送的顺序执行。
   - 首次恢复已有云库时，先拉取并验证远端记录，再持久化目标库、写入身份和待推队列。若仍有待推条目，页面显示数量（`recoveredPending`），由下一轮上传。AES-256-GCM 密文内的写入证明让本机能在回执丢失后识别自己的写入。接近单条容量上限时使用可逆的紧凑数组保留证明。
   - `SupabaseCloudSyncTransport` 携带 `x-sync-auth` 调用 `cloud_sync_pull` / `cloud_sync_push`。Supabase 私有 schema 保存待办密文，以及库标识、鉴权摘要、条目标识、版本、游标、删除标记和同步时间等元数据。内容解密使用客户端保存的密钥。
   - `SettingsCloudSyncEngine` 在待办同步后走独立 RPC，持久化并重放精确信封。置顶按片整组比较版本，课程设置和课业状态按字段三方合并。`w-` 只用于身份可验证的正式作业和课堂活动。旧 pull 过滤 `w-`，首次 v2 pull 从零补齐。服务端保留每条设置近期密文哈希窗口，在冲突外层返回 `applied_earlier`（分片数与窗口大小以源码和 SQL 迁移为准）。置顶、课程、课业状态及同步元数据用同一个本机检查点提交和恢复；发现检查点损坏时暂停云同步推送与备份导出。
5. **双源应用更新与口令加密备份链路**
   - 默认源下，启动与手动检查并行读取各自的 Gitee 清单和 GitHub 正式 Release 列表，选择最高正式版本。原生预检核对包名、与已安装应用的签名一致性、递增版本码和最低 SDK。包含原生库的架构均须有 Flutter 引擎，其中至少一种架构须受本机支持。正式包的 ARM64 / x86_64 双 ABI 在发布时校验。备份模块通过原生 `BackupCrypto` 和系统文件选择器导入导出口令加密快照。
   - GitHub Release 触发 Gitee 两份固定清单更新。镜像 APK 完整回下载并核对签名与哈希后，两份清单才将 Gitee 设为主链。

---

## 三、关键不变量与禁区

1. **同步失败与未知时间语义底线**：读取失败严禁当作“零作业”覆写本机快照；截止时间未知严禁推断成“无截止”；本机隐藏/本地完成不得伪写成学习通线上已提交；课程归属必须区分课程与班级双维身份。
2. **时间信任隔离与 `FB-005` 首页排序不变量**。展示用考试范围不得写回可信时间、日历、提醒或备份。官方可信截止接管当前投影时保留用户的手动值，用户可主动清除。确认逾期在两个时间方向都置底，保留 `FB-005` 回归测试。
3. **跨引擎双存储一致性和账号代次隔离**：`SharedPreferences` 与 Android `SQLite`（`ReminderDatabase`）分属不同存储事务，必须经同步租约、写租约、`sessionEpoch`、`pendingUpdate` 与 `mutationVersion` 串行提交并拒绝过期或跨账号脏写；停止后台任务时必须立即取消网络请求并拒绝迟到落盘。
4. **Android 通知渠道与迁移事务边界**：Android 8.0+ 已注册通知渠道严禁覆写重建以免冲掉用户系统设置；新装与升级按版本化有声渠道（`v3`）区分管理；旧插件作业提醒先完成分类迁移后方可由新投递器接管；每日摘要与个人日程维持既定补偿式通知事务，不得简化为全量清空重建。
5. **安装身份、隐私与中文路径构建禁区**：保持 `com.example.studyassistant.journal` 包名与既有签名证书连续性，Release APK 必须包含 `arm64-v8a` 与 `x86_64` 双 ABI 且排除 `armeabi-v7a`；严禁提交真实账号响应、Cookie、密钥、`.apk` 或私有截图；仓库路径含中文时禁止在本地裸跑 `flutter analyze`，统一使用 `scripts/verify_local_gate.py` 与 `scripts/run_android_tests.py --local-fast`。
6. **待办云同步的账号隔离与冲突处理**。恢复码与主密钥仅留本机，普通备份和诊断日志均排除两者。远端保存密文及同步所需的身份与版本信息。解密或 AAD 校验失败时保留本机快照，写入前再次校验账号代次。本机编辑与远端变更冲突时保留编辑副本。本机删除遇到他端新编辑时保留远端内容并提示；若拉到的是同一本机先前丢失回执的写入，则继续推送删除。

---

## 四、常见问题定位入口

| 改动或排查场景 | 优先查看目录 / 入口文件 |
| --- | --- |
| 首页筛选、分组、置顶、`FB-005` 排序与卡片展示 | `lib/src/features/assignment_list_screen.dart` 管理页面状态。操作栏和排序菜单看 `widgets/home_action_bar.dart`，搜索和筛选看 `widgets/home_filter_sheet.dart`，同步状态与分组标题看 `widgets/home_list_sections.dart`，时间线与卡片看 `widgets/home_timeline_list.dart`。排序与分组规则看 `lib/src/services/assignment_query.dart`、`assignment_grouping.dart` |
| 今日计划展示及完成状态 | `lib/main.dart` 注册 `DailyPlanScreen`，页面和课业查找入口在 `lib/src/features/daily_plan_screen.dart` |
| 共享底部弹窗的进出场或减弱动态 | `lib/src/features/widgets/journal_modal_sheet.dart`、`lib/src/app/journal_motion.dart` |
| 个人待办、置顶、手动截止或课程设置写入 | `lib/src/services/assignment_store_personal.dart`、`assignment_personal_state_coordinator.dart` |
| 云同步开启、恢复、同步状态或冲突副本 | `lib/src/features/cloud_sync_screen.dart`、`lib/src/services/manual_cloud_sync_engine.dart`、`lib/src/services/cloud_sync_crypto.dart`、`lib/src/models/cloud_sync_state.dart` |
| 置顶与课程设置云同步、发件箱、原子写盘 | `lib/src/services/settings_cloud_sync_engine.dart`、`lib/src/services/assignment_store_session.dart`、`lib/src/local/local_assignment_repository.dart` |
| Supabase 云同步 RPC、密文信封或限流 | `supabase/migrations/202612010001_cloud_sync_manual_entries.sql`、`202612040002_cloud_sync_settings_history_coursework.sql`、`lib/src/services/cloud_sync_transport.dart` |
| 课业同步、自动检查、选课范围或退避 | `lib/src/services/assignment_store_sync.dart`、`assignment_sync_coordinator.dart` |
| 学习通登录、会话失效或账号切换 | `lib/src/services/assignment_store_session.dart`、`assignment_session_coordinator.dart`、`lib/src/local/chaoxing_local_client.dart` |
| 验证码或某类任务解析漏抓 | `lib/src/local/chaoxing_session_client.dart`、`chaoxing_transport_client.dart`、`chaoxing_request_policy.dart`、`chaoxing_coursework_client.dart`、`chaoxing_classroom_parser.dart` |
| 截止时间显示、改期冲突、手动截止或考试范围 | `lib/src/services/coursework_deadline.dart`、`exam_wall_time.dart`、`exam_schedule_presentation.dart` |
| 后台检查调度、通知漏响/误响、静音时段或历史记录 | `lib/src/services/assignment_store_reminders.dart`、`background_reminder_gateway.dart`、`local_notification_channels.dart`、`local_notification_transactions.dart`、`local_notification_schedulers.dart`、`notification_schedule_policy.dart`、`android/.../FlutterCheckWorker.kt`、`ReminderDatabase.kt`、`AssignmentNotificationPublisher.kt` |
| 界面主题配色、转场动画、悬浮顶栏或 Clawd 像素伙伴 | `lib/src/app/app_shell.dart`、`journal.dart`、`lib/src/services/clawd_companion_controller.dart`、`lib/src/features/widgets/` |
| 检查更新、双源清单回退或 APK 校验安装 | `lib/src/services/app_update_service.dart`、`app_update_controller.dart`、`android/.../UpdateApkPolicy.java`、`MainActivity.kt` |
| 加密备份与个人附件/工作区 | `lib/src/services/backup_service.dart`、`android/.../BackupCrypto.java`、`BackupBridge.kt`、`PersonalFileBridge.kt` |
| 桌面小组件刷新异常或深色适配 | `lib/src/services/widget_snapshot_service.dart`、`android/.../AssignmentWidgetProvider.kt` |
| 本地快检、Android 测试与打包发布校验 | `scripts/verify_local_gate.py`、`scripts/run_android_tests.py`、`scripts/verify_apk_and_report.py`、`.github/workflows/` |

---

## 五、AI 使用与防脱节维护规范

- **上下文纪律**：AI 日常开发与排查**只读 `ARCHITECTURE.md`**，**禁止读取 `architecture.html`、`sync-reminder.dataflow.html`、`reminder-db.erd.html`、`architecture-tour.stage.html` 以及 `.archify/**/*.html`**（内含完整前端渲染代码，白耗 Token）；`architecture.json`、`sync-reminder.dataflow.json`、`reminder-db.erd.json` 与 `architecture-tour.story.json` 仅在刷新架构图时读写。
- **信任边界**：本文档是**定位导航，不是源码真源**；改代码前必须读盘核实实际源码。若发现图/文与最新代码冲突，**以代码为准**并在回复中提示需要刷新架构文档。
- **更新节奏（防过期 & 防过度维护）**：
  - **不更新**：单文件修 Bug、局部实现微调、纯样式/文案改动等小修小补，**不要**反复修改架构图。
  - **必须同步更新**：每个大版本收口、跨模块重构、新增/拆分/下线模块、变更核心数据流/状态机/底层不变量时，在收尾阶段由 AI 对照最新代码，基于现有 `docs/architecture/*.json` 做增量修改 → 重跑 `finalize` 与 `export-svg`（必要时同步 `story svg` / `story stage`）→ 覆盖更新 `ARCHITECTURE.md` 及其顶部基线 Commit。
  - **大版本汇总 PR 架构变更对比包**：从 `dev` 向 `main` 提汇总 PR 前，可基于基线对比生成可视化变更包（输出目录需指向非云盘暂存路径再拷回）：
    ```bash
    node D:/codex/项目-skills技能仓库/archify/archify/bin/archify.mjs pr preflight --repo-root . --base origin/main --head HEAD --init <非云盘目录> --json
    node D:/codex/项目-skills技能仓库/archify/archify/bin/archify.mjs pr build <pr-pack.manifest.json> --out-dir <非云盘输出目录> --repo-root . --json
    ```
  - **环境备注**：若本地工作区正由 `GoogleDriveFS` 同步（`.tmp.driveupload/` 会使新建文件变成 `nlink=2`），在仓库内直接写入产物会触发 Archify 单硬链接安全拒写；可将 `--repo-root .` 指向本仓库、将 CLI 输出路径暂时指向非云盘暂存目录跑通门禁后再用 Node 拷回 `docs/architecture/`（或先暂停云盘同步后直接生成）。
