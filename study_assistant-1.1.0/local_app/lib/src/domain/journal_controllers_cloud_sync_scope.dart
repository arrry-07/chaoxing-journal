part of 'journal_controllers.dart';

class _CloudSyncScopeAdapter implements CloudSyncActions {
  const _CloudSyncScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<CloudSyncViewSnapshot> get listenable =>
      _root.cloudSyncController.stateListenable;
  @override
  CloudSyncViewSnapshot get snapshot => _root.cloudSyncController.state;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  ManualCloudSyncState get cloudSyncState =>
      _root.cloudSyncController.cloudSyncState;
  @override
  bool get hasUnsyncedCloudChanges =>
      cloudSyncState.pendingCount != 0 || hasUnconfirmedCloudSettings;
  @override
  bool get hasUnconfirmedCloudSettings =>
      _root.cloudSyncController.hasUnconfirmedCloudSettings;
  @override
  int get courseworkCloudSyncDropped =>
      _root.cloudSyncController.courseworkCloudSyncDropped;
  @override
  int get courseworkCloudSyncUnabsorbed =>
      _root.cloudSyncController.courseworkCloudSyncUnabsorbed;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      _root.sessionController.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy =>
      _root.sessionController.hasUnverifiedCheckpointCopy;
  @override
  bool get journalRestoreFailed => _root.sessionController.journalRestoreFailed;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      _root.sessionController.cloudCheckpointRecoveryFingerprint;

  @override
  void setCloudForegroundActive(bool active) =>
      _root.cloudSyncController.setCloudForegroundActive(active);
  @override
  Future<CloudSyncStatus?> refreshCloudFromHome() =>
      _root.cloudSyncController.refreshCloudFromHome();
  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      _root.cloudSyncController.enableCloudSyncWithNewKey();
  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) =>
      _root.cloudSyncController.enableCloudSyncWithRecoveryCode(code);
  @override
  Future<CloudSyncResult> resumeCloudSync() =>
      _root.cloudSyncController.resumeCloudSync();
  @override
  Future<CloudSyncResult> syncManualEntriesNow() =>
      _root.cloudSyncController.syncManualEntriesNow();
  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) =>
      _root.cloudSyncController.disableCloudSync(forgetKey: forgetKey);
  @override
  Future<String?> exportCloudSyncRecoveryCode() =>
      _root.cloudSyncController.exportCloudSyncRecoveryCode();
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
