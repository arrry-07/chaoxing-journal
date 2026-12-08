import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'cloud_sync_error.dart';

/// Legacy-compatible read-only value summarizing manual-entry & settings cloud
/// synchronization state for UI screens.
@immutable
class ManualCloudSyncState {
  const ManualCloudSyncState({
    required this.isConfigured,
    required this.enabled,
    required this.hasRecoveryCode,
    required this.isSyncing,
    required this.pendingCount,
    required this.lastSyncedAt,
    required this.lastResult,
    required this.hasStorageError,
    this.settingsStatus,
  });

  final bool isConfigured;
  final bool enabled;
  final bool hasRecoveryCode;
  final bool isSyncing;
  final bool hasStorageError;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final CloudSyncResult? lastResult;
  final CloudSyncStatus? settingsStatus;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ManualCloudSyncState &&
          other.isConfigured == isConfigured &&
          other.enabled == enabled &&
          other.hasRecoveryCode == hasRecoveryCode &&
          other.isSyncing == isSyncing &&
          other.hasStorageError == hasStorageError &&
          other.pendingCount == pendingCount &&
          other.lastSyncedAt == lastSyncedAt &&
          other.lastResult == lastResult &&
          other.settingsStatus == settingsStatus;

  @override
  int get hashCode => Object.hash(
    isConfigured,
    enabled,
    hasRecoveryCode,
    isSyncing,
    hasStorageError,
    pendingCount,
    lastSyncedAt,
    lastResult,
    settingsStatus,
  );
}

/// Immutable read-only projection of end-to-end encrypted manual-entry &
/// settings cloud synchronization state owned by `CloudSyncController`.
@immutable
class CloudSyncViewSnapshot {
  CloudSyncViewSnapshot({
    this.isConfigured = false,
    this.enabled = false,
    this.hasRecoveryCode = false,
    this.isSyncing = false,
    this.hasStorageError = false,
    Set<String> dirtyEntryIds = const <String>{},
    int? pendingCount,
    this.lastSyncedAt,
    this.lastResult,
    this.settingsStatus,
    this.hasUnconfirmedCloudSettings = false,
    this.courseworkCloudSyncDropped = 0,
    this.courseworkCloudSyncUnabsorbed = 0,
    this.cloudRevision = 0,
    this.pauseRequested = false,
    this.error,
  }) : dirtyEntryIds = Set<String>.unmodifiable(dirtyEntryIds),
       pendingCount = pendingCount ?? dirtyEntryIds.length;

  const CloudSyncViewSnapshot._()
    : isConfigured = false,
      enabled = false,
      hasRecoveryCode = false,
      isSyncing = false,
      hasStorageError = false,
      dirtyEntryIds = const <String>{},
      pendingCount = 0,
      lastSyncedAt = null,
      lastResult = null,
      settingsStatus = null,
      hasUnconfirmedCloudSettings = false,
      courseworkCloudSyncDropped = 0,
      courseworkCloudSyncUnabsorbed = 0,
      cloudRevision = 0,
      pauseRequested = false,
      error = null;

  static const CloudSyncViewSnapshot empty = CloudSyncViewSnapshot._();

  final bool isConfigured;
  final bool enabled;
  final bool hasRecoveryCode;
  final bool isSyncing;
  final bool hasStorageError;
  final Set<String> dirtyEntryIds;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final CloudSyncResult? lastResult;
  final CloudSyncStatus? settingsStatus;
  final bool hasUnconfirmedCloudSettings;
  final int courseworkCloudSyncDropped;
  final int courseworkCloudSyncUnabsorbed;
  final int cloudRevision;
  final bool pauseRequested;
  final CloudSyncError? error;

  bool get hasUnsyncedCloudChanges =>
      pendingCount != 0 || hasUnconfirmedCloudSettings;

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  ManualCloudSyncState toManualCloudSyncState() => ManualCloudSyncState(
    isConfigured: isConfigured,
    enabled: enabled,
    hasRecoveryCode: hasRecoveryCode,
    isSyncing: isSyncing,
    pendingCount: pendingCount,
    lastSyncedAt: lastSyncedAt,
    lastResult: lastResult,
    hasStorageError: hasStorageError,
    settingsStatus: settingsStatus,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CloudSyncViewSnapshot &&
          other.isConfigured == isConfigured &&
          other.enabled == enabled &&
          other.hasRecoveryCode == hasRecoveryCode &&
          other.isSyncing == isSyncing &&
          other.hasStorageError == hasStorageError &&
          setEquals(other.dirtyEntryIds, dirtyEntryIds) &&
          other.pendingCount == pendingCount &&
          other.lastSyncedAt == lastSyncedAt &&
          other.lastResult == lastResult &&
          other.settingsStatus == settingsStatus &&
          other.hasUnconfirmedCloudSettings == hasUnconfirmedCloudSettings &&
          other.courseworkCloudSyncDropped == courseworkCloudSyncDropped &&
          other.courseworkCloudSyncUnabsorbed ==
              courseworkCloudSyncUnabsorbed &&
          other.cloudRevision == cloudRevision &&
          other.pauseRequested == pauseRequested &&
          other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    isConfigured,
    enabled,
    hasRecoveryCode,
    isSyncing,
    hasStorageError,
    Object.hashAllUnordered(dirtyEntryIds),
    pendingCount,
    lastSyncedAt,
    lastResult,
    settingsStatus,
    hasUnconfirmedCloudSettings,
    courseworkCloudSyncDropped,
    courseworkCloudSyncUnabsorbed,
    cloudRevision,
    pauseRequested,
    error,
  ]);
}
