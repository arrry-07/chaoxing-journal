# ADR-0013：本地验证入口的唯一实现与显式模式

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0002](0002-enforceable-architecture-and-test-seam-hygiene.md)

## 背景

仓库将 `scripts/verify_local_gate.py` 作为本地验证的统一编排器。该脚本已经使用 `--mode quick` 和 `--mode full` 区分检查范围，并拒绝在 quick 模式下静默跳过 Flutter 测试。`Justfile` 仍调用已删除的 `--quick` 参数，完整门禁 recipe 也没有显式选择 full 模式，因此两个常用入口都会在运行前失败。

## 决策

1. `scripts/verify_local_gate.py` 是本地验证行为的唯一实现。`Justfile` 只负责提供简短入口，不复制检查逻辑和参数默认值。
2. `gate-quick` 固定调用 `--mode quick --skip-flutter-tests`。该入口适合文档、脚本和静态规则的快速核对，跳过测试的事实在命令中可见。
3. `gate` 固定调用 `--mode full`。完整入口保留纯 Dart 测试和 Flutter 测试，并由统一脚本管理超时、并发、格式、分析、Python 测试及仓库门禁。
4. `scripts/test_justfile.py` 以文本契约测试锁定两个入口和旧参数的删除，防止调用方重新分叉。

## 被否决的方案

- 在 `verify_local_gate.py` 中重新加入 `--quick` 兼容别名。它会延长已退役接口的生命周期，并掩盖调用方没有迁移的问题。
- 在 `Justfile` 中复制一套静态检查命令。它会形成第二个门禁实现，后续脚本变化需要同步维护多处。

## 后果

- 本地入口与验证脚本的参数契约保持一致，quick 模式的测试跳过行为显式可审查。
- 新增验证步骤只需修改 `verify_local_gate.py`，无需同步维护 recipe。
- 当前环境的 `scripts/test_read_feedback_reports.py` 在创建 HTTPS 测试上下文时报告 `SSL unknown error`。该环境问题仍会阻断实际 gate 运行，本 ADR 不将它转换成通过。

## 证据

- `88357517dd8ccbb166c0e4365b469a67248f149b` 修改 `Justfile` 并新增 `scripts/test_justfile.py`。
- `python scripts/test_justfile.py` 通过。
- `python scripts/test_verify_local_gate.py` 通过。
- `just --dry-run gate-quick` 和 `just --dry-run gate` 输出与本决策一致。
