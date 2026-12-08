import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';

import '../sync/return_check_tracker.dart';
import '../sync/sync_state_snapshot.dart';

export '../sync/return_check_tracker.dart'
    show BackgroundCheckResult, ReturnCheckConfirmation, ReturnCheckState;
export '../sync/sync_error.dart';
export '../sync/sync_state_snapshot.dart';

/// Narrow sync/warning probe consumed by `ClawdCompanionController` without
/// coupling UI companion widgets to any concrete domain controller.
abstract interface class ClawdSyncNoticeSource {
  bool get isLoading;
  SyncReport get syncReport;
  bool get hasNonQuietServiceWarning;
  String? get recoveryWarning;
  String? get operationError;
}

/// Immutable projection of synchronization status, warning flags, and session
/// epoch observed by [SyncStatusFeed] subscribers.
@immutable
class SyncStatusSnapshot {
  SyncStatusSnapshot({
    this.syncState = SyncStateSnapshot.empty,
    this.accountEpoch = 0,
    this.accountHash,
    this.isAuthenticated = false,
    this.isLoading = false,
    this.hasNonQuietServiceWarning = false,
    this.hasWidgetWarningOnly = false,
    List<String> serviceWarnings = const <String>[],
    this.recoveryWarning,
    this.operationError,
    this.error,
  }) : serviceWarnings = List<String>.unmodifiable(serviceWarnings);

  const SyncStatusSnapshot._()
    : syncState = SyncStateSnapshot.empty,
      accountEpoch = 0,
      accountHash = null,
      isAuthenticated = false,
      isLoading = false,
      hasNonQuietServiceWarning = false,
      hasWidgetWarningOnly = false,
      serviceWarnings = const <String>[],
      recoveryWarning = null,
      operationError = null,
      error = null;

  static const SyncStatusSnapshot empty = SyncStatusSnapshot._();

  final SyncStateSnapshot syncState;
  final int accountEpoch;
  final String? accountHash;
  final bool isAuthenticated;
  final bool isLoading;
  final bool hasNonQuietServiceWarning;
  final bool hasWidgetWarningOnly;
  final List<String> serviceWarnings;
  final String? recoveryWarning;
  final String? operationError;
  final String? error;

  SyncReport get syncReport => syncState.syncReport;
  String get syncSummary => syncState.syncSummary;
  DateTime? get lastSyncAt => syncState.lastSyncAt;
  bool get hadCacheBeforeLastSync => syncState.hadCacheBeforeLastSync;
  bool get isChapterSyncing => syncState.isChapterSyncing;
  String? get chapterSyncProgressText => syncState.chapterSyncProgressText;
  List<AssignmentChange> get changes => syncState.changes;
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      syncState.lastQuickRefreshDiscovery;
  String? get returnCheckMessage => syncState.returnCheckMessage;
  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      syncState.pendingReturnConfirmation;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncStatusSnapshot &&
          other.syncState == syncState &&
          other.accountEpoch == accountEpoch &&
          other.accountHash == accountHash &&
          other.isAuthenticated == isAuthenticated &&
          other.isLoading == isLoading &&
          other.hasNonQuietServiceWarning == hasNonQuietServiceWarning &&
          other.hasWidgetWarningOnly == hasWidgetWarningOnly &&
          listEquals(other.serviceWarnings, serviceWarnings) &&
          other.recoveryWarning == recoveryWarning &&
          other.operationError == operationError &&
          other.error == error;

  @override
  int get hashCode => Object.hash(
    syncState,
    accountEpoch,
    accountHash,
    isAuthenticated,
    isLoading,
    hasNonQuietServiceWarning,
    hasWidgetWarningOnly,
    Object.hashAll(serviceWarnings),
    recoveryWarning,
    operationError,
    error,
  );
}

/// Narrow domain feed & action contract for sync status banners, pull-to-refresh,
/// return-check confirmation, assignment changes, and diagnostics (`C3.5`).
abstract interface class SyncStatusFeed implements ClawdSyncNoticeSource {
  ValueListenable<SyncStatusSnapshot> get listenable;

  SyncStatusSnapshot get snapshot;

  int get accountEpoch;

  String? get accountHash;

  bool get isAuthenticated;

  @override
  bool get isLoading;

  @override
  SyncReport get syncReport;

  String get syncSummary;

  DateTime? get lastSyncAt;

  bool get hadCacheBeforeLastSync;

  bool get isChapterSyncing;

  String? get chapterSyncProgressText;

  List<AssignmentChange> get changes;

  QuickRefreshDiscovery? get lastQuickRefreshDiscovery;

  String? get returnCheckMessage;

  ReturnCheckConfirmation? get pendingReturnConfirmation;

  @override
  bool get hasNonQuietServiceWarning;

  bool get hasWidgetWarningOnly;

  List<String> get serviceWarnings;

  @override
  String? get recoveryWarning;

  @override
  String? get operationError;

  String? get error;

  SyncDiagnostics get syncDiagnostics;

  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings;

  Map<String, String> get knownCourseNamesByKey;

  String exportSanitizedSyncDiagnostics();

  ReturnCheckConfirmation? consumeReturnCheckConfirmation();

  void beginAssignmentVisit(String id);

  void cancelAssignmentVisit(String id);

  void markAssignmentVisitLeftApp();

  void dismissReturnCheck();

  Future<void> checkReturnedAssignment();

  Future<bool> runDueAutoSync({DateTime? now});

  void cancelSynchronization();

  Future<void> syncAssignments();

  Future<void> syncDeepCheck();

  Future<void> syncAllTerms();

  Future<void> refreshSingleCourse(String courseKey);

  Future<void> syncTargetedCourses(Set<String> courseKeys);

  Future<void> retryLastSyncAfterVerification();

  Future<bool> verifySessionInBrowser({bool courseInspection = false});

  Future<bool> syncCourseChapters({String? courseKey});

  Assignment? findAssignment(String assignmentId);

  Assignment? findAnyAssignment(String assignmentId);
}
