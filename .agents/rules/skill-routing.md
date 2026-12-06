---
description: 学习通课业手记任务级必调 Skill 强制前置路由表
trigger: always_on
---

# 学习通课业手记 · 任务 → 必调 Skill 强制路由表

动手改代码、出方案或验收发版**之前**，命中下表任一场景须先 `read_file` 加载对应本地 `SKILL.md`（提示词再长也不得跳过）；某宿主插件不可见时直接走右侧回退。

| 任务场景 | 必调主 Skill（先读再动） | 回退 / 排除边界 |
| --- | --- | --- |
| **1. 模糊新需求 / 多方案权衡** | `C:/Users/Administrator/.gemini/config/skills/brainstorming/SKILL.md` | 需挑刺盘问假设读 `grilling`；需求明确小步修改直接施工 |
| **2. 整理用户口语反馈进台账** | `feedback-to-md` | 只提现象、诉求与 `FB-xxx`，不读源码、不混写方案 |
| **3. 疑难 Bug / 异步交错 / 同步或时间信任异常** | `diagnosing-bugs` | 先建最小确定性红灯/离线夹具再改；明显编译/拼写错豁免 |
| **4. 明确视觉 UI 改版 / 浅深主题 / 交互精修** | `impeccable` | 配色配 `ui-ux-pro-max`，手感配 `emil-design-eng`；改前自抓设备现状图，大重构先出原型拍板，模型路由守全局 `model-routing-and-review.md`；无 UI 要求时只做最小状态改动 |
| **5. Flutter 布局溢出 / 窄屏大字截断** | `flutter-fix-layout-issues`（跨宽配 `flutter-build-responsive-layout`） | 其他宿主根因不明用 `diagnosing-bugs`，勿套 Web CSS 技能 |
| **6. 解析 / 时间信任 / `FB-005` 排序回归单测与组件测** | `tdd`（逻辑接缝回归） | 组件交互配 `flutter-add-widget-test`，模块接口收敛读 `codebase-design` |
| **7. 第三方 Flutter/Dart 依赖核对与升级** | 查 `study_assistant-1.1.0/local_app/pubspec.lock` + Context7 官方文档 | 仓内逻辑直读本地源码与测试 |
| **8. 独立分支 / PR 审查与 PR 正文** | 审码按 `VALIDATION.md#协作与发布审读` 与全局路由直审；写正文用 `pr` | 仅明确要求双轴时调 `code-review`；审查禁子代理套娃 |
| **9. 收口验收、打包、设备验收与发版** | `C:/Users/Administrator/.gemini/config/skills/verified-delivery/SKILL.md` + `.agents/skills/release-chaoxing-journal/SKILL.md` | 跨节点证据复用配 `.agents/skills/chaoxing-release-fast-path/SKILL.md`；验包与门禁直调 `verify_local_gate.py` / `verify_apk_and_report.py` |
| **10. 工程方案 / 风险分档 / 分阶段交付** | `C:/Users/Administrator/.gemini/config/skills/staged-release-gate/SKILL.md` | 选型查同目录 `references/model-routing-and-review.md`；跨模块先读 `docs/architecture/ARCHITECTURE.md` |
