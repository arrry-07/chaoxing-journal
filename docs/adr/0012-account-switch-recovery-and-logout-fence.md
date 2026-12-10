# ADR-0012：多账号异常切号前向隔离恢复、登出围栏与云同步回退对账

- **状态**：已采纳（2026-12-09，随 `v2.7.0+178` 正式交付）
- **前置记录**：[ADR-0003](0003-coursework-cloud-sync-identity-and-state.md)、[ADR-0004](0004-settings-sync-applied-envelope-history.md)、[ADR-0008](0008-storage-consolidation-and-deferred-engine-migration.md)、[ADR-0009](0009-domain-controllers-memory-projections-and-sealed-errors.md)

## 背景

在 [ADR-0008](0008-storage-consolidation-and-deferred-engine-migration.md) 的行为契约核验中发现既有问题 b：当本机 `journal_account_owner=A`、A/B 各存在历史归档、`notebook_v1` 残留 B 的数据且切号检查点 `journal_account_switch` 损坏时，首次同号激活 `activateAccount('A')` 会命中同号早退，紧接着读取到 B 的待办数据。同时，存在待恢复或受损归档时点击主动退出登录若直接全库清空会销毁用户未核对归档，而回退至较旧可信归档（`T1`）后的首次设置云同步也存在旧置顶/隐藏状态反覆覆盖云端新状态的风险，以及冷启动 Stage 7/8（提醒/自动同步设置）读失败时误用默认值重排覆盖原生配置与夜间个人日程提醒的问题。

## 决策

1. **来源可信校验（Policy 1A）与前向隔离恢复状态机（`W0`–`W9`）**：
   - 将切号恢复与编解码逻辑从 `local_assignment_repository.dart` 拆入 `account_switch_recovery_machine.dart`（`AccountSwitchRecoveryMachine` + `ScopedPrefDriver`）与 `account_switch_recovery_codec.dart`（`AccountSwitchRecoveryCodec` / `AccountRecoveryEntry`），纯内存课业合并模型拆入 `local_journal_state.dart`（`LocalJournalState`），仍保持全部生产 `SharedPreferences` 导入收口于 9 个实现文件。
   - 在 `packages/journal_data/lib/src/registry/storage_key_registry.dart` 登记 `journal_account_switch_recovery_state_v1`、`journal_account_unverified_active_` 与 `journal_account_unverified_history_`（并正式退役 `journal_account_switch_recovery_scopes`）。
   - 切号或恢复遇检查点损坏、来源未证实归档或可疑活跃作用域时，严格执行 `W0`–`W9` 前向隔离状态机：先将可疑活跃作用域持久化隔离至按账号配额受控的未核对恢复槽（最多 4 槽，超限抛出 `QuarantineSlotFullException`），再对目标归档执行来源校验与一次性清洗，绝不命中同号早退暴露跨账号记录，也不以全库清除销毁未确认数据。
2. **主动退出登出围栏（Policy 2A）与物理非字符串容错**：
   - 只要本机存在任何待恢复、未核对隔离槽（`unverified_active_`/`unverified_history_`）、未完成恢复周期或受损归档（`hasQuarantineOrRecoveryZone`），主动退出（`clearOnLogout`）先调用 `deactivateActiveScopePreservingRecords` 保护本机记录，再回调 `revokeCredentials` 清理登录凭据：① 若已有 `_switchKey`/未解围栏或恢复状态损坏，直接刷新状态返回；② 若既有 `retained_` 槽本身受损，仅写 `pendingOwner`/`pendingGen` 挂起标记后直接返回，同时保留原受损槽与活跃记录待下次切号隔离；③ 仅当活跃域归属已证实、同号正式归档受损（`existingArchiveProtected`）且活跃值非空或已有健康 `retained_` 时，才写入 `retained_` 保留槽并落盘空检查点读围栏，确保无凭据冷启动仅落回登录页、零读取旧账号数据；若围栏验证写入发生本机存储 I/O 失败抛出异常，流程中止且凭据撤销回调可能尚未执行（不宣称在写入失败时无条件清空凭据）。
   - 归档扫描与损坏检查点恢复统一走 `ScopedPrefDriver.readRaw` 而非强转 `readString`，防止 XML 物理非字符串值（如 `<int>` / `<boolean>`）阻断退出或崩溃。
3. **云同步双引擎三阶段回退对账与单槽恢复管理 UI**：
   - 在 `packages/journal_core/lib/src/models/checkpoint_recovery_copy.dart` 定义 `CheckpointRecoveryCopy`、`SettingsRollbackBaseline` 与 `PendingPinReconcileIntent`。
   - 当恢复回退至旧可信归档（`T1`）时，恢复提交当刻采集一次 `SettingsRollbackBaseline`；首次设置云同步（`SettingsCloudSyncEngine`）通过三阶段意向（Stage I 暂存 → Settings CAS 提交并递增 `reconcileToken` → Stage II 原子提升与基线清理 → Stage III 课业解隐与观察确认）区分恢复后用户新编辑与过时 `T1` 值，防止旧隐藏状态误裁云端新置顶。
   - 在 `cloud_sync_screen.dart` 的恢复副本弹窗中，仅存在可核对内容（`copy.data != null`）的副本支持独立口令加密导出（无法核对归属或内容的副本不可导出原文，且导出本身不释放隔离槽）；未核对恢复槽需由用户单独点击并二次确认移除（`dismissUnverifiedRecoveryCopy`）方可腾出隔离槽（正常健康状态下入口完全隐藏）。
4. **冷启动 Stage 7/8 提醒与夜间个人日程恢复守门**：
   - `SessionController` 通过结构化 `AccountRestoreOutcome` 记录各恢复阶段健康状态；当提醒设置或后台同步设置阶段读失败时，暂缓覆盖原生提醒配置并保留既有夜间个人日程提醒批次，待设置健康重读后再恢复正常重排，且设备全局恢复不得早清守门位。

## 被否决的方案

- **仅在同号早退处打补丁跳过缓存**：无法解决未证实归档落盘、退出清库毁损隔离区、非字符串归档抛错以及回退后云同步覆盖新置顶的系统性同源缺陷。
- **把 `AccountSwitchRecoveryMachine` 直接依赖 `SharedPreferences`**：会扩大 `SharedPreferences` 导入面并破坏 [ADR-0008](0008-storage-consolidation-and-deferred-engine-migration.md) 的 9 文件棘轮边界；经 `ScopedPrefDriver` 抽象后可在保持 9 文件上限的同时对 `W0`–`W9` 逐写步注入故障测试。

## 后果

- 彻底关闭既有 P0 问题 b（多账号异常切号跨账号泄露）及关联登出、云同步与提醒恢复边界，已通过 23/23 严格同块断言单点变异、跨厂商多轮深审与独立复核（Codex Astra + Gemini 4 Neon）及 Android 15 `run-as` 真实 XML `<int>` 归档冷启围栏实测。
- 未核对恢复槽有单账号 4 槽配额上限：用户可先在「我的 → 记录与备份 → 待办云同步」导出其中可核对（`copy.data != null`）的记录，再按需逐槽二次确认移除以腾出隔离槽（单纯导出不会释放槽位，无法核对归属或内容的副本不支持导出原文）；正常健康状态下界面零额外侵入。
