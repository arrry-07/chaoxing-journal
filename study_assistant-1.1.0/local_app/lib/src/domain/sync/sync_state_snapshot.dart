import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import 'return_check_tracker.dart';
import 'sync_error.dart';

/// Quick-refresh new-work / new-notice discovery marker.
typedef QuickRefreshDiscovery = ({
  int accountEpoch,
  DateTime observedAt,
  String? assignmentId,
});

/// Immutable read-only projection of `SyncController` state consumed by
/// `ValueListenable<SyncStateSnapshot>` subscribers.
@immutable
class SyncStateSnapshot {
  SyncStateSnapshot({
    this.isSyncing = false,
    this.isAutoSyncRunning = false,
    this.isChapterSyncing = false,
    this.chapterSyncProgressText,
    SyncReport syncReport = const SyncReport(),
    this.syncSummary = '',
    this.lastSyncAt,
    this.effectiveLastSyncAt,
    this.lastSyncAttemptAt,
    this.serverBackoffUntil,
    this.pendingVersionUpgradeRefresh = false,
    this.hadCacheBeforeLastSync = false,
    this.homeSyncProgress,
    List<Assignment> homePreviewAssignments = const <Assignment>[],
    Set<String> homePendingDeadlineIds = const <String>{},
    List<AssignmentChange> changes = const <AssignmentChange>[],
    this.lastQuickRefreshDiscovery,
    this.returnCheck = ReturnCheckState.empty,
    this.error,
  }) : syncReport = freezeReport(syncReport),
       homePreviewAssignments = homePreviewAssignments.isEmpty
           ? const <Assignment>[]
           : List<Assignment>.unmodifiable(homePreviewAssignments),
       homePendingDeadlineIds = homePendingDeadlineIds.isEmpty
           ? const <String>{}
           : Set<String>.unmodifiable(homePendingDeadlineIds),
       changes = changes.isEmpty
           ? const <AssignmentChange>[]
           : List<AssignmentChange>.unmodifiable(changes);

  static SyncSourceResult freezeSourceResult(SyncSourceResult s) =>
      SyncSourceResult(
        source: s.source,
        phase: s.phase,
        succeededCourses: s.succeededCourses,
        failedCourses: s.failedCourses,
        recordCount: s.recordCount,
        unconfirmedCount: s.unconfirmedCount,
        detailUnconfirmedCount: s.detailUnconfirmedCount,
        reasonCodes: s.reasonCodes.isEmpty
            ? const <String>[]
            : List<String>.unmodifiable(s.reasonCodes),
      );

  static List<SyncSourceResult> freezeSourceResults(
    Iterable<SyncSourceResult> results,
  ) => List<SyncSourceResult>.unmodifiable(results.map(freezeSourceResult));

  static final Expando<bool> _frozenReports = Expando<bool>('frozenSyncReport');

  static SyncReport freezeReport(SyncReport report) {
    if (identical(report, const SyncReport())) {
      return report;
    }
    var alreadyFrozen = false;
    try {
      alreadyFrozen = _frozenReports[report] == true;
    } on ArgumentError {
      alreadyFrozen = false;
    }
    if (alreadyFrozen) {
      return report;
    }
    final frozen = report.copyWith(
      issues: report.issues.isEmpty
          ? const <SyncIssue>[]
          : List<SyncIssue>.unmodifiable(report.issues),
      sourceResults: report.sourceResults.isEmpty
          ? const <SyncSourceResult>[]
          : freezeSourceResults(report.sourceResults),
    );
    _frozenReports[frozen] = true;
    return frozen;
  }

  const SyncStateSnapshot._()
    : isSyncing = false,
      isAutoSyncRunning = false,
      isChapterSyncing = false,
      chapterSyncProgressText = null,
      syncReport = const SyncReport(),
      syncSummary = '',
      lastSyncAt = null,
      effectiveLastSyncAt = null,
      lastSyncAttemptAt = null,
      serverBackoffUntil = null,
      pendingVersionUpgradeRefresh = false,
      hadCacheBeforeLastSync = false,
      homeSyncProgress = null,
      homePreviewAssignments = const <Assignment>[],
      homePendingDeadlineIds = const <String>{},
      changes = const <AssignmentChange>[],
      lastQuickRefreshDiscovery = null,
      returnCheck = ReturnCheckState.empty,
      error = null;

  static const SyncStateSnapshot empty = SyncStateSnapshot._();

  final bool isSyncing;
  final bool isAutoSyncRunning;
  final bool isChapterSyncing;
  final String? chapterSyncProgressText;
  final SyncReport syncReport;
  final String syncSummary;
  final DateTime? lastSyncAt;
  final DateTime? effectiveLastSyncAt;
  final DateTime? lastSyncAttemptAt;
  final DateTime? serverBackoffUntil;
  final bool pendingVersionUpgradeRefresh;
  final bool hadCacheBeforeLastSync;
  final AssignmentSyncProgress? homeSyncProgress;
  final List<Assignment> homePreviewAssignments;
  final Set<String> homePendingDeadlineIds;
  final List<AssignmentChange> changes;
  final QuickRefreshDiscovery? lastQuickRefreshDiscovery;
  final ReturnCheckState returnCheck;
  final SyncError? error;

  String? get returnCheckMessage => returnCheck.message;

  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      returnCheck.pendingConfirmation;

  String? get errorMessage =>
      error == null ? null : DomainErrorMessages.describe(error!);

  @override
  bool operator ==(Object other) =>
      other is SyncStateSnapshot &&
      other.isSyncing == isSyncing &&
      other.isAutoSyncRunning == isAutoSyncRunning &&
      other.isChapterSyncing == isChapterSyncing &&
      other.chapterSyncProgressText == chapterSyncProgressText &&
      identical(other.syncReport, syncReport) &&
      other.syncSummary == syncSummary &&
      other.lastSyncAt == lastSyncAt &&
      other.effectiveLastSyncAt == effectiveLastSyncAt &&
      other.lastSyncAttemptAt == lastSyncAttemptAt &&
      other.serverBackoffUntil == serverBackoffUntil &&
      other.pendingVersionUpgradeRefresh == pendingVersionUpgradeRefresh &&
      other.hadCacheBeforeLastSync == hadCacheBeforeLastSync &&
      identical(other.homeSyncProgress, homeSyncProgress) &&
      listEquals(other.homePreviewAssignments, homePreviewAssignments) &&
      setEquals(other.homePendingDeadlineIds, homePendingDeadlineIds) &&
      listEquals(other.changes, changes) &&
      other.lastQuickRefreshDiscovery == lastQuickRefreshDiscovery &&
      other.returnCheck == returnCheck &&
      other.error == error;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    isSyncing,
    isAutoSyncRunning,
    isChapterSyncing,
    chapterSyncProgressText,
    syncReport,
    syncSummary,
    lastSyncAt,
    effectiveLastSyncAt,
    lastSyncAttemptAt,
    serverBackoffUntil,
    pendingVersionUpgradeRefresh,
    hadCacheBeforeLastSync,
    homeSyncProgress,
    Object.hashAll(homePreviewAssignments),
    Object.hashAllUnordered(homePendingDeadlineIds),
    Object.hashAll(changes),
    lastQuickRefreshDiscovery,
    returnCheck,
    error,
  ]);
}
