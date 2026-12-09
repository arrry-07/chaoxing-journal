import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../cloud_sync/cloud_sync_view_snapshot.dart';

export '../cloud_sync/cloud_sync_error.dart';
export '../cloud_sync/cloud_sync_view_snapshot.dart';

/// Narrow domain contract consumed by cloud sync settings, foreground home
/// cloud refresh, and profile status indicators (`C3.5`).
abstract interface class CloudSyncActions {
  ValueListenable<CloudSyncViewSnapshot> get listenable;

  CloudSyncViewSnapshot get snapshot;

  int get accountEpoch;

  String? get account;

  bool get isAuthenticated;

  bool get isLoading;

  ManualCloudSyncState get cloudSyncState;

  bool get hasUnsyncedCloudChanges;

  bool get hasUnconfirmedCloudSettings;

  int get courseworkCloudSyncDropped;

  int get courseworkCloudSyncUnabsorbed;

  bool get hasCloudCheckpointRecoveryBackup;

  bool get hasUnverifiedCheckpointCopy;

  bool get journalRestoreFailed;

  String? get cloudCheckpointRecoveryFingerprint;

  void setCloudForegroundActive(bool active);

  Future<CloudSyncStatus?> refreshCloudFromHome();

  Future<CloudSyncResult> enableCloudSyncWithNewKey();

  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code);

  Future<CloudSyncResult> resumeCloudSync();

  Future<CloudSyncResult> syncManualEntriesNow();

  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false});

  Future<String?> exportCloudSyncRecoveryCode();

  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies();

  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  });

  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  );

  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  });
}
