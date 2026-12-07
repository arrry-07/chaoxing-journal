import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:study_assistant_mobile/src/services/app_update_service.dart';

/// Configurable fake for [AppUpdateService] supporting scripted check results,
/// download hooks, and call tracking.
class FakeAppUpdateService extends AppUpdateService {
  FakeAppUpdateService({
    this.configuredResult = const UpdateCheckResult(UpdateCheckStatus.upToDate),
    this.startupResult,
    this.manualResult,
    this.onCheckConfigured,
    this.onCheckForStartup,
    this.onCheckForManualUpdate,
    this.onDownloadApk,
  });

  UpdateCheckResult configuredResult;
  UpdateCheckResult? startupResult;
  UpdateCheckResult? manualResult;

  FutureOr<UpdateCheckResult> Function({
    required int currentVersionCode,
    CancelToken? cancelToken,
  })?
  onCheckConfigured;
  FutureOr<UpdateCheckResult> Function({
    required int currentVersionCode,
    CancelToken? cancelToken,
  })?
  onCheckForStartup;
  FutureOr<UpdateCheckResult> Function({
    required String currentVersionName,
    required int currentVersionCode,
    CancelToken? cancelToken,
  })?
  onCheckForManualUpdate;
  FutureOr<File> Function(
    AppUpdateInfo update, {
    String? targetDirectory,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  })?
  onDownloadApk;

  int configuredCheckCalls = 0;
  int startupCheckCalls = 0;
  int manualCheckCalls = 0;
  int downloadCalls = 0;

  @override
  Future<UpdateCheckResult> checkConfigured({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async {
    configuredCheckCalls++;
    if (onCheckConfigured != null) {
      return await onCheckConfigured!(
        currentVersionCode: currentVersionCode,
        cancelToken: cancelToken,
      );
    }
    return configuredResult;
  }

  @override
  Future<UpdateCheckResult> checkForStartup({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async {
    startupCheckCalls++;
    if (onCheckForStartup != null) {
      return await onCheckForStartup!(
        currentVersionCode: currentVersionCode,
        cancelToken: cancelToken,
      );
    }
    return startupResult ?? configuredResult;
  }

  @override
  Future<UpdateCheckResult> checkForManualUpdate({
    required String currentVersionName,
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async {
    manualCheckCalls++;
    if (onCheckForManualUpdate != null) {
      return await onCheckForManualUpdate!(
        currentVersionName: currentVersionName,
        currentVersionCode: currentVersionCode,
        cancelToken: cancelToken,
      );
    }
    return manualResult ?? configuredResult;
  }

  @override
  Future<File> downloadApk(
    AppUpdateInfo update, {
    String? targetDirectory,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    downloadCalls++;
    if (onDownloadApk != null) {
      return await onDownloadApk!(
        update,
        targetDirectory: targetDirectory,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
    }
    throw UnimplementedError(
      'FakeAppUpdateService.downloadApk called without onDownloadApk handler',
    );
  }
}
