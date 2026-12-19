part of 'journal_controllers.dart';

class _SessionScopeAdapter implements SessionAuthActions {
  const _SessionScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<SessionContext> get contextListenable =>
      _root.sessionController.contextListenable;
  @override
  ValueListenable<bool> get isBusyListenable =>
      _root.operationQueue.isBusyListenable;
  @override
  Listenable get authListenable => _root.sessionController.authListenable;
  @override
  SessionContext get context => _root.sessionController.context;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get agreementAccepted => _root.sessionController.agreementAccepted;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  int get nativeSessionEpoch => _root.sessionController.nativeSessionEpoch;
  @override
  String get profileDisplayName =>
      _root.sessionController.context.profileDisplayName;
  @override
  String? get profileAvatarUrl => _root.sessionController.avatarUrl;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      _root.sessionController.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy =>
      _root.sessionController.hasUnverifiedCheckpointCopy;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      _root.sessionController.cloudCheckpointRecoveryFingerprint;

  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) => _root.sessionController.loginChaoxing(
    account: account,
    password: password,
    agreementAccepted: agreementAccepted,
  );

  @override
  Future<void> logout() => _root.sessionController.logout();

  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      _root.sessionController.createBackupSnapshot(account);

  @override
  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      _root.sessionController.validateBackupOwner(snapshot, account);

  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) =>
      _root.sessionController.restoreLocalBackup(snapshot);

  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() =>
      _root.sessionController.readCheckpointRecoveryCopies();

  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) => _root.sessionController.exportCheckpointRecoveryCopy(
    epoch: epoch,
    bundleFingerprint: bundleFingerprint,
    source: source,
    slot: slot,
    password: password,
  );

  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) => _root.sessionController.clearCloudCheckpointRecoveryBackup(
    expectedEpoch,
    fingerprint,
  );

  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => _root.sessionController.dismissUnverifiedRecoveryCopy(
    expectedEpoch: expectedEpoch,
    bundleFingerprint: bundleFingerprint,
    slot: slot,
  );
}
