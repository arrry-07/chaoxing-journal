# ADR-0007：单锁文件 `pub workspace` 与四个零 Flutter 纯 Dart 包

- **状态**：已采纳（2026-12-08）
- **演进关系**：替代 [ADR-0001](0001-layered-module-dag-and-cross-language-ssot.md) 中的备选方案 A（多包工作区）

## 背景

在 [ADR-0001](0001-layered-module-dag-and-cross-language-ssot.md) 落地后，单包内目录守卫虽拦截了循环依赖，但核心领域计算、学习通协议解析、长理校园只读接口与存储端口仍与 Flutter UI、平台插件和原生桥共处 `local_app`：

1. 任何纯计算或解析变更都需经由 Flutter 测试宿主运行，无法享受纯 `dart test` 的毫秒级反馈与零 UI/插件隔离保证；
2. 仅靠静态扫描无法阻止纯模型/解析层意外引入 `package:flutter` 或 `shared_preferences`；
3. 随着 Dart 3.11 原生支持单锁文件 `pub workspace`，原先在 ADR-0001 中因 Melos 与多锁文件维护摩擦放弃多包的前提已发生根本变化。

## 决策

1. **在 `study_assistant-1.1.0/pubspec.yaml` 启用原生单锁文件 `pub workspace`**：
   - 工作区根保持在 `study_assistant-1.1.0/`，纳管 `local_app`（保持原路径与 `resolution: workspace`，确保发版脚本 `freeze_release.py`、`gitee_release_sync.py`、`check_docs_freshness.py` 与 `check_release_metadata.py` 零路径漂移兼容）及 4 个纯 Dart 子包，共享唯一 `study_assistant-1.1.0/pubspec.lock`。
2. **拆分四个零 Flutter 依赖的纯 Dart 子包，由 `pub` 依赖边界与架构守卫共同强制 DAG**：
   - 各包 `pubspec.yaml` 仅声明允许的上游纯包依赖（由 `pub` 依赖解析与分析器阻断未声明导入），并由仓内 `local_app/test/guards/architecture_guard_test.dart`（`:483–533`）自动校验包间依赖白名单与零 `flutter` 依赖；
   - `packages/journal_core`：领域模型、`BuildEnvConfig`、北京时间/考试壁钟换算、时间信任与 `FB-005` 排序、提醒策略、云同步加密、脱敏与 HTML/UTF-16 安全文本处理（零上游仓内包依赖）。
   - `packages/chaoxing_client`：学习通多源解析器、会话/传输/9010 断路器策略与诊断累加器（仅依赖 `journal_core`）。
   - `packages/campus_client`：长理统一认证与校园只读查询客户端、周日首列动态表头课表解析（仅依赖 `journal_core`）。
   - `packages/journal_data`：领域仓储端口、声明式 `StorageKeyRegistry`、跨界端口与可复用仓储契约测试套件（仅依赖 `journal_core`）。
3. **严格分析器分级硬化**：
   - 四个纯包自诞生起全部开启 `strict-casts: true`、`strict-inference: true`、`strict-raw-types: true`；
   - `local_app/analysis_options.yaml` 开启 `strict-casts: true` 与 `strict-raw-types: true`，并在 `architecture_guard_test.dart` 持续验证四纯包零 Flutter 依赖与包间 DAG 边界。
4. **领域控制器不拆第五纯包**：
   - 领域控制器直接向页面暴露 `ValueListenable<T>` 并编排通知/小组件/平台宿主，留在 `local_app/lib/src/domain/` 避免为剥离 `flutter/foundation.dart` 制造冗余包装。

## 被否决的方案

- **继续维持单 `local_app` 目录分层**：无法在编译器层面杜绝纯核心代码误引 Flutter/插件，也无法让四纯包在 CI 中独立并行跑纯 `dart test`。
- **使用第三方 Melos 多锁文件工具链**：增加外部工具版本维护与 Windows ASCII 镜像同步复杂度，不如 Dart 原生单锁文件 `pub workspace` 轻量可靠。

## 后果

- 四个纯包可在 `verify_local_gate.py` 与 CI 的 `pure-dart-packages` 任务中独立分析与测试，纯逻辑回归不再受 Flutter 引擎和插件环境干扰。
- `scripts/run_android_tests.py`、`verify_local_gate.py` 与 `check_changed_format.py` 已统一适配工作区单锁文件与 ASCII 同卷镜像路径。
