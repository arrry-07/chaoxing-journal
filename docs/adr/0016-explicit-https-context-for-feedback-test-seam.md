# ADR-0016：为反馈读取测试接缝显式提供 HTTPS context

- **状态**：已采纳（2026-12-19）
- **前置记录**：[ADR-0013](0013-canonical-local-verification-entrypoints.md)

## 背景

`test_read_feedback_reports.py` 使用 `patch.dict(..., clear=True)` 清空进程环境，确保测试不会依赖宿主凭据或其他外部配置。重定向安全测试通过合成 `HTTPSHandler` 观察请求，并不建立真实 TLS 连接。此前该 handler 依赖 `HTTPSHandler()` 隐式创建 context，在部分 Python 运行时的清空环境中会出现 `ssl.SSLError`，使完整门禁依赖测试之外的宿主状态。

## 决策

1. 测试继续清空环境，保留凭据隔离和无外部配置依赖的行为基线。
2. 在测试模块加载时创建唯一的 `TEST_SSL_CONTEXT`。
3. 合成重定向 handler 通过 `HTTPSHandler(context=TEST_SSL_CONTEXT)` 显式接收该 context。
4. 该 context 只服务于 handler 的构造接缝。测试仍然不建立真实网络连接，生产脚本和真实 HTTPS 行为不变。
5. 以后新增同类合成 handler 时，必须显式提供 context，不能恢复隐式创建路径。

## 被否决的方案

- 移除 `clear=True`。这会削弱测试对凭据和宿主配置污染的隔离。
- 修改生产 `read_feedback_reports.py` 以适配测试运行时。生产代码不应承接只存在于测试夹具的环境约束。
- 取消重定向 handler 测试。这样会丢失禁止自动跟随外部 host 的安全契约。

## 后果

- Python 测试在清空环境的运行方式下拥有明确、稳定的构造依赖。
- 安全测试继续覆盖重定向拒绝和请求不外泄的行为。
- 生产网络代码、凭据校验和对外契约保持不变。
- 如果未来需要真实 TLS 测试，应另建真实网络夹具，不能复用这个合成 context 接缝。

## 证据

- `python -B scripts/test_read_feedback_reports.py`，8 个测试通过。
- 在 PowerShell 独立进程设置 `$env:TZ='UTC'` 后运行 `python -B -X utf8 scripts/verify_local_gate.py --mode full --flutter-timeout 900 --concurrency 2`，完整门禁通过，Flutter `2746` 个测试全部通过，另有 `1` 个既有跳过项。
- `check_repo_safety.py`、`check_docs_freshness.py` 和 `check_governance_ratchets.py` 均通过，既有架构基线和只读参考图片警告保持原样。
