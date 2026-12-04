---
description: 学习通课业手记任务级必调 Skill 强制前置路由表
trigger: always_on
---

# 学习通课业手记 · 任务 → 必调 Skill 强制路由表

在动手修改代码、输出设计/重构方案或执行验收发版命令**之前**，只要当前任务命中下表任一场景，**必须先读取对应本地 `SKILL.md` 并按其步骤执行**——即便提示词很详细也不得跳过。某项宿主插件不可见时，直接沿用右侧回退路径，不报错停工。

| 任务场景（含日常中文口语信号） | 必调主 Skill（先读再动） | 跨宿主回退 / 明确排除边界 |
| --- | --- | --- |
| **1. 模糊新需求探讨 / 多方案路线权衡**（“想加个…怎么设计好”“先聊下思路”） | `C:/Users/Administrator/.gemini/config/skills/brainstorming/SKILL.md`（或宿主内置 `superpowers:brainstorming`） | 需严苛挑刺盘问隐含假设时改读 `grilling`；**需求明确的小步修改/单点修复直接按门禁施工，不触发本项** |
| **2. 整理用户口语反馈 / 群聊吐槽进台账**（“把这段吐槽整理成问题单”） | `feedback-to-md` | 仅提取现象、诉求与 `FB-xxx` 编号，不读源码、不混写技术方案 |
| **3. 疑难 Bug / 偶现异步交错 / 同步或时间信任状态异常排查** | `diagnosing-bugs` | 先建立离线合成夹具或最小确定性红灯复现回路再改代码；单行拼写/明显编译报错豁免 |
| **4. 明确要求修改视觉 UI / 浅深色主题 / 排版与交互精修** | `impeccable` | 改版前 AI 主动自抓已连接 MuMu/华为真机浅深色现状图（不让用户手传，验完 `device_close(shutdown=false)`）；核心页面大重构先由 Opus 5.5（`high`，可配 Neon 对照）只读出可点可听单文件 HTML 原型 + `DESIGN.md` + 感官反馈表拍板再改 Flutter；配色配 `ui-ux-pro-max`，按压/弹簧手感配 `emil-design-eng`；UI 路由遵守 `model-routing-and-review.md`（常规落地优先 Gemini 4，高杠杆 UI/动效/手感按额度或点名可派 Opus 5.5 干净执行窗，禁派 DeepSeek）；无 UI 修改要求时只做最小状态改动 |
| **5. Flutter 布局溢出 / 约束报错 / 窄屏大字截断适配**（`RenderFlex overflowed`、括号截断） | 反重力宿主可见时用 `flutter-fix-layout-issues`（跨宽度配 `flutter-build-responsive-layout`） | 其他宿主根因不明用 `diagnosing-bugs`、明确改版用 `impeccable`；原因明确的局部修复沿用相邻 Flutter 组件与测试到目标宽度/字号验证（勿套用 Web CSS 的 `animate`/`mobile-native`） |
| **6. 核心解析 / 时间信任 / 首页排序（FB-005）回归单测与组件测试** | `tdd`（逻辑接缝回归） | 组件交互在反重力可见时配 `flutter-add-widget-test`，其他宿主沿用仓库相邻 Widget 测试；模块接口收敛读 `codebase-design` |
| **7. 第三方 Flutter/Dart 依赖 API 核对与升级** | 查 `study_assistant-1.1.0/local_app/pubspec.lock` 锁定版本后，用 Context7 或锁定版本官方文档核对 | 本仓内部逻辑直接读本地源码与测试，不搜外部猜测 |
| **8. 独立分支 / PR 代码审查与 PR 正文撰写** | 默认按[验证规则审读要求](../../docs/ai-workflow/VALIDATION.md#协作与发布审读)与 `model-routing-and-review.md` 直审；写正文用 `pr` | 主对话明确要求双轴时才用 `code-review`；审查子代理禁止嵌套再派工 |
| **9. 收口验收、自测/正式 APK 打包、MuMu/真机验收与 GitHub/Gitee 发版** | 收口验收用 `verified-delivery`，APK 与发版用 `release-chaoxing-journal` | `verified-delivery` 位于 `C:/Users/Administrator/.gemini/config/skills/verified-delivery/SKILL.md`；`release-chaoxing-journal` 与跨节点证据复用 `chaoxing-release-fast-path` 位于本仓 `.agents/skills/<技能名>/SKILL.md`。直接用仓内 `verify_local_gate.py` 与 `verify_apk_and_report.py`。 |
| **10. 工程方案 / 风险分档与独立审查 / 分阶段交付** | 全局 `staged-release-gate`（`C:/Users/Administrator/.gemini/config/skills/staged-release-gate/SKILL.md`） | 方案确认门、模型路由与独立审查见同目录 `references/model-routing-and-review.md`。跨模块先读[架构导航](../../docs/architecture/ARCHITECTURE.md)，项目检查与发布权限见[验证规则](../../docs/ai-workflow/VALIDATION.md)。 |
