part of 'fake_journal_scope.dart';

class DelegatingSessionAuthActions implements SessionAuthActions {
  DelegatingSessionAuthActions(this.base, {this.pulse});
  final SessionAuthActions base;
  final Listenable? pulse;

  late final ValueListenable<SessionContext> _contextListenable =
      PulseValueListenable<SessionContext>(base.contextListenable, pulse);
  late final ValueListenable<bool> _isBusyListenable =
      PulseValueListenable<bool>(base.isBusyListenable, pulse, () => isLoading);
  late final Listenable _authListenable = pulse == null
      ? base.authListenable
      : Listenable.merge(<Listenable>[base.authListenable, pulse!]);

  @override
  ValueListenable<SessionContext> get contextListenable => _contextListenable;
  @override
  ValueListenable<bool> get isBusyListenable => _isBusyListenable;
  @override
  Listenable get authListenable => _authListenable;
  @override
  SessionContext get context => base.context;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get agreementAccepted => base.agreementAccepted;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  int get nativeSessionEpoch => base.nativeSessionEpoch;
  @override
  String get profileDisplayName => base.profileDisplayName;
  @override
  String? get profileAvatarUrl => base.profileAvatarUrl;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      base.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy => base.hasUnverifiedCheckpointCopy;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      base.cloudCheckpointRecoveryFingerprint;
  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) => base.loginChaoxing(
    account: account,
    password: password,
    agreementAccepted: agreementAccepted,
  );
  @override
  Future<void> logout() => base.logout();
  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      base.createBackupSnapshot(account);
  @override
  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      base.validateBackupOwner(snapshot, account);
  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) =>
      base.restoreLocalBackup(snapshot);
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() =>
      base.readCheckpointRecoveryCopies();
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) => base.exportCheckpointRecoveryCopy(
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
  ) => base.clearCloudCheckpointRecoveryBackup(expectedEpoch, fingerprint);
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => base.dismissUnverifiedRecoveryCopy(
    expectedEpoch: expectedEpoch,
    bundleFingerprint: bundleFingerprint,
    slot: slot,
  );
}

class _StubSessionActions implements SessionAuthActions {
  const _StubSessionActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<SessionContext> get contextListenable =>
      _root._sessionContext;
  @override
  ValueListenable<bool> get isBusyListenable => _root._busyNotifier;
  @override
  Listenable get authListenable => _root._authNotifier;
  @override
  SessionContext get context => _root._sessionContext.value;
  @override
  int get accountEpoch => context.epoch;
  @override
  bool get isAuthenticated => context.isAuthenticated;
  @override
  bool get isLoading => _root._busyNotifier.value;
  @override
  bool get agreementAccepted => context.agreementAccepted;
  @override
  String? get account => context.account;
  @override
  String? get accountHash => context.accountHash;
  @override
  int get nativeSessionEpoch => context.nativeSessionEpoch;
  @override
  String get profileDisplayName => context.displayName ?? '';
  @override
  String? get profileAvatarUrl => context.avatarUrl;
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => context.errorMessage;
  @override
  bool get hasCloudCheckpointRecoveryBackup => false;
  @override
  bool get hasUnverifiedCheckpointCopy => false;
  @override
  String? get cloudCheckpointRecoveryFingerprint => null;
  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) async {}
  @override
  Future<void> logout() async {}
  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      Future<BackupSnapshot>.error(UnimplementedError());
  @override
  Future<void> validateBackupOwner(
    BackupSnapshot snapshot,
    String account,
  ) async {}
  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) async => false;
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() async =>
      null;
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) async => false;
  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) async => false;
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) async => false;
}
