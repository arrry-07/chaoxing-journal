import 'package:flutter/foundation.dart';

import '../../services/app_update_service.dart';
import 'app_update_error.dart';

enum UpdatePhase {
  idle,
  checking,
  checked,
  available,
  downloading,
  verifying,
  ready,
  installing,
  failed,
  cancelled,
}

/// Immutable read-only projection of in-app release check, APK transfer,
/// signature verification, and installer handoff state owned by
/// `AppUpdateController`.
@immutable
class AppUpdateViewSnapshot {
  AppUpdateViewSnapshot({
    this.phase = UpdatePhase.idle,
    this.verificationFailed = false,
    this.checkStatus,
    AppUpdateInfo? candidate,
    this.message = '正在检查更新…',
    this.downloadedPath,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.bytesPerSecond = 0,
    this.dialogIsOpen = false,
    this.hasShownDialog = false,
    this.error,
  }) : candidate = candidate == null
           ? null
           : AppUpdateInfo(
               versionName: candidate.versionName,
               releaseUrl: candidate.releaseUrl,
               apkName: candidate.apkName,
               apkDownloadUrl: candidate.apkDownloadUrl,
               releaseNotes: candidate.releaseNotes,
               apkSize: candidate.apkSize,
               versionCode: candidate.versionCode,
               sha256Hash: candidate.sha256Hash,
               applicationId: candidate.applicationId,
               backupApkUrls: List<String>.unmodifiable(
                 candidate.backupApkUrls,
               ),
             );

  const AppUpdateViewSnapshot._()
    : phase = UpdatePhase.idle,
      verificationFailed = false,
      checkStatus = null,
      candidate = null,
      message = '正在检查更新…',
      downloadedPath = null,
      receivedBytes = 0,
      totalBytes = -1,
      bytesPerSecond = 0,
      dialogIsOpen = false,
      hasShownDialog = false,
      error = null;

  static const AppUpdateViewSnapshot initial = AppUpdateViewSnapshot._();

  final UpdatePhase phase;
  final bool verificationFailed;
  final UpdateCheckStatus? checkStatus;
  final AppUpdateInfo? candidate;
  final String message;
  final String? downloadedPath;
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final bool dialogIsOpen;
  final bool hasShownDialog;
  final AppUpdateError? error;

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  static bool _infoEquals(AppUpdateInfo? a, AppUpdateInfo? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.versionName == b.versionName &&
        a.versionCode == b.versionCode &&
        a.releaseUrl == b.releaseUrl &&
        a.apkName == b.apkName &&
        a.apkDownloadUrl == b.apkDownloadUrl &&
        a.releaseNotes == b.releaseNotes &&
        a.apkSize == b.apkSize &&
        a.sha256Hash == b.sha256Hash &&
        a.applicationId == b.applicationId &&
        listEquals(a.backupApkUrls, b.backupApkUrls);
  }

  static int? _infoHash(AppUpdateInfo? info) => info == null
      ? null
      : Object.hash(
          info.versionName,
          info.versionCode,
          info.releaseUrl,
          info.apkName,
          info.apkDownloadUrl,
          info.releaseNotes,
          info.apkSize,
          info.sha256Hash,
          info.applicationId,
          Object.hashAll(info.backupApkUrls),
        );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppUpdateViewSnapshot &&
          other.phase == phase &&
          other.verificationFailed == verificationFailed &&
          other.checkStatus == checkStatus &&
          _infoEquals(other.candidate, candidate) &&
          other.message == message &&
          other.downloadedPath == downloadedPath &&
          other.receivedBytes == receivedBytes &&
          other.totalBytes == totalBytes &&
          other.bytesPerSecond == bytesPerSecond &&
          other.dialogIsOpen == dialogIsOpen &&
          other.hasShownDialog == hasShownDialog &&
          other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    phase,
    verificationFailed,
    checkStatus,
    _infoHash(candidate),
    message,
    downloadedPath,
    receivedBytes,
    totalBytes,
    bytesPerSecond,
    dialogIsOpen,
    hasShownDialog,
    error,
  ]);
}
