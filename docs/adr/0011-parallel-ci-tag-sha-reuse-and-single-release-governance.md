# ADR-0011：并行 CI、Tag 同 SHA 重型任务复用与单正式版治理收口

- **状态**：已采纳（2026-12-08）

## 背景

在多纯包拆分、Pigeon 门禁与完整 Android 校验加入后，串行单 Job CI 耗时长且 Tag 推送会无条件重跑与刚合入 `main` 完全相同的重型构建与测试；同时，GitHub Actions 跨境直传大 APK 至 Gitee 易触发低速熔断，若在多阶段内部重构中途频繁发布未收口正式版，还会放大老用户升级矩阵与回滚复杂度。

## 决策

1. **拆分并行 CI 并维持 `main` 规则集同名必需汇总门禁**：
   - `.github/workflows/flutter-checks.yml` 先执行 `gate-scope-and-metadata`（fail-closed 判定文档/技能单改豁免，并运行版本元数据、增量格式、仓库安全、治理棘轮、全量 `scripts/test_*.py`、Android 测试清单与文档新鲜度检查）；
   - 非纯文档改动扇出 4 个并行重型任务（`pure-dart-packages`、`flutter-app-tests`、`android-native-checks`、`android-apk-abi-packaging`），最终汇聚到与 GitHub 规则集完全同名的 `Analyze, test and build Android` 汇总任务（`if: always()` fail-closed 校核各前置结果）；
   - 非 Tag 触发固定运行 `check_release_metadata.py --allow-dev`，Tag 触发固定运行 `check_release_metadata.py --tag "$tag_name"` 并强制校核解引用后的 `${GITHUB_REF}^{commit} == HEAD`。
2. **Tag 同 SHA 重型矩阵 fail-closed 复用**：
   - Tag 触发时，`gate-scope-and-metadata` 查询 `flutter-checks.yml` 在 `main` 分支 `push` 事件下同 `head_sha` 的成功运行，精确校验同一 `(run_id, run_attempt)` 内 5 个必需任务（`Pure Dart packages`、`Flutter app tests`、`Android native checks`、`Android APK ABI packaging`、`Analyze, test and build Android`）全部 `completed + success` 后，才输出 `skip_heavy_matrix=true`；任一查询异常或任一任务缺失立即 fail-closed 回退全量执行。
3. **固定两步制 Gitee 国内分发流程**：
   - **Step A（自动）**：GitHub Release `published` 触发 `.github/workflows/gitee-release-sync.yml` 运行 `python3 scripts/gitee_release_sync.py --mode index --promote-stable --retention 3`；在 Step A 成功执行的前提下，自动将公开 `update-stable.json` 与 `update-manual.json` 推进至新版本（暂指 GitHub 保底链）；
   - **Step B（本机必跑）**：在本机执行 `python scripts/gitee_release_sync.py --mode latest --local-apk "<已验原签正式包>" --upload-missing --promote-stable`，将本地已验原签 APK 上传 Gitee 并匿名回读核验 SHA-256，随后把两份清单切换为 Gitee 国内主链 + GitHub 备用链，避开 Actions 跨境上传卡顿。
4. **路线甲单正式版治理收口模型**：
   - 阶段性内部重构在 `dev` 分支按检查点串行/隔离推进，每个阶段完成跨厂商独立复审、本地 UTC/Android 门禁与原签保数据设备验收，再在终态收口后统一走 Stage 1 → Stage 2 正式冻结与单次正式发版（已授权的里程碑基线如 `v2.5.0+176` 除外），不发布半成品重构正式包。

## 被否决的方案

- **Tag 跳过整个 CI 工作流或免检规则集汇总任务**：会丧失对注解 Tag 指向提交一致性与 `--tag` 严格版本元数据门禁的保护。
- **完全依赖 GitHub Actions 跨境上传 Gitee APK**：实测多次因网络抖动低速熔断，改为自动 Step A 保底索引 + 本机 Step B 确定性传包晋升更稳定。

## 后果

- 常规 PR/main 校验并行提速，Tag 推送在命中同 SHA `main` 绿灯尝试时避免重复耗时重跑且不降级任何安全门禁。
- 国内更新主链切换具备确定性回退：当自动 Step A 成功后，即便 Step B 尚未执行，两份公开清单也已指向与 GitHub Release 一致的新版本号可用。
