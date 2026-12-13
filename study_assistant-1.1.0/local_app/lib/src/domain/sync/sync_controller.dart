// 课业多源同步、外部对账与返回检查领域控制器。
//
// 调用方必须遵守的不变量：
// 1. 同步提交顺序与租约护栏：写盘前必须先经 `SessionReadPort` 核对代次与跨引擎同步/写租约，
//    再落盘课业快照并按读取时的 `mutationVersion` 提交原生提醒计划，禁止跳过提交时序。
// 2. 外部同步状态对账：`reconcileExternalSyncState` 用于在后台引擎或外部写入发生后重新对齐
//    本机快照与内存投影，避免前台视图与持久化状态分叉。
// 3. 不可变快照与密封错误：仅通过 `ValueListenable<SyncStateSnapshot>` 暴露同步状态，
//    错误统一归口 `SyncError` 密封层级，失败时严禁以空结果覆盖既有课业快照。

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../../app/app_version.dart';
import '../../services/assignment_sync_coordinator.dart';
import '../../services/background_reminder_gateway.dart';
import '../serial_operation_queue.dart';
import '../session/session_context.dart';
import '../session/session_controller.dart'
    show AssignmentSessionCoordinator, LoginInterruptedException;
import '../session/session_read_port.dart';
import 'return_check_tracker.dart';
import 'sync_error.dart';
import 'sync_state_snapshot.dart';

export 'return_check_tracker.dart';
export 'sync_error.dart';
export 'sync_state_snapshot.dart';

typedef SyncWarningLogger =
    void Function(
      String tag,
      String code,
      String message,
      StackTrace? stackTrace,
    );

typedef PreviewAssignmentsMerger =
    List<Assignment> Function(
      List<Assignment> existing,
      List<Assignment> incoming, {
      Set<String> hiddenCompletedIds,
      bool includeCompleted,
    });

List<Assignment> _defaultPreviewMerger(
  List<Assignment> existing,
  List<Assignment> incoming, {
  Set<String> hiddenCompletedIds = const <String>{},
  bool includeCompleted = false,
}) {
  final byId = <String, Assignment>{
    for (final row in existing) row.id: row,
    for (final row in incoming) row.id: row,
  };
  return [
    for (final row in byId.values)
      if (includeCompleted ||
          (!row.isCompleted && !hiddenCompletedIds.contains(row.id)))
        row,
  ];
}

class _SyncRequest {
  _SyncRequest({
    required this.manual,
    required this.forceDetailRevalidation,
    required this.scope,
    required this.targetedCourseKeys,
    required this.skipTaskEngineProbe,
    required this.verificationResume,
    required this.initialAllTerms,
    this.bypassDaytimeWindow = false,
    this.attemptAt,
  });

  final bool forceDetailRevalidation;
  final AssignmentSyncScope scope;
  final Set<String> targetedCourseKeys;
  final bool skipTaskEngineProbe;
  bool cancelled = false;
  final bool manual;
  final bool verificationResume;
  final bool initialAllTerms;
  final bool bypassDaytimeWindow;
  final DateTime? attemptAt;

  bool canServe(_SyncRequest request) =>
      forceDetailRevalidation == request.forceDetailRevalidation &&
      scope == request.scope &&
      skipTaskEngineProbe == request.skipTaskEngineProbe &&
      verificationResume == request.verificationResume &&
      initialAllTerms == request.initialAllTerms &&
      bypassDaytimeWindow == request.bypassDaytimeWindow &&
      setEquals(targetedCourseKeys, request.targetedCourseKeys);
}

/// Cross-domain collaboration callbacks bridging `SyncController` with sibling
/// domains (`SessionController`, `ReminderController`, `PersonalController`,
/// `CloudSyncController`).
///
/// Every callback is optional with a safe standalone default so `SyncController`
/// can be unit-tested in complete isolation without `AssignmentStore`.
class SyncCollaborationHooks {
  const SyncCollaborationHooks({
    this.refreshChaoxingSession,
    this.needsProfileRecovery,
    this.setNeedsProfileRecovery,
    this.setJournalRestoreFailed,
    this.addRecoveryWarning,
    this.readRepublishInFlight,
    this.republishCloudStateIfPending,
    this.checkActiveScopeFence,
    this.acknowledgeObservedPinKeys,
    this.readCourseNotices,
    this.writeCourseNotices,
    this.readCourseChapters,
    this.writeCourseChapters,
    this.readCourseworkState,
    this.writeCourseworkState,
    this.reconcileCourseworkState,
    this.readCourseTermPreferences,
    this.readUnfollowedCourses,
    this.followsCourse,
    this.isCourseActive,
    this.findVisibleAssignment,
    this.readCourseAssignments,
    this.isPreScopedCourseAssignments,
    this.readHomeCatalogAssignments,
    this.readHomeDisplayIndex,
    this.readAccountEpoch,
    this.invokeReconcileExternalSyncState,
    this.onDerivedCachesInvalidated,
    this.readBackgroundCheckSettings,
    this.markReminderMutationPending,
    this.afterAssignmentsChanged,
    this.reconcileBackgroundControls,
    this.recordBackgroundCheckObservation,
    this.setBackgroundWarning,
    this.hasAnyWarningBuckets,
    this.hasWidgetWarningOnly,
    this.onSyncErrorUpdated,
    this.onQueuedOperationStart,
    this.onPublish,
  });

  final Future<void> Function({int? syncOperation})? refreshChaoxingSession;
  final bool Function()? needsProfileRecovery;
  final void Function(bool value)? setNeedsProfileRecovery;
  final void Function(bool failed)? setJournalRestoreFailed;
  final void Function(String warning)? addRecoveryWarning;
  final Future<bool>? Function()? readRepublishInFlight;
  final Future<bool> Function()? republishCloudStateIfPending;
  final Future<bool> Function()? checkActiveScopeFence;
  final Future<void> Function(
    String account,
    Set<String> observedPinKeys, {
    required Future<bool> Function() canCommit,
  })?
  acknowledgeObservedPinKeys;

  final CourseNoticeCollection Function()? readCourseNotices;
  final void Function(CourseNoticeCollection value)? writeCourseNotices;
  final CourseChapterCatalog Function()? readCourseChapters;
  final void Function(CourseChapterCatalog value)? writeCourseChapters;
  final LocalCourseworkState Function()? readCourseworkState;
  final void Function(LocalCourseworkState value)? writeCourseworkState;
  final Future<void> Function()? reconcileCourseworkState;
  final CourseTermPreferences Function()? readCourseTermPreferences;
  final Set<String> Function()? readUnfollowedCourses;
  final bool Function(String courseKey)? followsCourse;
  final bool Function(String courseKey)? isCourseActive;
  final Assignment? Function(String assignmentId)? findVisibleAssignment;
  final List<Assignment> Function()? readCourseAssignments;
  final bool Function(List<Assignment> sources)? isPreScopedCourseAssignments;
  final List<Assignment> Function()? readHomeCatalogAssignments;
  final AssignmentDisplayIndex Function()? readHomeDisplayIndex;
  final int Function()? readAccountEpoch;
  final Future<bool> Function()? invokeReconcileExternalSyncState;
  final VoidCallback? onDerivedCachesInvalidated;

  final BackgroundCheckSettings Function()? readBackgroundCheckSettings;
  final Future<void> Function()? markReminderMutationPending;
  final Future<bool> Function({
    bool completeSync,
    bool detectNewAssignments,
    bool syncCompleted,
    bool allowSourceBaselineUpdate,
    String? syncFailure,
    DateTime? completedAt,
  })?
  afterAssignmentsChanged;
  final Future<bool> Function({DateTime? now})? reconcileBackgroundControls;
  final Future<void> Function(
    BackgroundSyncTrigger trigger,
    BackgroundCheckResult result,
  )?
  recordBackgroundCheckObservation;
  final void Function(String? warning, {bool addToServiceBucket})?
  setBackgroundWarning;
  final bool Function()? hasAnyWarningBuckets;
  final bool Function()? hasWidgetWarningOnly;

  final void Function(SyncError? error)? onSyncErrorUpdated;
  final VoidCallback? onQueuedOperationStart;
  final VoidCallback? onPublish;
}

/// Domain controller owning Chaoxing coursework synchronization, progressive
/// home preview streaming, `9010` verification retry continuation, 2-minute
/// pure-network cooldown & server backoff, cross-engine external sync
/// reconciliation, chapter progress sync, and return-check ticket orchestration
/// (`C3.2`).
class SyncController extends ChangeNotifier {
  static const Duration networkRetryCooldown = Duration(minutes: 2);
  static final Expando<_SyncRequest> _syncRequests = Expando<_SyncRequest>();

  SyncController({
    required SessionReadPort session,
    required this.courseworkRepository,
    required this.personalStateRepository,
    required this.syncMetadata,
    required this.deviceSettings,
    required this.chaoxingClient,
    this.backgroundReminderGateway = const BackgroundReminderGateway(),
    this.nativeLeaseOwner,
    this.notificationRemoteStart,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    int? appVersionCode,
    SerialOperationQueue? operationQueue,
    ReturnCheckTracker? returnCheckTracker,
    PreviewAssignmentsMerger? mergePreviewAssignments,
    SyncWarningLogger? warningLogger,
    SyncCollaborationHooks hooks = const SyncCollaborationHooks(),
    bool bindClientVerificationProbe = true,
  }) : _session = session,
       _logRecorder = logRecorder ?? AppLogRecorder.foreground,
       _clock = clock ?? DateTime.now,
       _appVersionCode = appVersionCode ?? AppVersion.code,
       _operationQueue = operationQueue ?? SerialOperationQueue(),
       _ownsOperationQueue = operationQueue == null,
       returnCheckTracker =
           returnCheckTracker ?? ReturnCheckTracker(clock: clock),
       _ownsReturnCheckTracker = returnCheckTracker == null,
       _mergePreviewAssignments =
           mergePreviewAssignments ?? _defaultPreviewMerger,
       _warningLogger = warningLogger,
       _hooks = hooks,
       _bindClientVerificationProbe = bindClientVerificationProbe {
    _operationQueue.isBusyListenable.addListener(_onQueueBusyChanged);
    returnCheckTrackerListener = syncStateNotifierOnly;
    this.returnCheckTracker.stateListenable.addListener(
      returnCheckTrackerListener,
    );
    if (_bindClientVerificationProbe) {
      chaoxingClient.onVerificationProbe = _recordVerificationProbe;
    }
    syncStateNotifierOnly();
  }

  final SessionReadPort _session;
  final CourseworkRepository courseworkRepository;
  final PersonalStateRepository personalStateRepository;
  final SyncMetadataRepository syncMetadata;
  final DeviceSettingsAndFenceRepository deviceSettings;
  final ChaoxingLocalClient chaoxingClient;
  final BackgroundReminderGateway backgroundReminderGateway;
  final String? nativeLeaseOwner;
  final NotificationRemoteStartContext? notificationRemoteStart;
  final AppLogRecorder _logRecorder;
  final DateTime Function() _clock;
  final int _appVersionCode;
  final SerialOperationQueue _operationQueue;
  final bool _ownsOperationQueue;
  final ReturnCheckTracker returnCheckTracker;
  final bool _ownsReturnCheckTracker;
  late final VoidCallback returnCheckTrackerListener;
  final PreviewAssignmentsMerger _mergePreviewAssignments;
  final SyncWarningLogger? _warningLogger;
  final bool _bindClientVerificationProbe;
  SyncCollaborationHooks _hooks;

  late final ValueNotifier<SyncStateSnapshot> _stateNotifier =
      ValueNotifier<SyncStateSnapshot>(_buildSnapshot());

  // --- Sync & projection fields (Inventory §5.2) ---
  final List<Assignment> _assignments = <Assignment>[];
  List<Assignment> _hiddenAssignments = <Assignment>[];
  List<CourseRef> _courses = const <CourseRef>[];
  List<AssignmentChange> _changes = const <AssignmentChange>[];

  SyncReport _syncReport = const SyncReport();
  SyncEvidenceProbes _lastSyncEvidence = const SyncEvidenceProbes.empty();
  ({
    int generation,
    SyncReport report,
    BackgroundSyncTrigger trigger,
    _SyncRequest request,
    bool preferIncrementalDetails,
  })?
  _verificationRetry;
  List<SyncSourceResult> _lastSyncSourceResults = const <SyncSourceResult>[];

  DateTime? _lastSyncAt;
  DateTime? _lastSyncAttemptAt;
  DateTime? _serverBackoffUntil;
  bool _pendingVersionUpgradeRefresh = false;
  bool _autoSyncRunning = false;

  bool _isChapterSyncing = false;
  String? _chapterSyncProgressText;
  QuickRefreshDiscovery? _lastQuickRefreshDiscovery;

  AssignmentSyncProgress? _homeSyncProgress;
  List<Assignment> _homePreviewAssignments = <Assignment>[];
  Set<String> _homePendingDeadlineIds = <String>{};
  AssignmentSyncProgress? _queuedHomeProgress;
  Timer? _homeProgressTimer;
  bool _hadCacheBeforeLastSync = false;

  List<Assignment>? _homeCatalogCache;
  AssignmentDisplayIndex? _homeDisplayIndex;
  Set<String>? _persistedIdsCache;
  Set<String>? _previewIdsCache;

  Future<String?>? _syncInFlight;
  int _syncOperation = 0;
  bool _syncCancelled = false;
  bool _remoteReadInvoked = false;
  String? _syncSkipReason;
  int? _syncSkipReasonOperation;
  int? _syncSkipReasonGeneration;
  SessionSnapshot? _activeSyncSession;

  SyncError? _error;
  bool _disposed = false;

  void bindHooks(SyncCollaborationHooks hooks) {
    _hooks = hooks;
    syncStateNotifierOnly();
  }

  // --- Public read-only accessors & listenables ---
  ValueListenable<SyncStateSnapshot> get stateListenable => _stateNotifier;

  SyncStateSnapshot get state => _stateNotifier.value;

  SerialOperationQueue get operationQueue => _operationQueue;

  bool get isDisposed => _disposed || _session.isDisposed;

  bool get isSyncing => _operationQueue.isBusy;

  bool get isAutoSyncRunning => _autoSyncRunning;

  bool get isChapterSyncing => _isChapterSyncing;

  String? get chapterSyncProgressText => _chapterSyncProgressText;

  List<Assignment> get assignments =>
      List<Assignment>.unmodifiable(_assignments);

  /// Direct read-only view of the underlying visible list for internal sibling
  /// projections avoiding redundant list allocations.
  List<Assignment> get rawAssignments => _assignments;

  List<Assignment> get hiddenAssignments =>
      List<Assignment>.unmodifiable(_hiddenAssignments);

  List<Assignment> get rawHiddenAssignments => _hiddenAssignments;

  List<CourseRef> get courses => _courses;

  List<AssignmentChange> get changes => _changes;

  set changes(List<AssignmentChange> value) {
    _changes = List<AssignmentChange>.unmodifiable(value);
    syncStateNotifierOnly();
  }

  static List<SyncSourceResult> _freezeSourceResults(
    Iterable<SyncSourceResult> results,
  ) => SyncStateSnapshot.freezeSourceResults(results);

  static SyncReport _freezeReport(SyncReport report) =>
      SyncStateSnapshot.freezeReport(report);

  void _assignSyncReport(SyncReport next) {
    _syncReport = _freezeReport(next);
  }

  SyncReport get syncReport => _syncReport;

  set syncReport(SyncReport value) {
    _assignSyncReport(value);
    syncStateNotifierOnly();
  }

  List<SyncSourceResult> get lastSyncSourceResults => _lastSyncSourceResults;

  SyncEvidenceProbes get lastSyncEvidence => _lastSyncEvidence;

  DateTime? get rawLastSyncAt => _lastSyncAt;

  DateTime? get lastSyncAt =>
      _lastSyncAt ??
      (_syncReport.phase == SyncPhase.success
          ? _syncReport.lastFullSuccessAt
          : null);

  DateTime? get lastSyncAttemptAt => _lastSyncAttemptAt;

  DateTime? get serverBackoffUntil => _serverBackoffUntil;

  bool get pendingVersionUpgradeRefresh => _pendingVersionUpgradeRefresh;

  void setPendingVersionUpgradeRefresh(bool value) {
    _pendingVersionUpgradeRefresh = value;
    syncStateNotifierOnly();
  }

  bool get hadCacheBeforeLastSync => _hadCacheBeforeLastSync;

  AssignmentSyncProgress? get homeSyncProgress => _homeSyncProgress;

  List<Assignment> get homePreviewAssignments =>
      List<Assignment>.unmodifiable(_homePreviewAssignments);

  List<Assignment> get rawHomePreviewAssignments => _homePreviewAssignments;

  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      _lastQuickRefreshDiscovery;

  String? get returnCheckMessage => returnCheckTracker.returnCheckMessage;

  set returnCheckMessage(String? value) {
    returnCheckTracker.returnCheckMessage = value;
    syncStateNotifierOnly();
  }

  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      returnCheckTracker.pendingReturnConfirmation;

  SyncError? get error => _error;

  String? get errorMessage =>
      _error == null ? null : DomainErrorMessages.describe(_error!);

  int get currentSyncOperation => _syncOperation;

  bool get isSyncCancelled => _syncCancelled;

  bool isSyncOperationActive(int syncOperation) =>
      !_syncCancelled && syncOperation == _syncOperation;

  bool get hasLocalAssignments =>
      _assignments.isNotEmpty || _hiddenAssignments.isNotEmpty;

  String get syncSummary {
    final hasWarnings = _hooks.hasAnyWarningBuckets?.call() ?? false;
    if (hasWarnings && _syncReport.phase == SyncPhase.success) {
      final widgetOnly = _hooks.hasWidgetWarningOnly?.call() ?? false;
      return widgetOnly ? '作业已更新，小组件需要处理' : '作业已更新，提醒或小组件需要处理';
    }
    return _syncReport.summary;
  }

  DateTime? get latestAttemptAt {
    final attempt = _lastSyncAttemptAt;
    final success = _lastSyncAt;
    if (attempt == null) return success;
    if (success == null || attempt.isAfter(success)) return attempt;
    return success;
  }

  SyncDiagnostics get syncDiagnostics => chaoxingClient.diagnostics;

  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => chaoxingClient.requestTimings;

  void setError(SyncError? next) {
    _error = next;
    syncStateNotifierOnly();
    _hooks.onSyncErrorUpdated?.call(next);
  }

  void clearError() {
    _error = null;
    syncStateNotifierOnly();
    _hooks.onSyncErrorUpdated?.call(null);
  }

  void _recordVerificationProbe(VerificationProbeStep step) {
    unawaited(
      _logRecorder.recordWarning(
        tag: 'verify9010',
        code: step.name,
        message: switch (step) {
          VerificationProbeStep.challengeSeen =>
            'A verification challenge was observed',
          VerificationProbeStep.browserResult =>
            'The verification browser returned',
          VerificationProbeStep.retryResult =>
            'The verification retry finished',
        },
      ),
    );
  }

  // --- Home catalog & preview projections ---
  List<Assignment> get visibleAssignments => AssignmentQuery.currentDisplay(
    _resolveCourseAssignments(),
    _clock(),
    coursework: _session.isAuthenticated
        ? (_hooks.readCourseworkState?.call() ??
              const LocalCourseworkState.empty())
        : const LocalCourseworkState.empty(),
  );

  List<Assignment> get homeDisplayAssignments => AssignmentQuery.currentDisplay(
    _hooks.readHomeCatalogAssignments?.call() ?? homeCatalogAssignments,
    _clock(),
    index: _hooks.readHomeDisplayIndex?.call() ?? homeDisplayIndex,
    coursework: _session.isAuthenticated
        ? (_hooks.readCourseworkState?.call() ??
              const LocalCourseworkState.empty())
        : const LocalCourseworkState.empty(),
  );

  List<Assignment> get homeCatalogAssignments {
    if (_homeCatalogCache != null) return _homeCatalogCache!;
    if (_homePreviewAssignments.isEmpty) {
      final sources = _resolveCourseAssignments();
      final preScoped =
          _hooks.isPreScopedCourseAssignments?.call(sources) ?? false;
      final next = preScoped
          ? sources
          : List<Assignment>.unmodifiable(AssignmentQuery.scope(sources, {}));
      _homeCatalogCache = next;
      return next;
    }
    final merged = _mergePreviewAssignments(
      [..._assignments, ..._hiddenAssignments],
      _homePreviewAssignments,
      hiddenCompletedIds: _hiddenAssignments
          .map((assignment) => assignment.id)
          .toSet(),
      includeCompleted: true,
    );
    final hiddenIds = _hiddenAssignments
        .map((assignment) => assignment.id)
        .toSet();
    final next = List<Assignment>.unmodifiable([
      for (final group in AssignmentGrouping.group(
        _catalogAssignmentsFrom(merged),
        hiddenIds: hiddenIds,
      ))
        if (!group.hidden) ...group.sources,
    ]);
    _homeCatalogCache = next;
    return next;
  }

  AssignmentDisplayIndex get homeDisplayIndex =>
      _homeDisplayIndex ??= AssignmentDisplayIndex.from(
        _hooks.readHomeCatalogAssignments?.call() ?? homeCatalogAssignments,
      );

  bool isHomeDeadlinePending(String assignmentId) =>
      _homePendingDeadlineIds.contains(assignmentId);

  bool isHomeAssignmentPreviewOnly(String assignmentId) {
    if (_homePreviewAssignments.isEmpty) return false;
    final previewIds = _previewIdsCache ??= {
      for (final a in _homePreviewAssignments) a.id,
    };
    if (!previewIds.contains(assignmentId)) return false;
    final persistedIds = _persistedIdsCache ??= {
      for (final a in _assignments) a.id,
    };
    return !persistedIds.contains(assignmentId);
  }

  void invalidateHomeDisplayIndex() {
    _homeCatalogCache = null;
    _homeDisplayIndex = null;
    _persistedIdsCache = null;
    _previewIdsCache = null;
    _hooks.onDerivedCachesInvalidated?.call();
  }

  List<Assignment> _resolveCourseAssignments() {
    if (_hooks.readCourseAssignments != null) {
      return _hooks.readCourseAssignments!();
    }
    return List<Assignment>.unmodifiable(_catalogAssignmentsFrom(_assignments));
  }

  bool _isCourseActive(String courseKey) =>
      _hooks.isCourseActive?.call(courseKey) ?? true;

  bool _followsCourse(String courseKey) =>
      _hooks.followsCourse?.call(courseKey) ??
      !(_hooks.readUnfollowedCourses?.call().contains(courseKey) ?? false);

  Assignment? _findVisibleAssignment(String assignmentId) {
    if (_hooks.findVisibleAssignment != null) {
      return _hooks.findVisibleAssignment!(assignmentId);
    }
    for (final a in _assignments) {
      if (a.id == assignmentId &&
          (a.courseKey == null || _isCourseActive(a.courseKey!))) {
        return a;
      }
    }
    return null;
  }

  List<Assignment> _catalogAssignmentsFrom(Iterable<Assignment> records) =>
      AssignmentQuery.scope(records.toList(), {})
          .where(
            (assignment) =>
                assignment.courseKey == null ||
                _isCourseActive(assignment.courseKey!),
          )
          .toList();

  void replaceAssignmentsForTest(List<Assignment> next) {
    _assignments
      ..clear()
      ..addAll(next);
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  void replaceHiddenAssignmentsForTest(List<Assignment> next) {
    _hiddenAssignments = List<Assignment>.of(next);
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  void replaceCoursesForTest(List<CourseRef> next) {
    _courses = List<CourseRef>.unmodifiable(
      next.map((course) => course.frozen()),
    );
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  void replaceLastSyncAtForTest(DateTime? at) {
    _lastSyncAt = at;
    syncStateNotifierOnly();
  }

  void clearAssignmentsOnRestoreFailure() {
    _assignments.clear();
    _hiddenAssignments = <Assignment>[];
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  // --- Account restore & reset lifecycle stages ---
  void resetAccountMemoryState() {
    clearHomePreview();
    _isChapterSyncing = false;
    _chapterSyncProgressText = null;
    _changes = const <AssignmentChange>[];
    _assignments.clear();
    _hiddenAssignments = <Assignment>[];
    _courses = const <CourseRef>[];
    _verificationRetry = null;
    _lastQuickRefreshDiscovery = null;
    _lastSyncSourceResults = const <SyncSourceResult>[];
    _lastSyncEvidence = const SyncEvidenceProbes.empty();
    returnCheckTracker.resetForAccountOrLogout();
    _lastSyncAt = null;
    _lastSyncAttemptAt = null;
    _serverBackoffUntil = null;
    _pendingVersionUpgradeRefresh = false;
    _assignSyncReport(const SyncReport());
    _error = null;
    _hooks.onSyncErrorUpdated?.call(null);
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  Future<void> reloadServerBackoffDuringRestore() async {
    _serverBackoffUntil = await syncMetadata.reloadServerBackoff();
    syncStateNotifierOnly();
  }

  /// Restores persisted sync report & timestamps and repairs stale reports when
  /// durable `sync_data_at` advanced past an interrupted report write (Ruling P3-3
  /// Fixture 3).
  Future<void> restoreSyncMetadataStage() async {
    final snapshot = await syncMetadata.loadSyncMetadata(_session.account);
    _lastSyncAttemptAt = snapshot.lastSyncAttemptAt;
    final dataAt = snapshot.rawSyncDataAt;
    final reportDamaged = snapshot.reportDamaged;
    if (reportDamaged) {
      _hooks.addRecoveryWarning?.call('同步记录恢复未完成：原同步报告损坏，已依据可验证的本机时间重建部分状态');
    }
    var reportNeedsRepair = reportDamaged;
    if (snapshot.report != null) {
      final rawPhase = snapshot.rawReportPhase;
      _assignSyncReport(snapshot.report!);
      final reportAttempt = _syncReport.attemptedAt;
      if (reportAttempt != null &&
          (_lastSyncAttemptAt == null ||
              reportAttempt.isAfter(_lastSyncAttemptAt!))) {
        _lastSyncAttemptAt = reportAttempt;
      }
      if (dataAt != null &&
          (_syncReport.lastDataSuccessAt == null ||
              dataAt.isAfter(_syncReport.lastDataSuccessAt!))) {
        final interruptedAfterDataSave =
            rawPhase == 'running' ||
            _syncReport.attemptedAt == null ||
            dataAt.isAfter(_syncReport.attemptedAt!);
        _assignSyncReport(
          _syncReport.copyWith(
            phase: interruptedAfterDataSave ? SyncPhase.partial : null,
            lastDataSuccessAt: dataAt.toLocal(),
            issues: interruptedAfterDataSave
                ? [
                    ..._syncReport.issues,
                    const SyncIssue(
                      SyncIssueKind.storage,
                      '上次同步已写入作业数据，但在保存最终同步报告前中断；请重新同步核对',
                      stage: 'persistence',
                    ),
                  ]
                : null,
          ),
        );
        reportNeedsRepair = true;
      }
    } else {
      DateTime? durableFullAt;
      try {
        durableFullAt = await courseworkRepository.lastSyncAt();
      } on Object catch (error) {
        _hooks.addRecoveryWarning?.call('完整同步时间暂时无法从作业仓库读取：$error');
      }
      _assignSyncReport(
        AssignmentSessionCoordinator.recoverMissingSyncReport(
          attemptedAt: _lastSyncAttemptAt,
          dataAt: dataAt,
          durableFullAt: durableFullAt,
          reportDamaged: reportDamaged,
        ),
      );
      reportNeedsRepair = _syncReport.phase != SyncPhase.idle;
    }
    syncStateNotifierOnly();
    if (reportNeedsRepair) {
      await persistSyncReport();
    }
  }

  Future<void> restoreCoursesStage() async {
    final loaded = await courseworkRepository.loadCourses(
      account: _session.account,
    );
    _courses = List<CourseRef>.unmodifiable(
      loaded.map((course) => course.frozen()),
    );
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
  }

  Future<void> restoreJournalStage({required bool updateDependents}) async {
    try {
      await reloadJournal(updateDependents: updateDependents);
      _hooks.setJournalRestoreFailed?.call(false);
    } on Object {
      _hooks.setJournalRestoreFailed?.call(true);
      rethrow;
    }
    _hadCacheBeforeLastSync =
        _assignments.isNotEmpty || _hiddenAssignments.isNotEmpty;
    syncStateNotifierOnly();
  }

  Future<void> restoreAssignmentChangesStage() async {
    _changes = List<AssignmentChange>.unmodifiable(
      await syncMetadata.loadAssignmentChanges(_session.account),
    );
    _hooks.onDerivedCachesInvalidated?.call();
    syncStateNotifierOnly();
  }

  void handleLoginStarting() {
    cancelSynchronization();
    returnCheckTracker.resetForAccountOrLogout();
    _error = null;
    _hooks.onSyncErrorUpdated?.call(null);
    syncStateNotifierOnly();
  }

  void handleLogoutImmediateReset() {
    cancelSynchronization();
    chaoxingClient.clearSession();
    clearHomePreview(notify: true);
    returnCheckTracker.resetForAccountOrLogout();
    _changes = const <AssignmentChange>[];
    _error = null;
    _hooks.onSyncErrorUpdated?.call(null);
    _hooks.onDerivedCachesInvalidated?.call();
    syncStateNotifierOnly();
  }

  bool get shouldSkipPostLoginProfileHydration =>
      chaoxingClient.syncReadWasRestricted ||
      _syncReport.phase == SyncPhase.cancelled ||
      _syncReport.issues.any(
        (issue) =>
            issue.kind == SyncIssueKind.verificationRequired ||
            issue.kind == SyncIssueKind.rateLimited ||
            issue.circuitOpen,
      );

  // --- Diagnostics & browser verification ---
  String exportSanitizedSyncDiagnostics() =>
      ChaoxingSyncDiagnosticsExporter.exportJson(
        appVersion: AppVersion.display,
        report: _syncReport,
        probes: SyncEvidenceProbes.fromJson({
          ...chaoxingClient.evidenceProbes.toJson(),
          for (final entry in _lastSyncEvidence.toJson().entries)
            if (entry.key != 'verify9010') entry.key: entry.value,
        }),
        phaseElapsedMs: chaoxingClient.diagnostics.phaseElapsedMs,
        requestTimings: chaoxingClient.requestTimings,
      );

  Future<bool> verifySessionInBrowser({bool courseInspection = false}) =>
      chaoxingClient.verifyInBrowser(courseInspection: courseInspection);

  // --- ReturnCheckTracker delegating commands ---
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() {
    final result = returnCheckTracker.consumeReturnCheckConfirmation();
    syncStateNotifierOnly();
    return result;
  }

  void beginAssignmentVisit(String id) {
    returnCheckTracker.beginAssignmentVisit(
      assignmentId: id,
      isAuthenticated: _session.isAuthenticated,
      epoch: _session.epoch,
      targetExists: _findVisibleAssignment(id) != null,
    );
    syncStateNotifierOnly();
  }

  void cancelAssignmentVisit(String id) {
    returnCheckTracker.cancelAssignmentVisit(id);
    syncStateNotifierOnly();
  }

  void markAssignmentVisitLeftApp() {
    returnCheckTracker.markAssignmentVisitLeftApp();
    syncStateNotifierOnly();
  }

  void dismissReturnCheck() {
    returnCheckTracker.dismissReturnCheck();
    _publish();
  }

  Future<void> checkReturnedAssignment() async {
    final claimed = returnCheckTracker.claimReadyVisit();
    if (claimed == null) return;
    final id = claimed.assignmentId;
    final generation = claimed.generation;
    if (generation == null ||
        !_session.isSessionStateCurrent(epoch: generation)) {
      return;
    }
    final target = _findVisibleAssignment(id);
    if (target == null ||
        (!target.isExam &&
            (target.courseId == null || target.clazzId == null))) {
      return;
    }
    returnCheckTracker.returnCheckMessage = target.isExam
        ? '正在核对刚才考试的作答状态…'
        : '正在核对刚才作业的提交状态…';
    _publish();
    var confirmed = false;
    await _runSyncOperation(() async {
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      final queuedTarget = _findVisibleAssignment(id);
      if (queuedTarget == null) return;
      final isAccountExam =
          queuedTarget.hasExamIdentity &&
          queuedTarget.reminderSourceKey == 'examAccount' &&
          queuedTarget.courseId == null &&
          queuedTarget.clazzId == null;
      final isMalformedFormalExam =
          queuedTarget.isExam &&
          !isAccountExam &&
          !queuedTarget.exam!.noticeOnly &&
          (queuedTarget.courseId == null || queuedTarget.clazzId == null);
      if (isMalformedFormalExam) return;
      if (chaoxingClient.needsSessionInitialization) {
        await _refreshChaoxingSession();
        if (!_session.isSessionStateCurrent(epoch: generation)) return;
      }
      chaoxingClient.previousAssignments = {
        for (final a in [..._assignments, ..._hiddenAssignments]) a.id: a,
      };
      late List<Assignment> incoming;
      if (queuedTarget.isExam) {
        Future<List<Assignment>> readExam() async {
          if (isAccountExam) {
            final single = await chaoxingClient.fetchReturnedAccountExam(
              queuedTarget,
            );
            return single == null ? const <Assignment>[] : [single];
          }
          return queuedTarget.courseId == null
              ? await chaoxingClient.fetchAssignments()
              : await chaoxingClient.fetchAssignmentsForCourse(
                  courseId: queuedTarget.courseId!,
                  clazzId: queuedTarget.clazzId!,
                );
        }

        try {
          incoming = await readExam();
        } on ChaoxingAuthenticationException {
          if (!_session.isSessionStateCurrent(epoch: generation)) return;
          await _refreshChaoxingSession();
          if (!_session.isSessionStateCurrent(epoch: generation)) return;
          incoming = await readExam();
        }
      } else {
        Assignment? single;
        try {
          single = await chaoxingClient.fetchReturnedWork(queuedTarget);
        } on ChaoxingAuthenticationException {
          if (!_session.isSessionStateCurrent(epoch: generation)) return;
          await _refreshChaoxingSession();
          if (!_session.isSessionStateCurrent(epoch: generation)) return;
          single = await chaoxingClient.fetchReturnedWork(queuedTarget);
        }
        incoming = single == null ? const <Assignment>[] : [single];
      }
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      final observed = incoming
          .where(
            (a) =>
                a.id == id ||
                (!isAccountExam &&
                    queuedTarget.courseTaskKey != null &&
                    a.courseTaskKey == queuedTarget.courseTaskKey),
          )
          .firstOrNull;
      final before = [..._assignments, ..._hiddenAssignments];
      final accepted = isAccountExam
          ? <Assignment>[if (observed != null && observed.id == id) observed]
          : incoming
                .where(
                  (a) =>
                      a.isExam ||
                      a.isSupportedClassroomTask ||
                      a.id != id ||
                      a.statusLabel != '提交状态未知',
                )
                .toList();
      final latestBefore =
          before.where((a) => a.id == id).firstOrNull ?? queuedTarget;
      if (isAccountExam && accepted.isEmpty) {
        returnCheckTracker.applyReturnObservation(
          latestBefore: latestBefore,
          observed: null,
          identityConflictCount: courseworkRepository.identityConflictCount,
          accountEpoch: _hooks.readAccountEpoch?.call() ?? _session.epoch,
        );
        confirmed = true;
        return;
      }
      await _hooks.markReminderMutationPending?.call();
      await courseworkRepository.mergeAndSave(
        accepted,
        completeSync: false,
        canCommit: () async =>
            _session.isSessionStateCurrent(epoch: generation),
      );
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      final currentAccount = _session.account;
      if (currentAccount != null && accepted.isNotEmpty) {
        final observedKeys = <String>{
          for (final item in accepted) ...<String>[
            ...AssignmentPersonalStateCoordinator.pinAliases(item),
            item.id,
          ],
        };
        await _hooks.acknowledgeObservedPinKeys?.call(
          currentAccount,
          observedKeys,
          canCommit: () async =>
              _session.isSessionStateCurrent(epoch: generation),
        );
      }
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      await reloadJournal();
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      final reloadedAfter = [
        ..._assignments,
        ..._hiddenAssignments,
      ].where((a) => a.id == id).firstOrNull;
      final persistedObserved = isAccountExam && observed != null
          ? (reloadedAfter != null &&
                    reloadedAfter.id == observed.id &&
                    reloadedAfter.status == observed.status &&
                    reloadedAfter.availability == observed.availability &&
                    reloadedAfter.lastSyncedAt.isAtSameMomentAs(
                      observed.lastSyncedAt,
                    )
                ? reloadedAfter
                : null)
          : observed;
      await _recordChanges(
        before,
        isAccountExam && persistedObserved == null ? const [] : accepted,
      );
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      returnCheckTracker.applyReturnObservation(
        latestBefore: latestBefore,
        observed: persistedObserved,
        identityConflictCount: courseworkRepository.identityConflictCount,
        accountEpoch: _hooks.readAccountEpoch?.call() ?? _session.epoch,
      );
      confirmed = true;
    });
    if (!_session.isSessionStateCurrent(epoch: generation)) return;
    if (!confirmed) {
      returnCheckTracker.returnCheckMessage = '本次未能确认提交状态，已保留原记录和提醒；请稍后重试。';
    }
    _publish();
  }

  // --- Chapter progress sync (Ruling P3-2 independent chapterOperation) ---
  Future<bool> syncCourseChapters({String? courseKey}) async {
    final account = _session.account;
    final epoch = _session.epoch;
    if (account == null || !_session.isAuthenticated) return false;
    var succeeded = false;
    await _runSyncOperation(() async {
      if (!_session.isSessionStateCurrent(
        epoch: epoch,
        account: account,
        checkAccount: true,
      )) {
        return;
      }
      _syncCancelled = false;
      final chapterOperation = ++_syncOperation;
      bool chapterCancelled() =>
          _syncCancelled || chapterOperation != _syncOperation;
      _isChapterSyncing = true;
      _chapterSyncProgressText = '正在准备读取章节进度…';
      _publish();
      try {
        final targets = <ChaoxingCourseRef>[];
        final clientByKey = {
          for (final c in chaoxingClient.courses)
            '${c.courseId}:${c.clazzId}': c,
        };
        if (courseKey != null) {
          final match =
              clientByKey[courseKey] ??
              _courses
                  .where((c) => c.key == courseKey)
                  .map(
                    (c) => ChaoxingCourseRef(
                      courseId: c.courseId,
                      clazzId: c.clazzId,
                      courseName: c.name,
                      teacherNames: c.teacherNames,
                      folderName: c.folderName,
                      clazzName: c.clazzName,
                      courseStartAt: c.courseStartAt,
                      courseEndAt: c.courseEndAt,
                    ),
                  )
                  .firstOrNull;
          if (match != null) targets.add(match);
        } else {
          final followed = _courses
              .where((c) => _followsCourse(c.key))
              .toList(growable: false);
          for (final c in followed) {
            targets.add(
              clientByKey[c.key] ??
                  ChaoxingCourseRef(
                    courseId: c.courseId,
                    clazzId: c.clazzId,
                    courseName: c.name,
                    teacherNames: c.teacherNames,
                    folderName: c.folderName,
                    clazzName: c.clazzName,
                    courseStartAt: c.courseStartAt,
                    courseEndAt: c.courseEndAt,
                  ),
            );
          }
        }
        if (targets.isEmpty) {
          setError(
            SyncChapterTargetNotFoundError(hasCourseKey: courseKey != null),
          );
          return;
        }
        if (chaoxingClient.needsSessionInitialization) {
          await _refreshChaoxingSession(syncOperation: chapterOperation);
        }
        var updatedCount = 0;
        String? firstIssue;
        var currentCatalog =
            _hooks.readCourseChapters?.call() ?? CourseChapterCatalog();
        for (var i = 0; i < targets.length; i++) {
          if (!_session.isSessionStateCurrent(
            epoch: epoch,
            account: account,
            checkAccount: true,
            syncOperation: chapterOperation,
          )) {
            break;
          }
          final target = targets[i];
          _chapterSyncProgressText =
              '正在读取 ${target.courseName}（${i + 1}/${targets.length}）';
          _publish();
          try {
            CourseChapterSnapshot snapshot;
            try {
              snapshot = await chaoxingClient.fetchCourseChapters(target);
            } on ChaoxingAuthenticationException {
              if (!_session.isSessionStateCurrent(
                epoch: epoch,
                syncOperation: chapterOperation,
              )) {
                break;
              }
              await _refreshChaoxingSession(syncOperation: chapterOperation);
              if (!_session.isSessionStateCurrent(
                epoch: epoch,
                syncOperation: chapterOperation,
              )) {
                break;
              }
              snapshot = await chaoxingClient.fetchCourseChapters(target);
            }
            if (chapterCancelled() ||
                _session.epoch != epoch ||
                account != _session.account ||
                isDisposed) {
              break;
            }
            currentCatalog =
                (_hooks.readCourseChapters?.call() ?? currentCatalog)
                    .upsertCourse(snapshot);
            await personalStateRepository.saveCourseChapters(
              currentCatalog,
              account,
            );
            if (_session.epoch != epoch || isDisposed) break;
            _hooks.writeCourseChapters?.call(currentCatalog);
            updatedCount++;
            _publish();
          } on StaleSessionWriteException {
            break;
          } on SyncReadException catch (e) {
            if (e.issue.kind == SyncIssueKind.cancelled) {
              setError(const SyncChapterCancelledError());
              break;
            }
            firstIssue ??= e.issue.message;
          } on Object catch (e) {
            firstIssue ??= '${target.courseName} 章节进度读取失败：$e';
          }
        }
        succeeded =
            updatedCount > 0 && firstIssue == null && !chapterCancelled();
        if (chapterCancelled()) {
          setError(SyncChapterCancelledError(updatedCount: updatedCount));
        } else if (firstIssue != null) {
          setError(
            SyncChapterPartialOrFailedError(
              updatedCount > 0
                  ? '已更新 $updatedCount 门课章节进度；$firstIssue'
                  : firstIssue,
            ),
          );
        }
      } finally {
        _isChapterSyncing = false;
        _chapterSyncProgressText = null;
        syncStateNotifierOnly();
      }
    });
    return succeeded;
  }

  // --- Main sync entrypoints & cancellation ---
  void cancelSynchronization() {
    _syncCancelled = true;
    _syncOperation++;
    if (_syncInFlight case final active?) {
      _syncRequests[active]?.cancelled = true;
    }
    _syncInFlight = null;
    chaoxingClient.cancelActiveRequests();
    clearHomePreview(notify: true);
  }

  void cancelForDispose() {
    _syncCancelled = true;
    _syncOperation++;
    chaoxingClient.cancelActiveRequests();
    clearHomePreview();
  }

  Future<void> syncAssignments() => syncAssignmentsForTrigger(
    BackgroundSyncTrigger.manual,
    preferIncrementalDetails: true,
  );

  Future<void> syncDeepCheck() =>
      syncAssignmentsForTrigger(BackgroundSyncTrigger.manual);

  Future<void> refreshSingleCourse(String courseKey) =>
      syncAssignmentsForTrigger(
        BackgroundSyncTrigger.manual,
        preferIncrementalDetails: true,
        scope: AssignmentSyncScope.targeted,
        targetedCourseKeys: {courseKey},
      );

  Future<void> syncAllTerms() => syncAssignmentsForTrigger(
    BackgroundSyncTrigger.manual,
    scope: AssignmentSyncScope.all,
  );

  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      syncAssignmentsForTrigger(
        BackgroundSyncTrigger.manual,
        scope: AssignmentSyncScope.targeted,
        targetedCourseKeys: courseKeys,
      );

  Future<void> retryLastSyncAfterVerification() {
    final retry = _verificationRetry;
    if (retry == null ||
        retry.generation != _session.epoch ||
        !identical(retry.report, _syncReport)) {
      return syncAssignments();
    }
    return syncAssignmentsForTrigger(
      retry.trigger,
      skipTaskEngineProbe: retry.request.skipTaskEngineProbe,
      preferIncrementalDetails: retry.preferIncrementalDetails,
      scope: retry.request.scope,
      targetedCourseKeys: retry.request.targetedCourseKeys,
      verificationResume: true,
      initialAllTerms: retry.request.initialAllTerms,
    );
  }

  Future<void> refreshAssignments() => _runSyncOperation(reloadJournal);

  Future<void> syncAssignmentsForTrigger(
    BackgroundSyncTrigger trigger, {
    bool skipTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    AssignmentSyncScope? scope,
    Set<String>? targetedCourseKeys,
    SyncTimingRecorder? loginTiming,
    bool verificationResume = false,
    bool initialAllTerms = false,
    bool bypassDaytimeWindow = false,
    DateTime? attemptAt,
  }) async {
    await _syncForTrigger(
      trigger,
      skipTaskEngineProbe: skipTaskEngineProbe,
      preferIncrementalDetails: preferIncrementalDetails,
      scope: scope,
      targetedCourseKeys: targetedCourseKeys,
      loginTiming: loginTiming,
      verificationResume: verificationResume,
      initialAllTerms: initialAllTerms,
      bypassDaytimeWindow: bypassDaytimeWindow,
      attemptAt: attemptAt,
    );
  }

  void _ensureSyncActive(int operation) {
    if (isDisposed || _syncCancelled || operation != _syncOperation) {
      throw const SyncCancelledException();
    }
  }

  Future<String?> _syncForTrigger(
    BackgroundSyncTrigger trigger, {
    bool skipTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    AssignmentSyncScope? scope,
    Set<String>? targetedCourseKeys,
    SyncTimingRecorder? loginTiming,
    bool verificationResume = false,
    bool initialAllTerms = false,
    bool bypassDaytimeWindow = false,
    DateTime? attemptAt,
  }) {
    if (!_session.isAuthenticated || isDisposed) return Future.value();
    final request = _SyncRequest(
      manual: trigger == BackgroundSyncTrigger.manual,
      forceDetailRevalidation:
          trigger == BackgroundSyncTrigger.manual && !preferIncrementalDetails,
      scope: trigger == BackgroundSyncTrigger.daytime
          ? AssignmentSyncScope.current
          : scope ?? AssignmentSyncScope.current,
      targetedCourseKeys: Set<String>.unmodifiable(
        targetedCourseKeys ?? const <String>{},
      ),
      skipTaskEngineProbe: skipTaskEngineProbe,
      verificationResume: verificationResume,
      initialAllTerms: initialAllTerms,
      bypassDaytimeWindow: bypassDaytimeWindow,
      attemptAt: attemptAt,
    );
    final existing = _syncInFlight;
    if (existing != null) {
      final activeRequest = _syncRequests[existing]!;
      if ((!request.manual && !verificationResume) ||
          (activeRequest.canServe(request) && activeRequest.manual)) {
        return existing;
      }
      final generation = _session.epoch;
      Future<String?> refreshAfterExisting() async {
        try {
          await existing;
        } on Object {
          // The earlier request's caller receives its own failure.
        }
        if (isDisposed ||
            activeRequest.cancelled ||
            _syncCancelled ||
            generation != _session.epoch) {
          return null;
        }
        return _syncForTrigger(
          trigger,
          skipTaskEngineProbe: request.skipTaskEngineProbe,
          preferIncrementalDetails: preferIncrementalDetails,
          scope: request.scope,
          targetedCourseKeys: request.targetedCourseKeys,
          loginTiming: loginTiming,
          verificationResume: verificationResume,
          initialAllTerms: request.initialAllTerms,
          bypassDaytimeWindow: request.bypassDaytimeWindow,
          attemptAt: request.attemptAt,
        );
      }

      return refreshAfterExisting();
    }
    late final Future<String?> currentFuture;
    final timing =
        loginTiming ??
        SyncTimingRecorder(switch (trigger) {
          BackgroundSyncTrigger.daytime => SyncTimingMode.daytimeBg,
          BackgroundSyncTrigger.notificationSignal =>
            SyncTimingMode.notificationBg,
          BackgroundSyncTrigger.foregroundDue => SyncTimingMode.foregroundDue,
          BackgroundSyncTrigger.manual => switch (request.scope) {
            AssignmentSyncScope.all => SyncTimingMode.allTermsManual,
            AssignmentSyncScope.targeted => SyncTimingMode.targetedManual,
            AssignmentSyncScope.current =>
              preferIncrementalDetails
                  ? SyncTimingMode.quickManual
                  : SyncTimingMode.deepManual,
          },
        });
    currentFuture = timing
        .run(
          () => _performCoordinatedSync(
            trigger,
            request: request,
            preferIncrementalDetails: preferIncrementalDetails,
          ),
        )
        .whenComplete(() {
          if (identical(_syncInFlight, currentFuture)) {
            _syncInFlight = null;
          }
        });
    _syncRequests[currentFuture] = request;
    _syncInFlight = currentFuture;
    return currentFuture;
  }

  Future<String?> _performCoordinatedSync(
    BackgroundSyncTrigger trigger, {
    required _SyncRequest request,
    required bool preferIncrementalDetails,
  }) async {
    final operation = ++_syncOperation;
    final generation = _session.epoch;
    _syncCancelled = false;
    _syncSkipReason = null;
    _syncSkipReasonOperation = null;
    _syncSkipReasonGeneration = null;
    final account = _session.account;
    final accountHash = _session.accountHash;
    final sessionEpoch = _session.nativeSessionEpoch;
    final session = _session.captureSnapshot(syncOperation: operation);
    String? leaseRequest;
    DateTime? leaseRequestedAt;
    SyncLeaseResult? lease;
    if (_session.nativeReminderAvailable && accountHash != null) {
      leaseRequestedAt = _clock();
      final prefix =
          nativeLeaseOwner ??
          accountHash.substring(0, min(8, accountHash.length));
      leaseRequest =
          '$prefix-${leaseRequestedAt.microsecondsSinceEpoch}-'
          '${Random().nextInt(1 << 31)}';
      final acquiredLease = await SyncTimingRecorder.measure(
        SyncTimingStage.leaseWait,
        () => backgroundReminderGateway.acquireSyncLease(
          accountHash: accountHash,
          requestId: leaseRequest!,
          requestedAt: leaseRequestedAt!,
        ),
      );
      lease = acquiredLease;
      if (!acquiredLease.acquired) {
        if (_session.isSessionStateCurrent(
          epoch: generation,
          account: account,
          checkAccount: true,
          expectedAuthenticated: null,
          syncOperation: operation,
        )) {
          _hooks.setBackgroundWarning?.call(
            '另一轮作业检查仍在进行，本次已合并等待',
            addToServiceBucket: false,
          );
          _publish();
        }
        return null;
      }
    }
    try {
      if (!_session.isSessionStateCurrent(
        epoch: generation,
        expectedAuthenticated: null,
        syncOperation: operation,
      )) {
        return null;
      }
      if (trigger != BackgroundSyncTrigger.manual &&
          lease != null &&
          lease.waited &&
          leaseRequestedAt != null &&
          (lease.lastAttemptAt?.isAfter(leaseRequestedAt) ?? false)) {
        if (lease.lastFullSuccessAt?.isAfter(leaseRequestedAt) ?? false) {
          await _runSyncOperation(() async {
            if (!await _session.scopedWriteGateFor(session)()) return;
            if (!await _reloadPersistedSyncReport(session)) return;
            if (!_session.isSessionCurrent(session)) return;
            await reloadJournal();
            if (_session.isSessionCurrent(session)) {
              _pendingVersionUpgradeRefresh = false;
              await markCurrentAppVersionLaunched();
            }
          });
          return null;
        }
        setError(const SyncPeerCheckFailedCoalescedError());
        _publish();
        return null;
      }
      if (trigger != BackgroundSyncTrigger.manual &&
          !request.verificationResume &&
          !request.bypassDaytimeWindow &&
          !DaytimeCheckPolicy.isInWindow(_clock())) {
        return BackgroundCheckResult.outsideWindowSkipReason;
      }
      final publication = _hooks.readRepublishInFlight?.call();
      if (publication != null && !await publication) {
        if (_session.isSessionCurrent(session)) {
          setError(const SyncCloudPublicationPendingError());
          _publish();
        }
        return null;
      }
      await _runSyncOperation(() async {
        if (!_session.isSessionStateCurrent(
          epoch: generation,
          syncOperation: operation,
        )) {
          return;
        }
        if (_session.nativeReminderAvailable &&
            accountHash != null &&
            !await backgroundReminderGateway.isSessionCurrent(
              accountHash,
              sessionEpoch,
            )) {
          return;
        }
        if (!_session.isSessionStateCurrent(
          epoch: generation,
          syncOperation: operation,
        )) {
          return;
        }
        try {
          await _syncAssignmentsBody(
            trigger,
            operation: operation,
            request: request,
            preferIncrementalDetails: preferIncrementalDetails,
          );
        } on Object catch (error, stack) {
          if (error is! SyncCancelledException &&
              error is! StaleSessionWriteException) {
            _warningLogger?.call(
              'sync',
              error is SyncReadException
                  ? error.issue.kind.name
                  : 'sync_failed',
              'Assignment sync failed',
              stack,
            );
          }
          rethrow;
        }
        if (_syncReport.phase == SyncPhase.partial &&
            _session.isSessionStateCurrent(
              epoch: generation,
              syncOperation: operation,
            )) {
          _warningLogger?.call(
            'sync',
            'sync_partial',
            'Assignment sync finished with warnings',
            null,
          );
        }
      }, automaticSync: trigger != BackgroundSyncTrigger.manual);
      if (_session.isSessionCurrent(session) &&
          SyncTimingRecorder.current?.reportStarted == true) {
        final blockedByAuthOrVerify = _syncReport.issues.any(
          (issue) =>
              issue.kind == SyncIssueKind.authExpired ||
              issue.kind == SyncIssueKind.verificationRequired,
        );
        if (_syncReport.phase != SyncPhase.cancelled &&
            !blockedByAuthOrVerify) {
          _pendingVersionUpgradeRefresh = false;
          syncStateNotifierOnly();
          await markCurrentAppVersionLaunched();
        }
        _verificationRetry =
            _syncReport.issues.any(
              (issue) => issue.kind == SyncIssueKind.verificationRequired,
            )
            ? (
                generation: generation,
                report: _syncReport,
                trigger: trigger,
                request: request,
                preferIncrementalDetails: preferIncrementalDetails,
              )
            : null;
      }
      if (_syncSkipReasonOperation == operation &&
          _syncSkipReasonGeneration == generation) {
        return _syncSkipReason;
      }
      return null;
    } finally {
      if (accountHash != null &&
          leaseRequest != null &&
          lease != null &&
          lease.acquired) {
        try {
          await backgroundReminderGateway.releaseSyncLease(
            accountHash: accountHash,
            requestId: leaseRequest,
          );
        } on Object catch (error, stack) {
          _warningLogger?.call(
            'sync',
            'lease_release',
            'Sync lease release was not confirmed',
            stack,
          );
          if (_session.isSessionStateCurrent(
            epoch: generation,
            account: account,
            checkAccount: true,
            expectedAuthenticated: null,
          )) {
            _hooks.setBackgroundWarning?.call(
              '同步租约释放未确认：$error',
              addToServiceBucket: true,
            );
            _publish();
          }
        }
      }
    }
  }

  Future<void> reloadJournal({
    bool updateDependents = true,
    bool completeSync = false,
    bool detectNewAssignments = false,
    bool syncCompleted = false,
    bool allowSourceBaselineUpdate = true,
    String? syncFailure,
    DateTime? completedAt,
  }) async {
    final generation = _session.epoch;
    final timing = SyncTimingRecorder.current;
    final readStarted = timing?.elapsedMs;
    final journal = await courseworkRepository.loadJournal();
    if (generation != _session.epoch || isDisposed) return;
    _assignments
      ..clear()
      ..addAll(journal);
    _hiddenAssignments = await courseworkRepository.loadHiddenAssignments();
    if (generation != _session.epoch || isDisposed) return;
    _hooks.setJournalRestoreFailed?.call(false);
    invalidateHomeDisplayIndex();
    await _hooks.reconcileCourseworkState?.call();
    if (generation != _session.epoch || isDisposed) return;
    final durableSyncAt = await courseworkRepository.lastSyncAt();
    if (generation != _session.epoch || isDisposed) return;
    _lastSyncAt = durableSyncAt;
    var reportReconciled = false;
    if (durableSyncAt != null) {
      final fullTimestampMissingOrStale =
          _syncReport.lastFullSuccessAt == null ||
          durableSyncAt.isAfter(_syncReport.lastFullSuccessAt!);
      final dataTimestampMissingOrStale =
          _syncReport.lastDataSuccessAt == null ||
          durableSyncAt.isAfter(_syncReport.lastDataSuccessAt!);
      final interruptedAfterFullSave =
          !syncCompleted &&
          fullTimestampMissingOrStale &&
          (_syncReport.attemptedAt == null ||
              durableSyncAt.isAfter(_syncReport.attemptedAt!));
      final reportMissingForDurableData = _syncReport.phase == SyncPhase.idle;
      if (fullTimestampMissingOrStale ||
          dataTimestampMissingOrStale ||
          interruptedAfterFullSave ||
          reportMissingForDurableData) {
        _assignSyncReport(
          _syncReport.copyWith(
            phase: interruptedAfterFullSave || reportMissingForDurableData
                ? SyncPhase.partial
                : null,
            lastDataSuccessAt: dataTimestampMissingOrStale
                ? durableSyncAt
                : null,
            lastFullSuccessAt: fullTimestampMissingOrStale
                ? durableSyncAt
                : null,
            issues: interruptedAfterFullSave
                ? [
                    ..._syncReport.issues,
                    const SyncIssue(
                      SyncIssueKind.storage,
                      '本机作业数据已完成保存，但最终同步报告中断；已从数据仓库恢复时间记录',
                      stage: 'persistence',
                    ),
                  ]
                : reportMissingForDurableData
                ? [
                    ..._syncReport.issues,
                    const SyncIssue(
                      SyncIssueKind.storage,
                      '本机作业数据存在，但同步结果报告缺失或损坏；已从数据仓库恢复时间记录',
                      stage: 'persistence',
                    ),
                  ]
                : null,
          ),
        );
        reportReconciled = true;
      }
    }
    syncStateNotifierOnly();
    if (reportReconciled) {
      try {
        await persistSyncReport();
      } on StaleSessionWriteException {
        return;
      } on Object catch (error) {
        _hooks.addRecoveryWarning?.call('已从作业仓库恢复同步时间，但同步报告未能重新保存：$error');
      }
    }
    if (generation != _session.epoch || isDisposed) return;
    if (readStarted != null) {
      timing!.recordStage(
        SyncTimingStage.reloadJournal,
        timing.elapsedMs - readStarted,
      );
    }
    if (!updateDependents) return;
    await _hooks.afterAssignmentsChanged?.call(
      completeSync: completeSync,
      detectNewAssignments: detectNewAssignments,
      syncCompleted: syncCompleted,
      allowSourceBaselineUpdate: allowSourceBaselineUpdate,
      syncFailure: syncFailure,
      completedAt: completedAt,
    );
  }

  // --- Cross-engine external sync reconciliation (P3 §2.3 all 6 branches) ---
  Future<bool> reconcileExternalSyncState() async {
    final session = _session.captureSnapshot();
    final account = session.account;
    // Branch 1: pre-read busy / unauthenticated / disposed guard.
    if (!_session.isAuthenticated ||
        account == null ||
        isSyncing ||
        _autoSyncRunning ||
        isDisposed) {
      return false;
    }
    final external = await syncMetadata.loadExternalSyncTimestamps(
      account,
      isSessionActive: () => _session.isSessionCurrent(session) && !isSyncing,
    );
    // Branch 2: post-reload session invalidated or entered sync busy state.
    if (!_session.isSessionCurrent(session) || isSyncing) {
      return false;
    }
    // Branch 3 & 4: switch/cloud checkpoint present or durable owner mismatch.
    if (external.switchCheckpointPresent || !external.ownerMatches) {
      return false;
    }
    // Branch 5: neither durable attempt nor durable data timestamp advanced.
    final durableAttempt = external.syncAttemptAt;
    final durableData = external.syncDataAt;
    final attemptAdvanced =
        durableAttempt != null &&
        (_lastSyncAttemptAt == null ||
            durableAttempt.isAfter(_lastSyncAttemptAt!));
    final dataAdvanced =
        durableData != null &&
        (_syncReport.lastDataSuccessAt == null ||
            durableData.isAfter(_syncReport.lastDataSuccessAt!));
    if (!attemptAdvanced && !dataAdvanced) return false;

    var reconciled = false;
    // Branch 6: in-queue re-verification before/after report & coursework reads.
    await _runSyncOperation(() async {
      if (!await _reloadPersistedSyncReport(session)) return;
      if (!_session.isSessionCurrent(session)) return;
      final courseworkState = await personalStateRepository.loadCourseworkState(
        account,
      );
      if (!_session.isSessionCurrent(session)) return;
      _hooks.writeCourseworkState?.call(courseworkState);
      await reloadJournal();
      reconciled = _session.isSessionCurrent(session);
    });
    return reconciled;
  }

  Future<bool> _reloadPersistedSyncReport(SessionSnapshot session) async {
    final account = session.account;
    if (account == null || !_session.isSessionCurrent(session)) return false;
    final reloaded = await syncMetadata.reloadPersistedSyncReport(
      account,
      isSessionCurrent: () => _session.isSessionCurrent(session),
    );
    if (reloaded == null || !_session.isSessionCurrent(session)) return false;
    final nextAttempt = reloaded.syncAttemptAt;
    if (nextAttempt != null &&
        (_lastSyncAttemptAt == null ||
            nextAttempt.isAfter(_lastSyncAttemptAt!))) {
      _lastSyncAttemptAt = nextAttempt;
    }
    _serverBackoffUntil = reloaded.serverBackoffUntil;
    if (reloaded.report != null) {
      _assignSyncReport(reloaded.report!);
    }
    syncStateNotifierOnly();
    return true;
  }

  Future<void> syncLaunchVersionMarker() async {
    if (!_session.isAuthenticated || isDisposed) {
      _pendingVersionUpgradeRefresh = false;
      syncStateNotifierOnly();
      return;
    }
    try {
      final state = await deviceSettings.loadLaunchVersionState();
      final stored = state.versionCode;
      if (stored != null && stored < _appVersionCode) {
        _pendingVersionUpgradeRefresh = true;
      } else if (stored == null) {
        final hasPriorData =
            state.hasPersistedSyncReport ||
            _assignments.isNotEmpty ||
            lastSyncAt != null;
        if (hasPriorData) {
          _pendingVersionUpgradeRefresh = true;
        } else {
          _pendingVersionUpgradeRefresh = false;
          await deviceSettings.saveLastLaunchedVersionCode(_appVersionCode);
        }
      } else {
        _pendingVersionUpgradeRefresh = false;
      }
      syncStateNotifierOnly();
    } on Object catch (error) {
      debugPrint(
        '[AssignmentStore] syncLaunchVersionMarker: ${error.runtimeType}',
      );
    }
  }

  Future<void> markCurrentAppVersionLaunched() async {
    try {
      await deviceSettings.saveLastLaunchedVersionCode(_appVersionCode);
    } on Object catch (error) {
      debugPrint(
        '[AssignmentStore] markCurrentAppVersionLaunched: ${error.runtimeType}',
      );
    }
  }

  // --- Foreground due auto-sync & headless background automatic check ---
  Future<bool> runDueAutoSync({DateTime? now}) async {
    if (!_session.isAuthenticated ||
        isSyncing ||
        _autoSyncRunning ||
        isDisposed) {
      return false;
    }
    await (_hooks.invokeReconcileExternalSyncState != null
        ? _hooks.invokeReconcileExternalSyncState!()
        : reconcileExternalSyncState());
    if (!_session.isAuthenticated ||
        isSyncing ||
        _autoSyncRunning ||
        isDisposed) {
      return false;
    }
    if (await (_hooks.checkActiveScopeFence?.call() ??
        Future<bool>.value(false))) {
      return false;
    }
    final session = _session.captureSnapshot();
    final currentNow = now ?? _clock();
    if (_serverBackoffUntil?.isAfter(currentNow) ?? false) {
      return false;
    }

    final blockedByAuthOrVerify = _syncReport.issues.any(
      (i) =>
          i.kind == SyncIssueKind.authExpired ||
          i.kind == SyncIssueKind.verificationRequired,
    );

    final versionUpgradeTrigger =
        _pendingVersionUpgradeRefresh && !blockedByAuthOrVerify;

    final hasCache =
        _assignments.isNotEmpty ||
        _courses.isNotEmpty ||
        lastSyncAt != null ||
        _syncReport.lastDataSuccessAt != null;
    final pureNetworkFailure =
        _syncReport.phase == SyncPhase.failed &&
        hasCache &&
        _syncReport.issues.isNotEmpty &&
        _syncReport.issues.every(
          (i) =>
              i.kind == SyncIssueKind.network &&
              i.message != SyncReport.interruptedSyncMessage,
        );
    final lastAttempt = latestAttemptAt;
    final pureNetworkRetryDue =
        pureNetworkFailure &&
        (lastAttempt == null ||
            (!currentNow.difference(lastAttempt).isNegative &&
                currentNow.difference(lastAttempt) >= networkRetryCooldown));

    final bgSettings = _readBackgroundSettings();
    final scheduleDue =
        bgSettings.enabled &&
        DaytimeCheckPolicy.isDue(
          localNow: currentNow,
          lastAttemptAt: latestAttemptAt,
          intervalMinutes: bgSettings.intervalMinutes,
        );

    if (!versionUpgradeTrigger && !pureNetworkRetryDue && !scheduleDue) {
      return false;
    }

    _autoSyncRunning = true;
    syncStateNotifierOnly();
    try {
      final skipReason = await _syncForTrigger(
        BackgroundSyncTrigger.foregroundDue,
        bypassDaytimeWindow: versionUpgradeTrigger || pureNetworkRetryDue,
        attemptAt: currentNow,
      );
      if (!_session.isSessionCurrent(session)) return false;
      await _hooks.reconcileBackgroundControls?.call(now: currentNow);
      return skipReason == null && _error == null;
    } finally {
      _autoSyncRunning = false;
      syncStateNotifierOnly();
    }
  }

  Future<BackgroundCheckResult> runBackgroundAutomaticCheckAndRecord(
    BackgroundSyncTrigger trigger,
  ) async {
    final result = await _runBackgroundAutomaticCheck(trigger);
    await _hooks.recordBackgroundCheckObservation?.call(trigger, result);
    return result;
  }

  Future<BackgroundCheckResult> _runBackgroundAutomaticCheck(
    BackgroundSyncTrigger trigger,
  ) async {
    _remoteReadInvoked = false;
    final now = _clock();
    if (!_session.isAuthenticated) {
      return const BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: null,
        message: '未登录',
      );
    }
    if (await (_hooks.checkActiveScopeFence?.call() ??
        Future<bool>.value(false))) {
      return const BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: null,
        skipReason: BackgroundCheckResult.checkpointRecoveryFenceSkipReason,
        message: '账号本机记录待恢复，已暂缓后台检查',
        remoteReadInvoked: false,
      );
    }
    final bgSettings = _readBackgroundSettings();
    if (trigger == BackgroundSyncTrigger.daytime &&
        (_serverBackoffUntil?.isAfter(now) ?? false)) {
      return BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: nextBackgroundTarget(now),
        message: '后台检查暂缓，仍可手动刷新',
      );
    }
    if (trigger == BackgroundSyncTrigger.daytime && !bgSettings.enabled) {
      return const BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: null,
        message: '白天后台检查已关闭',
      );
    }
    if (trigger == BackgroundSyncTrigger.notificationSignal &&
        !bgSettings.notificationListenerEnabled) {
      return const BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: null,
        message: '通知监听已关闭',
      );
    }
    if (!DaytimeCheckPolicy.isInWindow(now)) {
      return BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: trigger == BackgroundSyncTrigger.notificationSignal
            ? nextNotificationWindowTarget(now)
            : nextBackgroundTarget(now),
        message: '当前不在白天检查窗口',
        skipReason: BackgroundCheckResult.outsideWindowSkipReason,
        remoteReadInvoked: _remoteReadInvoked,
      );
    }
    if (trigger == BackgroundSyncTrigger.daytime &&
        !DaytimeCheckPolicy.isDue(
          localNow: now,
          lastAttemptAt: latestAttemptAt,
          intervalMinutes: bgSettings.intervalMinutes,
        )) {
      return BackgroundCheckResult(
        success: true,
        skipped: true,
        nextTargetAt: nextBackgroundTarget(now),
        message: '合并到已有检查节奏',
      );
    }
    final syncSkipReason = await _syncForTrigger(
      trigger,
      scope: AssignmentSyncScope.current,
    );
    if (syncSkipReason == BackgroundCheckResult.outsideWindowSkipReason) {
      return BackgroundCheckResult(
        success: false,
        skipped: true,
        nextTargetAt: trigger == BackgroundSyncTrigger.notificationSignal
            ? nextNotificationWindowTarget(_clock())
            : nextBackgroundTarget(_clock()),
        message: '当前不在白天检查窗口',
        skipReason: BackgroundCheckResult.outsideWindowSkipReason,
        remoteReadInvoked: _remoteReadInvoked,
      );
    }
    final currentErrorMessage = errorMessage;
    final success =
        currentErrorMessage == null ||
        _syncReport.phase == SyncPhase.success ||
        _syncReport.phase == SyncPhase.partial;
    return BackgroundCheckResult(
      success: success && !isSyncing,
      skipped: false,
      nextTargetAt: trigger == BackgroundSyncTrigger.notificationSignal
          ? nextNotificationWindowTarget(_clock())
          : nextBackgroundTarget(_clock()),
      message: currentErrorMessage,
      remoteReadInvoked: _remoteReadInvoked,
    );
  }

  DateTime? nextBackgroundTarget(DateTime now) {
    final bgSettings = _readBackgroundSettings();
    if (!bgSettings.enabled) return null;
    var target = DaytimeCheckPolicy.nextTarget(
      localNow: now,
      lastAttemptAt: latestAttemptAt,
      intervalMinutes: bgSettings.intervalMinutes,
    );
    final backoff = _serverBackoffUntil;
    if (backoff != null && backoff.isAfter(target)) {
      target = backoff;
    }
    return DaytimeCheckPolicy.isInWindow(target)
        ? target
        : DaytimeCheckPolicy.nextWindowStart(target);
  }

  DateTime? nextNotificationWindowTarget(DateTime now) {
    final bgSettings = _readBackgroundSettings();
    if (!bgSettings.notificationListenerEnabled) return null;
    var target = DaytimeCheckPolicy.isInWindow(now)
        ? now
        : DaytimeCheckPolicy.nextWindowStart(now);
    final backoff = _serverBackoffUntil;
    if (backoff != null && backoff.isAfter(target)) {
      target = backoff;
    }
    return target;
  }

  BackgroundCheckSettings _readBackgroundSettings() =>
      _hooks.readBackgroundCheckSettings?.call() ??
      const BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: DaytimeCheckPolicy.defaultIntervalMinutes,
        notificationListenerEnabled: false,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: false,
      );

  // --- Core sync body & progressive preview ---
  SyncCourseSelector _buildSyncCourseSelector(
    AssignmentSyncScope requestedScope,
    Set<String> targetedCourseKeys, {
    required bool quickManual,
  }) {
    final now = _clock();
    final notices =
        _hooks.readCourseNotices?.call() ?? CourseNoticeCollection();
    final preferences =
        _hooks.readCourseTermPreferences?.call() ??
        const CourseTermPreferences.empty();
    final coursework =
        _hooks.readCourseworkState?.call() ??
        const LocalCourseworkState.empty();
    final unfollowed = _hooks.readUnfollowedCourses?.call() ?? const <String>{};
    return AssignmentSyncCoordinator.buildSyncCourseSelector(
      scope: requestedScope,
      targetedCourseKeys: targetedCourseKeys,
      quickRefreshAt: quickManual ? now : null,
      unfinishedCourseKeys: {
        if (quickManual)
          for (final a in _assignments.followedBy(_hiddenAssignments))
            if ((a.isFormal || a.isSupportedClassroomTask || a.isExam) &&
                !a.isCompleted &&
                a.availability != AssignmentAvailability.unavailable &&
                !(a.isExam &&
                    a.exam!.endTrusted &&
                    (a.exam!.endAt?.isBefore(now) ?? false)))
              if (a.courseKey case final key?) key,
      },
      buildTermCatalog: (courses) => CourseTermCatalog.build(
        courses: courses,
        assignments: [..._assignments, ..._hiddenAssignments],
        notices: notices.items,
        preferences: preferences,
        now: now,
        coursework: coursework,
        unfollowedCourseKeys: unfollowed,
        hiddenAssignmentIds: {for (final a in _hiddenAssignments) a.id},
        changes: _changes,
      ),
    );
  }

  Future<void> _syncAssignmentsBody(
    BackgroundSyncTrigger trigger, {
    required int operation,
    required _SyncRequest request,
    required bool preferIncrementalDetails,
  }) async {
    final republishOk =
        await (_hooks.republishCloudStateIfPending?.call() ??
            Future<bool>.value(true));
    if (!republishOk) {
      throw const LocalStorageWriteException('云同步已保存的数据暂未载入，请重试');
    }
    final timing = SyncTimingRecorder.current;
    final preflightStart = timing?.elapsedMs ?? 0;
    final requestedScope = request.scope;
    final targetedKeys = request.targetedCourseKeys;
    final manualSync = trigger == BackgroundSyncTrigger.manual;
    final quickManual = manualSync && preferIncrementalDetails;
    final priorCurrentSuccessAt = _syncReport.lastCurrentSuccessAt;
    final priorFullSuccessAt = _lastSyncAt ?? _syncReport.lastFullSuccessAt;
    _lastSyncSourceResults = const <SyncSourceResult>[];
    _lastSyncEvidence = const SyncEvidenceProbes.empty();
    final syncSession = _session.captureSnapshot(syncOperation: operation);
    final generation = syncSession.generation;
    final syncAccount = syncSession.account;
    _activeSyncSession = syncSession;
    final startedAt =
        request.attemptAt ??
        (_autoSyncRunning && _lastSyncAttemptAt != null
            ? _lastSyncAttemptAt!
            : _clock());
    final automatic = trigger != BackgroundSyncTrigger.manual;
    final enforceWindow =
        automatic &&
        !request.verificationResume &&
        !request.bypassDaytimeWindow;
    if (enforceWindow && !DaytimeCheckPolicy.isInWindow(_clock())) {
      _syncSkipReason = BackgroundCheckResult.outsideWindowSkipReason;
      _syncSkipReasonOperation = operation;
      _syncSkipReasonGeneration = generation;
      await _hooks.reconcileBackgroundControls?.call(now: _clock());
      return;
    }
    final explicitBackoff = _syncReport.issues.any(
      (issue) =>
          issue.kind == SyncIssueKind.rateLimited ||
          (issue.retryAfterSeconds ?? 0) > 0,
    );
    if (automatic &&
        (!request.verificationResume || explicitBackoff) &&
        (_serverBackoffUntil?.isAfter(startedAt) ?? false)) {
      await _hooks.reconcileBackgroundControls?.call(now: startedAt);
      return;
    }
    if (trigger == BackgroundSyncTrigger.notificationSignal &&
        !request.verificationResume &&
        notificationRemoteStart != null) {
      final authorization = await backgroundReminderGateway
          .authorizeNotificationRemoteStart(notificationRemoteStart!);
      if (authorization == NotificationRemoteAuthorization.outsideWindow) {
        _syncSkipReason = BackgroundCheckResult.outsideWindowSkipReason;
        _syncSkipReasonOperation = operation;
        _syncSkipReasonGeneration = generation;
        await _hooks.reconcileBackgroundControls?.call(now: startedAt);
        return;
      }
      if (authorization != NotificationRemoteAuthorization.granted) {
        setError(const SyncRemoteAuthorizationChangedError());
        return;
      }
      if (!DaytimeCheckPolicy.isInWindow(_clock())) {
        _syncSkipReason = BackgroundCheckResult.outsideWindowSkipReason;
        _syncSkipReasonOperation = operation;
        _syncSkipReasonGeneration = generation;
        await _hooks.reconcileBackgroundControls?.call(now: _clock());
        return;
      }
      _remoteReadInvoked = true;
    }
    final attempted = startedAt;
    _hadCacheBeforeLastSync =
        _assignments.isNotEmpty || _hiddenAssignments.isNotEmpty;
    _lastSyncAttemptAt = attempted;
    timing?.reportStarted = true;
    _assignSyncReport(
      SyncReport(
        phase: SyncPhase.running,
        attemptedAt: attempted,
        lastDataSuccessAt: _syncReport.lastDataSuccessAt,
        lastCurrentSuccessAt: priorCurrentSuccessAt,
        lastFullSuccessAt: priorFullSuccessAt,
        syncScope: requestedScope,
      ),
    );
    syncStateNotifierOnly();
    try {
      await persistSyncReport(session: syncSession);
    } on StaleSessionWriteException {
      return;
    }
    _publish();
    final bool attemptMirrorSaved;
    try {
      attemptMirrorSaved = await syncMetadata.saveSyncAttemptAt(
        attempted,
        account: syncSession.authenticated ? syncSession.account : null,
        canCommit: _session.scopedWriteGateFor(syncSession),
      );
    } on StaleSessionWriteException {
      return;
    }
    timing?.recordStage(
      SyncTimingStage.preflightIo,
      timing.elapsedMs - preflightStart,
    );
    _ensureSyncActive(operation);
    if (chaoxingClient.needsSessionInitialization) {
      await _refreshChaoxingSession(syncOperation: operation);
      _ensureSyncActive(operation);
      if (!_session.isSessionCurrent(syncSession)) return;
      _hooks.setNeedsProfileRecovery?.call(false);
    }
    final previous = [..._assignments, ..._hiddenAssignments];
    final incremental =
        quickManual ||
        (automatic &&
            requestedScope == AssignmentSyncScope.current &&
            previous.isNotEmpty);
    final watermarks = incremental && syncAccount != null
        ? await SyncTimingRecorder.measure(
            SyncTimingStage.preflightIo,
            () => courseworkRepository.loadSyncWatermarks(syncAccount),
          )
        : const SyncWatermarkState.empty();
    _ensureSyncActive(operation);
    if (!_session.isSessionCurrent(syncSession)) return;

    chaoxingClient.trackedActivityIds = _assignments
        .followedBy(_hiddenAssignments)
        .where((a) => a.id.startsWith('cx:activity:'))
        .map((a) => a.id)
        .toSet();
    List<Assignment> incoming;
    final stopCheck = enforceWindow
        ? () => !DaytimeCheckPolicy.isInWindow(_clock())
        : null;
    chaoxingClient.shouldStop = stopCheck;
    final showPreview = manualSync;
    void attachProgress() {
      chaoxingClient.onProgress = showPreview
          ? (progress) => _handleHomeProgress(generation, progress)
          : null;
    }

    attachProgress();
    var savingStageMarked = false;
    var staleCourseWrite = false;
    void markSavingStage() {
      if (savingStageMarked) return;
      savingStageMarked = true;
      timing?.milestone(SyncTimingMilestone.savingEnteredMs);
      _markHomePreviewSaving(generation);
    }

    Future<List<Assignment>> fetch() async {
      chaoxingClient.previousAssignments = {
        for (final row in previous) row.id: row,
      };
      chaoxingClient.nextSyncCourseSelector = _buildSyncCourseSelector(
        requestedScope,
        targetedKeys,
        quickManual: quickManual,
      );
      final currentNotices =
          _hooks.readCourseNotices?.call() ?? CourseNoticeCollection();
      try {
        return await chaoxingClient.fetchAssignmentsForSync(
          automatic: automatic,
          forceDetailRevalidation: request.forceDetailRevalidation,
          collectCourseNotices:
              manualSync && requestedScope != AssignmentSyncScope.targeted,
          quickManual: quickManual,
          initialAllTerms: request.initialAllTerms,
          requiredCourseKeys: targetedKeys,
          knownNoticeIds:
              quickManual && requestedScope != AssignmentSyncScope.targeted
              ? {for (final notice in currentNotices.items) notice.id}
              : null,
          enableTaskEngineProbe:
              manualSync && !request.skipTaskEngineProbe && !incremental,
          preferIncrementalDetails: incremental,
          watermarks: watermarks,
        );
      } finally {
        if (_session.isSessionCurrent(syncSession)) {
          _lastSyncEvidence = chaoxingClient.evidenceProbes;
          _assignSyncReport(
            _syncReport.copyWith(
              courseListShape: chaoxingClient.courseListShape,
              clearCourseListShape: chaoxingClient.courseListShape == null,
              reusedWorkDetails: chaoxingClient.reusedWorkDetails,
              reusedWorkLists: chaoxingClient.reusedWorkLists,
            ),
          );
          syncStateNotifierOnly();
        }
      }
    }

    try {
      try {
        incoming = await SyncTimingRecorder.measure(
          SyncTimingStage.fetchTotal,
          fetch,
        );
      } on ChaoxingAuthenticationException {
        chaoxingClient.onProgress = null;
        clearHomePreview(notify: true);
        await _refreshChaoxingSession(syncOperation: operation);
        _ensureSyncActive(operation);
        if (!_session.isSessionCurrent(syncSession)) return;
        _hooks.setNeedsProfileRecovery?.call(false);
        attachProgress();
        incoming = await SyncTimingRecorder.measure(
          SyncTimingStage.fetchTotal,
          fetch,
        );
      }
    } on SyncReadException catch (error) {
      if (error.issue.kind == SyncIssueKind.cancelled) {
        throw const SyncCancelledException();
      }
      rethrow;
    } finally {
      chaoxingClient.onProgress = null;
      chaoxingClient.shouldStop = null;
      chaoxingClient.nextSyncCourseSelector = null;
      if (_session.isSessionCurrent(syncSession) &&
          chaoxingClient.hasCourseResponse &&
          !chaoxingClient.reusedCourseDirectory &&
          !chaoxingClient.syncReadWasRestricted) {
        final nextCourses = chaoxingClient.courses
            .map(
              (c) => CourseRef(
                courseId: c.courseId,
                clazzId: c.clazzId,
                name: c.courseName,
                teacherNames: c.teacherNames.isEmpty
                    ? const <String>[]
                    : List<String>.unmodifiable(c.teacherNames),
                folderName: c.folderName,
                clazzName: c.clazzName,
                courseStartAt: c.courseStartAt,
                courseEndAt: c.courseEndAt,
              ),
            )
            .toList();
        if (syncAccount == null) {
          throw StateError('当前学习通账号已变化，课程资料未保存');
        }
        markSavingStage();
        try {
          await SyncTimingRecorder.measure(
            SyncTimingStage.saveCourses,
            () => courseworkRepository.saveCourses(
              nextCourses,
              account: syncAccount,
              canCommit: _session.scopedWriteGateFor(syncSession),
            ),
          );
          if (_session.isSessionCurrent(syncSession)) {
            _courses = List<CourseRef>.unmodifiable(
              nextCourses.map((course) => course.frozen()),
            );
            invalidateHomeDisplayIndex();
          }
        } on StaleSessionWriteException {
          chaoxingClient.invalidateCourseDirectoryCache();
          staleCourseWrite = true;
        } on LocalStorageWriteException {
          chaoxingClient.invalidateCourseDirectoryCache();
          rethrow;
        }
      }
    }
    if (generation != _session.epoch || isDisposed) return;
    _ensureSyncActive(operation);
    if (staleCourseWrite) return;
    var warning = chaoxingClient.lastSyncWarning;
    final usedSelector = chaoxingClient.hasCourseResponse;
    final effectiveScope = usedSelector
        ? chaoxingClient.lastSyncScope
        : (requestedScope == AssignmentSyncScope.targeted
              ? requestedScope
              : AssignmentSyncScope.all);
    final plannedCount = usedSelector
        ? chaoxingClient.plannedCourses
        : (requestedScope == AssignmentSyncScope.targeted
              ? targetedKeys.length
              : 0);
    final skippedCount = usedSelector ? chaoxingClient.skippedCourses : 0;
    final skippedEndedCount = usedSelector
        ? chaoxingClient.skippedEndedCourses
        : 0;
    final clientSucceededCourses = chaoxingClient.succeededCourses;
    final clientFailedCourses = chaoxingClient.failedCourses;
    final watermarkUpdates = chaoxingClient.syncWatermarkUpdates;
    final courseListShape = _syncReport.courseListShape;
    final reusedWorkDetails = _syncReport.reusedWorkDetails;
    final reusedWorkLists = _syncReport.reusedWorkLists;
    final capturedIssues = List<SyncIssue>.of(chaoxingClient.issues);
    var capturedSourceResults = _freezeSourceResults(
      chaoxingClient.sourceResults,
    );
    _lastSyncSourceResults = capturedSourceResults;
    final capturedNotices = List<CourseNotice>.of(
      chaoxingClient.lastFetchedNotices,
    );
    if ((_hooks.needsProfileRecovery?.call() ?? false) &&
        !chaoxingClient.deferProfile) {
      _hooks.setNeedsProfileRecovery?.call(false);
      try {
        await _refreshChaoxingSession(syncOperation: operation);
      } on Object {
        // Profile recovery is optional after a successful homework fetch.
      }
    }
    if (generation != _session.epoch || isDisposed) return;
    _ensureSyncActive(operation);
    final isCurrentCoverage =
        effectiveScope == AssignmentSyncScope.current ||
        effectiveScope == AssignmentSyncScope.all;
    final isFullCoverage =
        effectiveScope == AssignmentSyncScope.all ||
        (effectiveScope == AssignmentSyncScope.current && skippedCount == 0);
    final cleanSuccess = warning == null;

    final before = [..._assignments, ..._hiddenAssignments];
    final beforeNotices =
        _hooks.readCourseNotices?.call() ?? CourseNoticeCollection();
    await _hooks.markReminderMutationPending?.call();
    markSavingStage();
    try {
      await SyncTimingRecorder.measure(
        SyncTimingStage.mergeAndSave,
        () => courseworkRepository.mergeAndSave(
          incoming,
          completeSync: cleanSuccess && isFullCoverage,
          canCommit: _session.scopedWriteGateFor(syncSession),
        ),
      );
      if (syncSession.account != null && incoming.isNotEmpty) {
        final observedKeys = <String>{
          for (final item in incoming) ...<String>[
            ...AssignmentPersonalStateCoordinator.pinAliases(item),
            item.id,
          ],
        };
        await _hooks.acknowledgeObservedPinKeys?.call(
          syncSession.account!,
          observedKeys,
          canCommit: _session.scopedWriteGateFor(syncSession),
        );
      }
    } on StaleSessionWriteException {
      _ensureSyncActive(operation);
      rethrow;
    }
    if (generation != _session.epoch || isDisposed) return;
    if (courseworkRepository.identityConflictCount > 0) {
      warning ??= '部分旧记录存在重复关联，已暂停其提醒，请查看本地记录';
      final sources = courseworkRepository.identityConflictSources;
      capturedSourceResults = _freezeSourceResults([
        for (final source in capturedSourceResults)
          sources.contains(source.source)
              ? source.withIdentityConflict()
              : source,
      ]);
      _lastSyncSourceResults = capturedSourceResults;
      chaoxingClient.sourceResults = capturedSourceResults;
    }
    final clockNow = _clock();
    final durableAt = cleanSuccess && isFullCoverage
        ? await courseworkRepository.lastSyncAt()
        : null;
    if (generation != _session.epoch || isDisposed) return;
    final dataSuccessAt = durableAt != null && durableAt.isAfter(clockNow)
        ? durableAt
        : clockNow;
    final bool dataMirrorSaved;
    try {
      dataMirrorSaved = await syncMetadata.saveSyncDataAt(
        dataSuccessAt,
        account: syncSession.authenticated ? syncSession.account : null,
        canCommit: _session.scopedWriteGateFor(syncSession),
      );
    } on StaleSessionWriteException {
      return;
    }
    final timestampMirrorFailed = !attemptMirrorSaved || !dataMirrorSaved;
    final reportIssues = List<SyncIssue>.of(capturedIssues);
    var watermarkSaveFailed = false;
    if (syncAccount != null &&
        (watermarkUpdates.courses.isNotEmpty ||
            watermarkUpdates.v3FormalHintUpdated) &&
        courseworkRepository.identityConflictCount == 0) {
      try {
        await SyncTimingRecorder.measure(
          SyncTimingStage.saveSidecars,
          () => courseworkRepository.saveSyncWatermarks(
            watermarkUpdates,
            syncAccount,
            canCommit: _session.scopedWriteGateFor(syncSession),
          ),
        );
      } on StaleSessionWriteException {
        _ensureSyncActive(operation);
        return;
      } on Object {
        watermarkSaveFailed = true;
        reportIssues.add(
          const SyncIssue(
            SyncIssueKind.storage,
            '作业已保存，但增量同步缓存未能更新',
            stage: 'persistence',
          ),
        );
      }
    }
    var courseNoticeReadFailed = false;
    var courseNoticeSaveFailed = false;
    final courseNoticeResults = capturedSourceResults
        .where((source) => source.source == 'courseNotice')
        .toList();
    if (courseNoticeResults.isNotEmpty &&
        courseNoticeResults.first.phase != SyncSourcePhase.success) {
      courseNoticeReadFailed = true;
      reportIssues.add(
        const SyncIssue(
          SyncIssueKind.partial,
          '部分课程通知未更新',
          stage: 'courseNotice',
        ),
      );
    }
    if (manualSync &&
        capturedSourceResults.any(
          (s) =>
              s.source == 'courseNotice' && s.phase != SyncSourcePhase.failed,
        )) {
      final account = syncAccount;
      if (account != null &&
          _session.isSessionStateCurrent(
            epoch: generation,
            account: account,
            checkAccount: true,
            expectedAuthenticated: null,
          )) {
        try {
          final currentNotices =
              _hooks.readCourseNotices?.call() ?? CourseNoticeCollection();
          final mergedNotices = currentNotices.mergeIncoming(capturedNotices);
          await SyncTimingRecorder.measure(
            SyncTimingStage.saveSidecars,
            () => personalStateRepository.saveCourseNotices(
              mergedNotices,
              account,
            ),
          );
          if (_session.isSessionStateCurrent(
            epoch: generation,
            account: account,
            checkAccount: true,
            expectedAuthenticated: null,
          )) {
            _hooks.writeCourseNotices?.call(mergedNotices);
            invalidateHomeDisplayIndex();
          }
        } on StaleSessionWriteException {
          return;
        } on Object catch (error) {
          courseNoticeSaveFailed = true;
          reportIssues.add(
            SyncIssue(
              SyncIssueKind.storage,
              '作业已保存，但课程通知缓存未能更新：$error',
              stage: 'persistence',
            ),
          );
        }
      }
    }
    if (courseworkRepository.identityConflictCount > 0) {
      reportIssues.add(
        const SyncIssue(
          SyncIssueKind.partial,
          '部分旧记录存在重复关联，已暂停其提醒，请查看本地记录',
          stage: 'identity',
        ),
      );
    }
    if (timestampMirrorFailed) {
      reportIssues.add(
        const SyncIssue(
          SyncIssueKind.storage,
          '作业数据已保存，但兼容同步时间记录未能完整更新；当前同步报告保留了准确时间，请重试以修复记录',
          stage: 'persistence',
        ),
      );
    }
    final nextCurrentSuccessAt = (cleanSuccess && isCurrentCoverage)
        ? dataSuccessAt
        : priorCurrentSuccessAt;
    final nextFullSuccessAt = (cleanSuccess && isFullCoverage)
        ? dataSuccessAt
        : priorFullSuccessAt;
    _assignSyncReport(
      SyncReport(
        phase:
            warning == null &&
                !timestampMirrorFailed &&
                !watermarkSaveFailed &&
                !courseNoticeReadFailed &&
                !courseNoticeSaveFailed
            ? SyncPhase.success
            : SyncPhase.partial,
        attemptedAt: attempted,
        lastDataSuccessAt: dataSuccessAt,
        lastCurrentSuccessAt: nextCurrentSuccessAt,
        lastFullSuccessAt: nextFullSuccessAt,
        syncScope: effectiveScope,
        plannedCourses: plannedCount,
        skippedCourses: skippedCount,
        skippedEndedCourses: skippedEndedCount,
        courseListShape: courseListShape,
        reusedWorkDetails: reusedWorkDetails,
        reusedWorkLists: reusedWorkLists,
        succeededCourses: clientSucceededCourses,
        failedCourses: clientFailedCourses,
        sourceResults: List<SyncSourceResult>.unmodifiable(
          capturedSourceResults,
        ),
        issues: List<SyncIssue>.unmodifiable(reportIssues),
      ),
    );
    syncStateNotifierOnly();
    try {
      await updateServerBackoff(
        reportIssues,
        session: syncSession,
        automatic: automatic,
      );
    } on StaleSessionWriteException {
      return;
    }
    final timestampWarning = timestampMirrorFailed
        ? '作业数据已保存，但同步时间记录未能完整保存；请重新同步核对'
        : null;
    final courseNoticeWarning = courseNoticeReadFailed ? '部分课程通知未更新' : null;
    final watermarkWarning = watermarkSaveFailed ? '增量同步缓存未能更新' : null;
    final joinedWarnings = [
      warning,
      timestampWarning,
      courseNoticeWarning,
      watermarkWarning,
    ].whereType<String>().where((value) => value.isNotEmpty).join('；');
    if (joinedWarnings.isEmpty) {
      clearError();
    } else {
      setError(SyncPartialWarningsError(joinedWarnings));
    }

    // Ruling P3-3 invariant: persist final syncReport BEFORE reloading journal
    // and applying native reminder plans.
    var reportSaved = false;
    try {
      await persistSyncReport(session: syncSession);
      reportSaved = true;
    } on StaleSessionWriteException {
      return;
    } on Object {
      _assignSyncReport(
        _syncReport.copyWith(
          phase: SyncPhase.partial,
          issues: [
            ..._syncReport.issues,
            const SyncIssue(
              SyncIssueKind.storage,
              '作业数据已保存，但同步结果记录未能保存；请重新同步核对',
              stage: 'persistence',
            ),
          ],
        ),
      );
      setError(const SyncReportPersistFailedError());
    }
    var localRefreshFailed = false;
    try {
      await reloadJournal(
        completeSync: cleanSuccess && isCurrentCoverage,
        detectNewAssignments: true,
        syncCompleted: true,
        allowSourceBaselineUpdate: isCurrentCoverage,
        syncFailure: warning,
        completedAt: dataSuccessAt,
      );
      if (generation != _session.epoch || isDisposed) return;
      clearHomePreview(notify: true);
      await SyncTimingRecorder.measure(
        SyncTimingStage.widgetAndChanges,
        () => _recordChanges(
          before,
          incoming,
          completeSync: cleanSuccess && isCurrentCoverage,
          session: syncSession,
        ),
      );
      if (quickManual && _session.isSessionCurrent(syncSession)) {
        final originalIds = {for (final row in before) row.id};
        final newWork = incoming
            .where(
              (row) =>
                  (row.isFormal || row.isSupportedClassroomTask) &&
                  !row.isCompleted &&
                  !originalIds.contains(row.id) &&
                  _findVisibleAssignment(row.id) != null,
            )
            .firstOrNull;
        final noticeIds = {for (final notice in beforeNotices.items) notice.id};
        final latestNotices =
            _hooks.readCourseNotices?.call() ?? CourseNoticeCollection();
        if (newWork != null ||
            latestNotices.items.any(
              (notice) => !noticeIds.contains(notice.id),
            )) {
          _lastQuickRefreshDiscovery = (
            accountEpoch: generation,
            observedAt: dataSuccessAt,
            assignmentId: newWork?.id,
          );
          syncStateNotifierOnly();
        }
      }
      if (_error == null && warning != null && warning.isNotEmpty) {
        setError(SyncPartialWarningsError(warning));
      }
    } on StaleSessionWriteException {
      return;
    } on Object catch (error) {
      localRefreshFailed = true;
      _assignSyncReport(
        _syncReport.copyWith(
          phase: SyncPhase.partial,
          issues: [
            ..._syncReport.issues,
            SyncIssue(
              SyncIssueKind.storage,
              '作业数据已保存，但同步后的本机状态刷新未完成：$error',
              stage: 'persistence',
            ),
          ],
        ),
      );
      setError(const SyncLocalRefreshFailedError());
    }
    if (!_session.isSessionCurrent(syncSession)) return;
    if (_assignments.isNotEmpty) {
      timing?.milestone(SyncTimingMilestone.firstBatchVisibleMs);
    }
    _attachSyncTiming();
    chaoxingClient.recordVerificationRetry(
      _syncReport.issues.any(
            (issue) => issue.kind == SyncIssueKind.verificationRequired,
          )
          ? VerificationRetryOutcome.verifyAgain
          : _syncReport.issues.any(
              (issue) => issue.kind == SyncIssueKind.authExpired,
            )
          ? VerificationRetryOutcome.authExpired
          : _syncReport.phase == SyncPhase.success
          ? VerificationRetryOutcome.ok
          : VerificationRetryOutcome.partial,
    );
    if ((!reportSaved || timing == null) && !localRefreshFailed) return;
    try {
      await persistSyncReport(session: syncSession);
    } on StaleSessionWriteException {
      return;
    } on Object catch (_, stack) {
      if (localRefreshFailed) {
        setError(
          const SyncLocalRefreshFailedError(reportPersistAlsoFailed: true),
        );
      } else {
        _warningLogger?.call(
          'sync',
          'save_timing',
          'Sync timing could not be saved',
          stack,
        );
      }
    }
  }

  Future<void> _recordChanges(
    List<Assignment> before,
    List<Assignment> incoming, {
    bool completeSync = false,
    SessionSnapshot? session,
  }) async {
    final snap = session ?? _session.captureSnapshot();
    try {
      final after = [..._assignments, ..._hiddenAssignments];
      final observedIds = incoming.expand<String>((a) {
        final ids = after
            .where(
              (saved) =>
                  saved.id == a.id ||
                  (a.courseTaskKey != null &&
                      saved.courseTaskKey == a.courseTaskKey),
            )
            .map((saved) => saved.id)
            .toSet();
        return ids.isEmpty ? [a.id] : ids;
      }).toSet();
      final (:all, :delta) = await syncMetadata.recordAndLoadAssignmentChanges(
        before,
        after,
        observedIds,
        account: snap.authenticated ? snap.account : null,
        completeSync: completeSync,
        clock: _clock,
        canCommit: _session.scopedWriteGateFor(snap),
      );
      if (!_session.isSessionCurrent(snap)) return;
      if (SyncTimingRecorder.current?.acceptedChanges case final evidence?) {
        final formalIds = {
          for (final row in after)
            if (row.isFormal) row.id,
        };
        for (final change in delta) {
          if (!formalIds.contains(change.assignmentId) ||
              change.kind != AssignmentChangeKind.deadline) {
            continue;
          }
          final beforeUtc = change.effectiveBeforeUtc;
          final afterUtc = change.effectiveAfterUtc;
          if (beforeUtc == null || afterUtc == null || beforeUtc == afterUtc) {
            continue;
          }
          evidence.add(
            'reschedule',
            afterUtc.isBefore(beforeUtc) ? 'workAdv' : 'workPost',
          );
          const offset = Duration(hours: 8);
          if (beforeUtc.add(offset).year != afterUtc.add(offset).year) {
            evidence.add('reschedule', 'workCrossYr');
          }
        }
      }
      _changes = List<AssignmentChange>.unmodifiable(all);
      _hooks.onDerivedCachesInvalidated?.call();
      syncStateNotifierOnly();
    } on StaleSessionWriteException {
      return;
    } on Object {
      if (snap.generation == _session.epoch && !isDisposed) {
        _hooks.addRecoveryWarning?.call('部分作业变化记录未能保存或读取，请稍后重试');
      }
    }
  }

  void _handleHomeProgress(int generation, AssignmentSyncProgress progress) {
    if (!_session.isSessionStateCurrent(epoch: generation)) return;
    _queuedHomeProgress = progress;
    final firstBatch =
        _homePreviewAssignments.isEmpty && progress.assignments.isNotEmpty;
    final finalDetails =
        progress.stage == AssignmentSyncStage.details &&
        progress.pendingDetailIds.isEmpty &&
        progress.resolvedCount >= progress.attemptedCount;
    final firstState = _homeSyncProgress == null;
    final stageChanged = _homeSyncProgress?.stage != progress.stage;
    if (firstBatch || finalDetails || firstState || stageChanged) {
      _publishHomeProgress(generation, progress);
      return;
    }
    _homeProgressTimer ??= Timer(const Duration(milliseconds: 100), () {
      _homeProgressTimer = null;
      if (!_session.isSessionStateCurrent(epoch: generation)) return;
      final latest = _queuedHomeProgress;
      if (latest != null) _publishHomeProgress(generation, latest);
    });
  }

  void _publishHomeProgress(int generation, AssignmentSyncProgress progress) {
    if (!_session.isSessionStateCurrent(epoch: generation)) return;
    _homeProgressTimer?.cancel();
    _homeProgressTimer = null;
    _queuedHomeProgress = null;
    _homeSyncProgress = progress;
    _homePreviewAssignments = List<Assignment>.of(progress.assignments);
    if (_homePreviewAssignments.isNotEmpty) {
      SyncTimingRecorder.current?.milestone(
        SyncTimingMilestone.firstBatchVisibleMs,
      );
    }
    _homePendingDeadlineIds = Set<String>.of(progress.pendingDetailIds);
    invalidateHomeDisplayIndex();
    _publish();
  }

  void _markHomePreviewSaving(int generation) {
    if (!_session.isSessionStateCurrent(epoch: generation)) return;
    final progress = _queuedHomeProgress ?? _homeSyncProgress;
    if (progress == null) return;
    _publishHomeProgress(
      generation,
      AssignmentSyncProgress(
        stage: AssignmentSyncStage.saving,
        assignments: progress.assignments,
        pendingDetailIds: const <String>{},
        resolvedCount: progress.resolvedCount,
        attemptedCount: progress.attemptedCount,
        unconfirmedCount: progress.unconfirmedCount,
        workListFailureCount: progress.workListFailureCount,
      ),
    );
  }

  void clearHomePreview({bool notify = false}) {
    final hadPreview =
        _homePreviewAssignments.isNotEmpty || _homeSyncProgress != null;
    _homeProgressTimer?.cancel();
    _homeProgressTimer = null;
    _queuedHomeProgress = null;
    _homeSyncProgress = null;
    _homePreviewAssignments = <Assignment>[];
    _homePendingDeadlineIds = <String>{};
    invalidateHomeDisplayIndex();
    syncStateNotifierOnly();
    if (notify && hadPreview && !isDisposed) _publish();
  }

  void clearActiveSyncAndPreviewOnQueueFinally() {
    _activeSyncSession = null;
    clearHomePreview();
  }

  void _attachSyncTiming() {
    final timing = SyncTimingRecorder.current;
    if (timing == null || !timing.reportStarted) return;
    final summary = timing.settle();
    final round = _lastSyncEvidence.toJson();
    final committed = timing.acceptedChanges.snapshot.toJson()['reschedule'];
    if (committed != null) {
      _lastSyncEvidence = SyncEvidenceProbes.fromJson({
        ...round,
        'reschedule': {...?round['reschedule'], ...committed},
      });
    }
    _assignSyncReport(_syncReport.copyWith(timingSummary: summary));
    syncStateNotifierOnly();
    if (kDebugMode || BuildEnvConfig.perfDiagnostics) {
      debugPrint('[SyncPerf] ${jsonEncode(summary.toJson())}');
      if (timing.examReads.hasObservations) {
        debugPrint('[SyncExamPerf] ${jsonEncode(timing.examReads.toJson())}');
      }
    }
  }

  Future<void> _refreshChaoxingSession({int? syncOperation}) =>
      _hooks.refreshChaoxingSession?.call(syncOperation: syncOperation) ??
      Future<void>.value();

  Future<void> persistSyncReport({SessionSnapshot? session}) {
    final snap = session ?? _session.captureSnapshot();
    return syncMetadata.saveSyncReport(
      _syncReport,
      account: snap.authenticated ? snap.account : null,
      canCommit: _session.scopedWriteGateFor(snap),
    );
  }

  Future<void> updateServerBackoff(
    Iterable<SyncIssue> issues, {
    SessionSnapshot? session,
    required bool automatic,
  }) async {
    final snap = session ?? _session.captureSnapshot();
    final update = AssignmentSyncCoordinator.serverBackoffUpdate(
      issues: issues,
      phase: _syncReport.phase,
      clock: _clock,
      automatic: automatic,
    );
    if (update == null) return;
    final nextBackoff = await syncMetadata.updateServerBackoff(
      candidateUntil: update.until,
      inMemoryBackoffUntil: () => _serverBackoffUntil,
      clock: _clock,
      account: snap.authenticated ? snap.account : null,
      canCommit: _session.scopedWriteGateFor(snap),
    );
    if (_session.isSessionCurrent(snap)) {
      _serverBackoffUntil = nextBackoff;
      syncStateNotifierOnly();
    }
  }

  Future<void> recordBackgroundAttempt({
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {
    final accountHash = _session.accountHash;
    if (!_session.nativeReminderAvailable ||
        !_session.isAuthenticated ||
        accountHash == null) {
      return;
    }
    try {
      await backgroundReminderGateway.recordAttempt(
        accountHash: accountHash,
        sessionEpoch: _session.nativeSessionEpoch,
        attemptedAt: attemptedAt,
        dataSucceeded: dataSucceeded,
        fullSucceeded: fullSucceeded,
        failure: failure,
      );
      await _hooks.reconcileBackgroundControls?.call(now: attemptedAt);
    } on Object catch (error) {
      _hooks.setBackgroundWarning?.call(
        error.toString(),
        addToServiceBucket: false,
      );
    }
  }

  // --- Shared serial operation runner & error handler (Rulings P3-1 & P3-2) ---
  Future<void> _runSyncOperation(
    Future<void> Function() action, {
    bool automaticSync = false,
  }) => _operationQueue.run(
    action,
    isDisposed: () => isDisposed,
    onStart: () {
      clearError();
      _hooks.onQueuedOperationStart?.call();
      _publish();
    },
    onError: (error, _) =>
        _handleSyncOperationError(error, automaticSync: automaticSync),
    onFinally: () {
      _activeSyncSession = null;
      clearHomePreview();
      if (!isDisposed) _publish();
    },
  );

  Future<void> _handleSyncOperationError(
    Object error, {
    required bool automaticSync,
  }) async {
    if (error is LoginInterruptedException ||
        error is StaleSessionWriteException) {
      return;
    }
    final failedSyncSession = _activeSyncSession;
    if (error is SyncCancelledException) {
      if (failedSyncSession != null &&
          (failedSyncSession.generation != _session.epoch ||
              failedSyncSession.account != _session.account ||
              isDisposed)) {
        return;
      }
      setError(const SyncCancelledError());
      _assignSyncReport(
        AssignmentSyncCoordinator.cancelledReport(
          _syncReport,
          lastFullSuccessAt: _lastSyncAt,
          succeededCourses: chaoxingClient.succeededCourses,
          failedCourses: chaoxingClient.failedCourses,
        ),
      );
      _attachSyncTiming();
      if (SyncTimingRecorder.current?.reportStarted == true) {
        chaoxingClient.recordVerificationRetry(VerificationRetryOutcome.cancel);
      }
      try {
        // Ruling P3-2: same-account cancel rejects late business writes via
        // syncOperation, while stripping syncOperation allows the cancelled
        // report itself to persist if the account epoch has not rotated.
        await persistSyncReport(
          session: failedSyncSession?.withoutSyncOperation(),
        );
      } on Object {
        // The in-memory cancelled phase still prevents a success claim.
      }
      return;
    }
    if (failedSyncSession != null &&
        (failedSyncSession.generation != _session.epoch ||
            failedSyncSession.account != _session.account ||
            isDisposed)) {
      return;
    }
    final typedError = SyncError.fromException(error);
    setError(typedError);
    if (_syncReport.phase == SyncPhase.running) {
      final described = DomainErrorMessages.describe(typedError);
      _assignSyncReport(
        AssignmentSyncCoordinator.failedReport(
          _syncReport,
          lastAttemptAt: _lastSyncAttemptAt,
          lastFullSuccessAt: _lastSyncAt,
          readIssues: chaoxingClient.issues,
          error: error,
          message: described,
        ),
      );
      _attachSyncTiming();
      if (SyncTimingRecorder.current?.reportStarted == true) {
        chaoxingClient.recordVerificationRetry(
          chaoxingClient.issues.any(
                (issue) => issue.kind == SyncIssueKind.verificationRequired,
              )
              ? VerificationRetryOutcome.verifyAgain
              : error is ChaoxingAuthenticationException
              ? VerificationRetryOutcome.authExpired
              : VerificationRetryOutcome.failed,
        );
      }
      try {
        await updateServerBackoff(
          _syncReport.issues,
          session: failedSyncSession,
          automatic: automaticSync,
        );
      } on Object {
        // Backoff mirror failure must not abort failure-report persistence or
        // poison the serial operation queue.
      }
      await recordBackgroundAttempt(
        attemptedAt: _syncReport.attemptedAt ?? _clock(),
        dataSucceeded:
            _syncReport.lastDataSuccessAt?.isAfter(
              _syncReport.attemptedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
            ) ??
            false,
        fullSucceeded: false,
        failure: described,
      );
      try {
        await persistSyncReport(session: failedSyncSession);
      } on Object {
        setError(typedError.withReportPersistFailure());
      }
    }
  }

  void _onQueueBusyChanged() {
    syncStateNotifierOnly();
  }

  SyncStateSnapshot _buildSnapshot() => SyncStateSnapshot(
    isSyncing: isSyncing,
    isAutoSyncRunning: _autoSyncRunning,
    isChapterSyncing: _isChapterSyncing,
    chapterSyncProgressText: _chapterSyncProgressText,
    syncReport: _syncReport,
    syncSummary: syncSummary,
    lastSyncAt: _lastSyncAt,
    effectiveLastSyncAt: lastSyncAt,
    lastSyncAttemptAt: _lastSyncAttemptAt,
    serverBackoffUntil: _serverBackoffUntil,
    pendingVersionUpgradeRefresh: _pendingVersionUpgradeRefresh,
    hadCacheBeforeLastSync: _hadCacheBeforeLastSync,
    homeSyncProgress: _homeSyncProgress,
    homePreviewAssignments: List<Assignment>.unmodifiable(
      _homePreviewAssignments,
    ),
    homePendingDeadlineIds: Set<String>.unmodifiable(_homePendingDeadlineIds),
    changes: _changes,
    lastQuickRefreshDiscovery: _lastQuickRefreshDiscovery,
    returnCheck: returnCheckTracker.state,
    error: _error,
  );

  void syncStateNotifierOnly() {
    if (_disposed) return;
    _stateNotifier.value = _buildSnapshot();
  }

  void _publish() {
    if (isDisposed) return;
    _stateNotifier.value = _buildSnapshot();
    super.notifyListeners();
    _hooks.onPublish?.call();
  }

  void markDisposing() {
    _disposed = true;
  }

  @override
  void dispose() {
    _disposed = true;
    if (_bindClientVerificationProbe &&
        chaoxingClient.onVerificationProbe == _recordVerificationProbe) {
      chaoxingClient.onVerificationProbe = null;
    }
    _operationQueue.isBusyListenable.removeListener(_onQueueBusyChanged);
    returnCheckTracker.stateListenable.removeListener(
      returnCheckTrackerListener,
    );
    cancelForDispose();
    _stateNotifier.dispose();
    if (_ownsReturnCheckTracker) {
      returnCheckTracker.dispose();
    }
    if (_ownsOperationQueue) {
      _operationQueue.dispose();
    }
    super.dispose();
  }
}
