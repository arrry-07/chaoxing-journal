part of 'fake_journal_scope.dart';

class DelegatingCloudSyncActions implements CloudSyncActions {
  DelegatingCloudSyncActions(this.base, {this.pulse});
  final CloudSyncActions base;
  final Listenable? pulse;

  late final ValueListenable<CloudSyncViewSnapshot> _listenable =
      PulseValueListenable<CloudSyncViewSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<CloudSyncViewSnapshot> get listenable => _listenable;
  @override
  CloudSyncViewSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  ManualCloudSyncState get cloudSyncState => base.cloudSyncState;
  @override
  bool get hasUnsyncedCloudChanges => base.hasUnsyncedCloudChanges;
  @override
  bool get hasUnconfirmedCloudSettings => base.hasUnconfirmedCloudSettings;
  @override
  int get courseworkCloudSyncDropped => base.courseworkCloudSyncDropped;
  @override
  int get courseworkCloudSyncUnabsorbed => base.courseworkCloudSyncUnabsorbed;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      base.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy => base.hasUnverifiedCheckpointCopy;
  @override
  bool get journalRestoreFailed => base.journalRestoreFailed;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      base.cloudCheckpointRecoveryFingerprint;
  @override
  void setCloudForegroundActive(bool active) =>
      base.setCloudForegroundActive(active);
  @override
  Future<CloudSyncStatus?> refreshCloudFromHome() =>
      base.refreshCloudFromHome();
  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      base.enableCloudSyncWithNewKey();
  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) =>
      base.enableCloudSyncWithRecoveryCode(code);
  @override
  Future<CloudSyncResult> resumeCloudSync() => base.resumeCloudSync();
  @override
  Future<CloudSyncResult> syncManualEntriesNow() => base.syncManualEntriesNow();
  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) =>
      base.disableCloudSync(forgetKey: forgetKey);
  @override
  Future<String?> exportCloudSyncRecoveryCode() =>
      base.exportCloudSyncRecoveryCode();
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

class _StubCloudSyncActions implements CloudSyncActions {
  const _StubCloudSyncActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<CloudSyncViewSnapshot> get listenable => _root._cloudNotifier;
  @override
  CloudSyncViewSnapshot get snapshot => _root._cloudNotifier.value;
  @override
  int get accountEpoch => _root._sessionContext.value.epoch;
  @override
  String? get account => _root._sessionContext.value.account;
  @override
  bool get isAuthenticated => _root._sessionContext.value.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  ManualCloudSyncState get cloudSyncState => const ManualCloudSyncState(
    isConfigured: false,
    enabled: false,
    hasRecoveryCode: false,
    isSyncing: false,
    hasStorageError: false,
    pendingCount: 0,
    lastSyncedAt: null,
    lastResult: null,
  );
  @override
  bool get hasUnsyncedCloudChanges => false;
  @override
  bool get hasUnconfirmedCloudSettings => false;
  @override
  int get courseworkCloudSyncDropped => 0;
  @override
  int get courseworkCloudSyncUnabsorbed => 0;
  @override
  bool get hasCloudCheckpointRecoveryBackup => false;
  @override
  bool get hasUnverifiedCheckpointCopy => false;
  @override
  bool get journalRestoreFailed => false;
  @override
  String? get cloudCheckpointRecoveryFingerprint => null;
  @override
  void setCloudForegroundActive(bool active) {}
  @override
  Future<CloudSyncStatus?> refreshCloudFromHome() async => null;
  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> resumeCloudSync() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> syncManualEntriesNow() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<String?> exportCloudSyncRecoveryCode() async => null;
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
