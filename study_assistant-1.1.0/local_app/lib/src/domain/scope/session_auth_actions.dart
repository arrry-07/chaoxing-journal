import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../session/session_context.dart';

export '../session/session_context.dart';
export '../session/session_error.dart';

/// Narrow domain interface consumed by login, profile account card, and backup
/// screens (`C3.5`).
abstract interface class SessionAuthActions {
  ValueListenable<SessionContext> get contextListenable;

  ValueListenable<bool> get isBusyListenable;

  Listenable get authListenable;

  SessionContext get context;

  int get accountEpoch;

  bool get isAuthenticated;

  bool get isLoading;

  bool get agreementAccepted;

  String? get account;

  String? get accountHash;

  int get nativeSessionEpoch;

  String get profileDisplayName;

  String? get profileAvatarUrl;

  String? get recoveryWarning;

  String? get operationError;

  String? get error;

  bool get hasCloudCheckpointRecoveryBackup;

  bool get hasUnverifiedCheckpointCopy;

  String? get cloudCheckpointRecoveryFingerprint;

  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  });

  Future<void> logout();

  Future<BackupSnapshot> createBackupSnapshot(String account);

  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account);

  Future<bool> restoreLocalBackup(BackupSnapshot snapshot);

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
