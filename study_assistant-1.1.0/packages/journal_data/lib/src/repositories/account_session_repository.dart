import 'package:journal_core/journal_core.dart';

/// Account-session scope, account switching, checkpoint recovery, and
/// whole-account backup/restore repository contract.
///
/// Invariants:
/// 1. Account isolation & generation (master plan #3): account switching
///    archives the outgoing scope and guards writes against stale owners or
///    unresolved switch checkpoints.
/// 2. Cross-domain atomic transaction (13.1 #1): [restoreBackupSnapshot] owns
///    the whole-account backup restore transaction and rolls back all scoped
///    data together if any stage fails; callers must never compose it from
///    narrower repositories.
/// 3. Backup compatibility (master plan #7): legacy backup versions remain
///    importable while rejecting snapshots belonging to another account.
/// 4. Recovery fence (master plan #6, #10): corrupted checkpoints or recovery
///    warnings block unsafe export and preserve damaged originals.
abstract interface class AccountSessionRepository {
  bool get crossEngineLockEnabled;

  set crossEngineLockEnabled(bool value);

  Future<void> activateAccount(String account, {String? previousAccount});

  Future<void> clear();

  /// Fence protected records before revoking credentials. For an ordinary
  /// logout, erase the scope only after credential removal confirms the session.
  Future<void> clearOnLogout({Future<bool> Function()? revokeCredentials});

  Future<void> deactivateActiveScopePreservingRecords();

  bool get hasActiveScopeFence;

  Future<bool> checkActiveScopeFence();

  Future<void> purgeLegacyHistoricalSweepKeys(String account);

  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account);

  Future<BackupSnapshot> createBackupSnapshot(String account);

  Future<bool> restoreBackupSnapshot(
    BackupSnapshot snapshot,
    String account, {
    Future<Set<String>?> Function(Object? metadata)? syncedCourseworkKeys,
    Future<bool> Function()? canCommit,
  });

  String? get recoveryWarning;

  set recoveryWarning(String? value);

  bool get accountReloadDataNeedsRecovery;

  int get accountReloadRecoveryRevision;

  bool get syncCheckpointNeedsRecovery;

  String? get checkpointRecoveryFingerprint;

  bool hasUnverifiedCheckpointCopy(String account);

  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<bool> clearCloudCheckpointRecoveryBackup(
    String account, {
    required String fingerprint,
    required Future<bool> Function() canCommit,
  });

  Future<bool> dismissUnverifiedRecoveryCopy(
    String account, {
    required int slot,
    required String bundleFingerprint,
    required Future<bool> Function() canCommit,
  });

  Future<SettingsRollbackBaseline?> readPendingSettingsRollbackBaseline(
    String account,
  );

  Future<PendingPinReconcileIntent?> readPendingPinReconcileIntent(
    String account,
  );

  Future<void> savePendingPinReconcileIntent(
    String account,
    PendingPinReconcileIntent intent, {
    required Future<bool> Function() canCommit,
  });

  Future<void> clearStagedPinReconcileIntent(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<void> markSettingsRollbackReconciled(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<void> clearPendingPinUnhideKeys(
    String account, {
    required Future<bool> Function() canCommit,
  });

  Future<void> acknowledgeObservedPinKeys(
    String account,
    Set<String> observedPinKeys, {
    Future<bool> Function()? canCommit,
  });

  /// Runs a handle-free side effect (for example widget snapshot persistence
  /// or recovery-code key lookup) inside the repository's serialized queue
  /// and active-account / commit-gate guard without exposing storage handles.
  Future<T> runSerializedSideEffect<T>(
    Future<T> Function() action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  });

  void dispose();
}
