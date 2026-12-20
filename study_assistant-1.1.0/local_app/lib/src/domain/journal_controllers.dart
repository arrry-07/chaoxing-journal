// 应用级领域控制器装配与 8 组窄 `JournalScopeData` 契约聚合入口。
//
// 调用方必须遵守的不变量：
// 1. 共享串行写队列：所有涉及当前账号读-改-写与快照发布的状态变更必须经共享 `SerialOperationQueue`
//    串行化，仅轻量设备级偏好（`_displayWrites`）与筛选写入保持独立队列。
// 2. 非上帝类门面：本类不继承 `ChangeNotifier`，仅向页面暴露按领域隔离的不可变 `ValueListenable<T>`
//    投影；持久化实现由 `src/bootstrap/` 注入，本模块零导入 `src/local/`。
// 3. 跨域错误隔离：各子域独立持有密封错误类型（`DomainError`），禁止跨子域覆盖彼此错误态。

import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../app/app_version.dart';
import '../services/background_reminder_gateway.dart';
import '../services/cloud_sync_transport.dart';
import '../services/local_notification_service.dart';
import '../services/secure_session_store.dart';
import '../services/widget_snapshot_service.dart';
import 'cloud_sync/cloud_sync_controller.dart';
import 'domain_warning_logger.dart';
import 'personal/personal_controller.dart';
import 'reminders/reminder_controller.dart';
import 'scope/journal_scope.dart';
import 'serial_operation_queue.dart';
import 'session/session_controller.dart';
import 'sync/sync_controller.dart';

enum _DomainSource {
  session,
  sync,
  reminders,
  display,
  personal,
  homeFilters,
  cloudSync,
}

/// Pure-domain coordinator composing the 6 focused domain controllers
/// (`SessionController`, `SyncController`, `ReminderController`,
/// `DisplayPreferencesController`, `PersonalController`, `CloudSyncController`),
/// their shared [SerialOperationQueue], the 19-stage account restore workflow,
/// and selective [ValueListenable] narrow UI feeds (`C3.5`).
///
/// Design invariants:
/// - Zero imports of `src/local/` (`LocalAssignmentRepository` and
///   `SharedPrefs*Repository` are wired exclusively in `src/bootstrap/`).
/// - Not a `ChangeNotifier`: UI screens subscribe only to narrow
///   `ValueListenable` feeds exposed through [JournalScopeData].
class JournalControllers implements JournalScopeData {
  JournalControllers({
    required this.accountSessionRepository,
    required CourseworkRepository courseworkRepository,
    required PersonalStateRepository personalStateRepository,
    required PersonalStateDirectWritesRepository personalStateDirectWrites,
    required ReminderSettingsRepository reminderSettingsRepository,
    required ReminderSettingsDirectWritesRepository
    reminderSettingsDirectWrites,
    required SyncMetadataRepository syncMetadata,
    required DeviceSettingsAndFenceRepository deviceSettings,
    required CloudSyncRepository cloudSyncRepository,
    required SecureSessionStore sessionStore,
    required LocalNotificationService notificationService,
    required WidgetSnapshotService widgetSnapshotService,
    required NativeSharedPrefsPort nativeSharedPrefs,
    required ChaoxingLocalClient chaoxingClient,
    Future<void> Function()? cancelCampusDetails,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    bool manageBackgroundSchedule = true,
    String? nativeLeaseOwner,
    NotificationRemoteStartContext? notificationRemoteStart,
    int? backgroundSignalVersion,
    bool reminderHistoryEnabled = false,
    bool nativeReminderDeliveryEnabled = false,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    int? appVersionCode,
    CloudSyncTransport? cloudSyncTransport,
    CloudSyncTransport? cloudSettingsTransport,
    PreviewAssignmentsMerger? mergePreviewAssignments,
    SerialOperationQueue? customOperationQueue,
    VoidCallback? onDisposeResources,
  }) : _onDisposeResources = onDisposeResources {
    final resolvedClock = clock ?? DateTime.now;
    final resolvedLogger = logRecorder ?? AppLogRecorder.foreground;
    final resolvedAttachments =
        manualAttachmentService ?? ManualAttachmentService();

    void forwardWarning(
      String tag,
      String code,
      String message,
      StackTrace? stack,
    ) => journalDomainLogWarning?.call(tag, code, message, stack);

    operationQueue = customOperationQueue ?? SerialOperationQueue();
    sessionController = SessionController(
      sessionStore: sessionStore,
      accountSessionRepository: accountSessionRepository,
      reminderSettingsDirectWrites: reminderSettingsDirectWrites,
      chaoxingClient: chaoxingClient,
      widgetSnapshotService: widgetSnapshotService,
      nativeSharedPrefs: nativeSharedPrefs,
      backgroundReminderGateway: backgroundReminderGateway,
      personalFileService: personalFileService,
      manualAttachmentService: resolvedAttachments,
      backupService: backupService,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      operationQueue: operationQueue,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      warningLogger: forwardWarning,
    );
    syncController = SyncController(
      session: sessionController,
      courseworkRepository: courseworkRepository,
      personalStateRepository: personalStateRepository,
      syncMetadata: syncMetadata,
      deviceSettings: deviceSettings,
      chaoxingClient: chaoxingClient,
      backgroundReminderGateway: backgroundReminderGateway,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      appVersionCode: appVersionCode ?? AppVersion.code,
      operationQueue: operationQueue,
      mergePreviewAssignments: mergePreviewAssignments,
      warningLogger: forwardWarning,
    );
    reminderController = ReminderController(
      session: sessionController,
      reminderSettingsRepository: reminderSettingsRepository,
      reminderSettingsDirectWrites: reminderSettingsDirectWrites,
      deviceSettings: deviceSettings,
      notificationService: notificationService,
      widgetSnapshotService: widgetSnapshotService,
      backgroundReminderGateway: backgroundReminderGateway,
      cancelCampusDetails: cancelCampusDetails,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      backgroundSignalVersion: backgroundSignalVersion,
      reminderHistoryEnabled: reminderHistoryEnabled,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      operationQueue: operationQueue,
    );
    displayPreferencesController = DisplayPreferencesController(
      session: sessionController,
      deviceSettings: deviceSettings,
      widgetSnapshotService: widgetSnapshotService,
      clock: resolvedClock,
    );
    personalController = PersonalController(
      session: sessionController,
      personalStateRepository: personalStateRepository,
      personalStateDirectWrites: personalStateDirectWrites,
      courseworkRepository: courseworkRepository,
      accountSessionRepository: accountSessionRepository,
      manualAttachmentService: resolvedAttachments,
      backgroundReminderGateway: backgroundReminderGateway,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: resolvedClock,
      operationQueue: operationQueue,
      mergePreviewAssignments: mergePreviewAssignments,
      warningLogger: forwardWarning,
    );
    cloudSyncController = CloudSyncController(
      session: sessionController,
      cloudSyncRepository: cloudSyncRepository,
      personalStateRepository: personalStateRepository,
      accountSessionRepository: accountSessionRepository,
      sessionStore: sessionStore,
      cloudSyncTransport: cloudSyncTransport,
      cloudSettingsTransport: cloudSettingsTransport,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: resolvedClock,
      operationQueue: operationQueue,
      warningLogger: forwardWarning,
    );

    sessionController.bindHooks(_buildSessionHooks());
    syncController.bindHooks(_buildSyncHooks());
    reminderController.bindHooks(_buildReminderHooks());
    displayPreferencesController.bindHooks(_buildDisplayHooks());
    personalController.bindHooks(_buildPersonalHooks());
    cloudSyncController.bindHooks(_buildCloudSyncHooks());

    _syncFeedNotifier = ValueNotifier<SyncStatusSnapshot>(
      _buildSyncStatusSnapshot(),
    );
    _reminderFeedNotifier = ValueNotifier<ReminderScopeSnapshot>(
      _buildReminderScopeSnapshot(),
    );
    _homeFeedNotifier = ValueNotifier<HomeCourseworkSnapshot>(
      _buildHomeCourseworkSnapshot(),
    );
    _coursesFeedNotifier = ValueNotifier<CourseCatalogSnapshot>(
      _buildCourseCatalogSnapshot(),
    );
    _notebookFeedNotifier = ValueNotifier<ManualNotebookSnapshot>(
      _buildManualNotebookSnapshot(),
    );

    session = _SessionScopeAdapter(this);
    display = _DisplayScopeAdapter(this);
    sync = _SyncScopeAdapter(this);
    reminders = _ReminderScopeAdapter(this);
    cloudSync = _CloudSyncScopeAdapter(this);
    home = _HomeScopeAdapter(this);
    courses = _CourseCatalogScopeAdapter(this);
    notebook = _ManualNotebookScopeAdapter(this);

    operationQueue.isBusyListenable.addListener(_onOperationQueueBusyChanged);
  }

  final AccountSessionRepository accountSessionRepository;
  final VoidCallback? _onDisposeResources;

  late final SerialOperationQueue operationQueue;
  late final SessionController sessionController;
  late final SyncController syncController;
  late final ReminderController reminderController;
  late final DisplayPreferencesController displayPreferencesController;
  late final PersonalController personalController;
  late final CloudSyncController cloudSyncController;

  late final ValueNotifier<SyncStatusSnapshot> _syncFeedNotifier;
  late final ValueNotifier<ReminderScopeSnapshot> _reminderFeedNotifier;
  late final ValueNotifier<HomeCourseworkSnapshot> _homeFeedNotifier;
  late final ValueNotifier<CourseCatalogSnapshot> _coursesFeedNotifier;
  late final ValueNotifier<ManualNotebookSnapshot> _notebookFeedNotifier;

  @override
  late final SessionAuthActions session;
  @override
  late final DisplayPreferencesActions display;
  @override
  late final SyncStatusFeed sync;
  @override
  late final ReminderSettingsActions reminders;
  @override
  late final CloudSyncActions cloudSync;
  @override
  late final HomeCourseworkFeed home;
  @override
  late final CourseCatalogActions courses;
  @override
  late final ManualNotebookActions notebook;

  int _activeErrorSource = 0;
  int _homeRevision = 0;
  int _coursesRevision = 0;
  int _notebookRevision = 0;
  bool _pendingPersonalProjectionBump = false;
  bool _disposed = false;

  bool get isDisposed => _disposed || sessionController.isDisposed;

  // --- Root lifecycle & background isolate entry points ---
  Future<void> restoreSession() => sessionController.restoreSession();

  Future<void> refreshAssignments() => syncController.refreshAssignments();

  Future<BackgroundCheckResult> runBackgroundAutomaticCheck(
    BackgroundSyncTrigger trigger,
  ) => syncController.runBackgroundAutomaticCheckAndRecord(trigger);

  void cancelSynchronization() => syncController.cancelSynchronization();

  @visibleForTesting
  void replaceAssignmentsForTest(List<Assignment> assignments) {
    syncController.replaceAssignmentsForTest(assignments);
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceHiddenAssignmentsForTest(List<Assignment> assignments) {
    syncController.replaceHiddenAssignmentsForTest(assignments);
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceCoursesForTest(List<CourseRef> courses) {
    syncController.replaceCoursesForTest(courses);
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceChangesForTest(List<AssignmentChange> changes) {
    syncController.changes = changes;
    personalController.clearDerivedCaches();
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceSyncReportForTest(SyncReport report) {
    syncController.syncReport = report;
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceLastSyncAtForTest(DateTime? at) {
    syncController.replaceLastSyncAtForTest(at);
    _onDomainPublished(_DomainSource.sync);
  }

  @visibleForTesting
  void replaceHomeFiltersForTest(HomeFilters filters) {
    personalController.homeFilters = filters;
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceNotebookForTest(StudyNotebook notebook) {
    personalController.notebook = notebook;
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replacePersonalForTest(PersonalWorkspace personal) {
    personalController.personal = personal;
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceCourseworkStateForTest(LocalCourseworkState state) {
    personalController.setCourseworkStateFromSync(state);
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceCourseTermPreferencesForTest(CourseTermPreferences prefs) {
    personalController.replaceCourseTermPreferencesForTest(prefs);
    syncController.invalidateHomeDisplayIndex();
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replacePinnedAssignmentsForTest(PinnedAssignments pins) {
    personalController.replacePinnedAssignmentsForTest(pins);
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceUnfollowedCoursesForTest(Set<String> keys) {
    personalController.replaceUnfollowedCoursesForTest(keys);
    syncController.invalidateHomeDisplayIndex();
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceCourseNoticesForTest(CourseNoticeCollection notices) {
    personalController.setCourseNoticesFromSync(notices);
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceCourseChaptersForTest(CourseChapterCatalog chapters) {
    personalController.setCourseChaptersFromSync(chapters);
    _onDomainPublished(_DomainSource.personal);
  }

  @visibleForTesting
  void replaceDisplayForTest(DisplayPreferences display) {
    displayPreferencesController.display = display;
    _onDomainPublished(_DomainSource.display);
  }

  @visibleForTesting
  void publishForTest() {
    if (isDisposed) return;
    _homeRevision++;
    _coursesRevision++;
    _notebookRevision++;
    _syncFeedNotifier.value = _buildSyncStatusSnapshot();
    _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
    _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
    _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
    _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
  }

  // --- Cross-domain composite error & save-feedback formatting ---
  String? get _operationError => switch (_activeErrorSource) {
    1 => sessionController.errorMessage,
    2 => syncController.errorMessage,
    3 => reminderController.errorMessage,
    4 => personalController.errorMessage,
    _ => null,
  };

  String? get _combinedError {
    final messages = <String?>[
      _operationError,
      accountSessionRepository.recoveryWarning,
      ...reminderController.serviceWarnings,
      ...sessionController.recoveryWarnings,
    ].whereType<String>().where((s) => s.isNotEmpty).toSet();
    return messages.isEmpty ? null : messages.join('；');
  }

  bool get _hasWidgetWarningOnly => reminderController.hasWidgetWarningOnly(
    hasRecoveryWarnings: sessionController.recoveryWarnings.isNotEmpty,
    hasOperationError: _operationError != null,
    hasRepositoryRecoveryWarning:
        accountSessionRepository.recoveryWarning != null,
  );

  bool get _hasNonQuietServiceWarning =>
      reminderController.hasAnyWarningBuckets && !_hasWidgetWarningOnly;

  String _formatSaveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) {
    final mergedWarnings = <String>{
      if (accountSessionRepository.recoveryWarning != null)
        accountSessionRepository.recoveryWarning!,
      ...(warnings ?? reminderController.serviceWarnings),
    };
    return <String>[
      saved ? successMessage : failureMessage,
      ...mergedWarnings,
    ].join('；');
  }

  void _clearActiveOperationalError() {
    _activeErrorSource = 0;
  }

  void _updateErrorSource(int source, DomainError? next) {
    if (next != null) {
      _activeErrorSource = source;
    } else if (_activeErrorSource == source) {
      _activeErrorSource = 0;
    }
  }

  // --- Selective narrow feed updates ---
  SyncStatusSnapshot _buildSyncStatusSnapshot() => SyncStatusSnapshot(
    syncState: syncController.state,
    accountEpoch: sessionController.epoch,
    accountHash: sessionController.accountHash,
    isAuthenticated: sessionController.isAuthenticated,
    isLoading: operationQueue.isBusy,
    hasNonQuietServiceWarning: _hasNonQuietServiceWarning,
    hasWidgetWarningOnly: _hasWidgetWarningOnly,
    serviceWarnings: reminderController.serviceWarnings,
    recoveryWarning: accountSessionRepository.recoveryWarning,
    operationError: _operationError,
    error: _combinedError,
  );

  ReminderScopeSnapshot _buildReminderScopeSnapshot() => ReminderScopeSnapshot(
    settings: reminderController.settings,
    health: reminderController.health,
    accountEpoch: sessionController.epoch,
    accountHash: sessionController.accountHash,
    nativeSessionEpoch: sessionController.nativeSessionEpoch,
    isAuthenticated: sessionController.isAuthenticated,
    isLoading: operationQueue.isBusy,
    lastSyncAt: syncController.lastSyncAt,
    personal: personalController.personal,
    recoveryWarning: accountSessionRepository.recoveryWarning,
    operationError: _operationError,
    error: _combinedError,
  );

  HomeCourseworkSnapshot _buildHomeCourseworkSnapshot() =>
      HomeCourseworkSnapshot(
        revision: _homeRevision,
        accountEpoch: sessionController.epoch,
        account: sessionController.account,
        accountHash: sessionController.accountHash,
        isAuthenticated: sessionController.isAuthenticated,
        isLoading: operationQueue.isBusy,
        homeFilters: personalController.homeFilters,
        pinnedAssignments: personalController.pinnedAssignments,
        courseworkState: personalController.courseworkState,
        courseTermPreferences: personalController.courseTermPreferences,
        allowUrgentDeadlineNightBreakthrough:
            reminderController.allowUrgentDeadlineNightBreakthrough,
        homeSyncProgress: syncController.homeSyncProgress,
        pinSaveError: personalController.pinSaveErrorMessage,
        operationError: _operationError,
        error: _combinedError,
        recoveryWarning: accountSessionRepository.recoveryWarning,
        serviceWarnings: reminderController.serviceWarnings,
        manualSaveWarnings: reminderController.manualSaveWarnings,
      );

  CourseCatalogSnapshot _buildCourseCatalogSnapshot() => CourseCatalogSnapshot(
    revision: _coursesRevision,
    accountEpoch: sessionController.epoch,
    account: sessionController.account,
    accountHash: sessionController.accountHash,
    isAuthenticated: sessionController.isAuthenticated,
    isLoading: operationQueue.isBusy,
    courses: syncController.courses,
    unfollowedCourseKeys: personalController.unfollowedCourseKeys,
    courseTermPreferences: personalController.courseTermPreferences,
    courseNotices: personalController.courseNotices,
    courseChapters: personalController.courseChapters,
    operationError: _operationError,
    error: _combinedError,
  );

  ManualNotebookSnapshot _buildManualNotebookSnapshot() =>
      ManualNotebookSnapshot(
        revision: _notebookRevision,
        accountEpoch: sessionController.epoch,
        account: sessionController.account,
        accountHash: sessionController.accountHash,
        isAuthenticated: sessionController.isAuthenticated,
        isLoading: operationQueue.isBusy,
        notebook: personalController.notebook,
        personal: personalController.personal,
        pinnedAssignments: personalController.pinnedAssignments,
        allowUrgentDeadlineNightBreakthrough:
            reminderController.allowUrgentDeadlineNightBreakthrough,
        manualSaveWarnings: reminderController.manualSaveWarnings,
        serviceWarnings: reminderController.serviceWarnings,
        recoveryWarning: accountSessionRepository.recoveryWarning,
        pinSaveError: personalController.pinSaveErrorMessage,
        operationError: _operationError,
        error: _combinedError,
      );

  void _onOperationQueueBusyChanged() {
    if (isDisposed) return;
    _syncFeedNotifier.value = _buildSyncStatusSnapshot();
    _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
    _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
    _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
    _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
  }

  void _onDomainPublished(_DomainSource source) {
    if (isDisposed) return;
    switch (source) {
      case _DomainSource.session:
        _homeRevision++;
        _coursesRevision++;
        _notebookRevision++;
        _syncFeedNotifier.value = _buildSyncStatusSnapshot();
        _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
        _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
        _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
        _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
      case _DomainSource.sync:
        _homeRevision++;
        _coursesRevision++;
        _syncFeedNotifier.value = _buildSyncStatusSnapshot();
        _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
        _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
        _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
      case _DomainSource.personal:
        _homeRevision++;
        _coursesRevision++;
        _notebookRevision++;
        _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
        _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
        _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
        _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
        _syncFeedNotifier.value = _buildSyncStatusSnapshot();
      case _DomainSource.homeFilters:
        _homeRevision++;
        _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
      case _DomainSource.reminders:
        _reminderFeedNotifier.value = _buildReminderScopeSnapshot();
        _syncFeedNotifier.value = _buildSyncStatusSnapshot();
        _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
        _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
      case _DomainSource.display:
        // DisplayPreferencesController already updated displayListenable;
        // zero unrelated domain feeds rebuild.
        break;
      case _DomainSource.cloudSync:
        if (_pendingPersonalProjectionBump) {
          _pendingPersonalProjectionBump = false;
          _homeRevision++;
          _coursesRevision++;
          _notebookRevision++;
          _homeFeedNotifier.value = _buildHomeCourseworkSnapshot();
          _coursesFeedNotifier.value = _buildCourseCatalogSnapshot();
          _notebookFeedNotifier.value = _buildManualNotebookSnapshot();
        }
    }
    sessionController.notifyAuthIfChanged();
  }

  // --- 19-stage account restoration & reset ---
  void _resetAccountMemoryState({bool preserveQueuedPins = false}) {
    if (sessionController.reminderReplanAccountHash !=
        sessionController.accountHash) {
      sessionController.setReminderReplanAccountHash(null);
    }
    personalController.resetAccountMemoryState(
      preserveQueuedPins: preserveQueuedPins,
    );
    cloudSyncController.resetAccountMemoryState();
    sessionController.setJournalRestoreFailed(false);
    reminderController.resetAccountMemoryState();
    syncController.resetAccountMemoryState();
  }

  Future<void> _completePendingPinUnhideIntentIfAny(
    SessionSnapshot session, {
    required Future<bool> Function() canCommit,
    bool refreshDependents = false,
  }) async {
    final account = session.account;
    if (!session.authenticated || account == null || !await canCommit()) return;
    if (await accountSessionRepository.checkActiveScopeFence()) return;
    final intent = await accountSessionRepository.readPendingPinReconcileIntent(
      account,
    );
    if (intent == null || intent.unhidePinKeys.isEmpty) return;
    final hiddenAssignments = await syncController.courseworkRepository
        .loadHiddenAssignments();
    final targetIds = <String>{
      for (final assignment in hiddenAssignments)
        if (intent.unhidePinKeys.contains(assignment.id) ||
            AssignmentPersonalStateCoordinator.pinAliases(
              assignment,
            ).any(intent.unhidePinKeys.contains))
          assignment.id,
    };
    if (targetIds.isNotEmpty) {
      await syncController.courseworkRepository.updateCompletionMany(
        targetIds,
        false,
        canCommit: canCommit,
      );
    }
    if (!await canCommit() || !sessionController.isSessionCurrent(session)) {
      return;
    }
    await syncController.reloadJournal(updateDependents: false);
    if (!await canCommit() || !sessionController.isSessionCurrent(session)) {
      return;
    }
    await accountSessionRepository.clearPendingPinUnhideKeys(
      account,
      canCommit: canCommit,
    );
    if (refreshDependents && sessionController.isSessionCurrent(session)) {
      await reminderController.afterAssignmentsChanged();
    }
  }

  Future<AccountRestoreOutcome> _restoreAccountData({
    PendingCloudPublication? pendingPublication,
    bool afterBackupImport = false,
    bool deviceGlobalOnly = false,
  }) async {
    _resetAccountMemoryState(
      preserveQueuedPins:
          pendingPublication != null &&
          pendingPublication.accountHash == sessionController.accountHash,
    );
    cloudSyncController.setPendingPublication(pendingPublication);
    var stageNumber = 0;
    var allCriticalRead = true;
    Future<bool> stage(
      String name,
      Future<void> Function() action, {
      bool critical = false,
    }) async {
      stageNumber++;
      final recoveryRevision =
          accountSessionRepository.accountReloadRecoveryRevision;
      try {
        await action();
        if (critical &&
            afterBackupImport &&
            accountSessionRepository.accountReloadRecoveryRevision !=
                recoveryRevision) {
          allCriticalRead = false;
          return false;
        }
        return true;
      } on Object catch (error) {
        if (critical) allCriticalRead = false;
        debugPrint(
          '[JournalControllers] restoreStage$stageNumber: ${error.runtimeType}',
        );
        sessionController.addRecoveryWarning('$name恢复未完成，请重新同步或保存设置');
        return false;
      }
    }

    Future<bool> requiredStage(String name, Future<void> Function() action) =>
        stage(name, action, critical: true);

    await stage(
      '通知隐私',
      () => reminderController.restorePrivacyStage(
        deviceGlobalOnly: deviceGlobalOnly,
        onPrivacyCleanupWarning: sessionController.addRecoveryWarning,
      ),
    );
    await stage(
      '显示设置',
      displayPreferencesController.restoreDisplayPreferencesStage,
    );
    if (deviceGlobalOnly) {
      return AccountRestoreOutcome.allFailed;
    }
    await stage('首页筛选', personalController.restoreHomeFiltersStage);
    await requiredStage(
      '置顶课业',
      personalController.restorePinnedAssignmentsStage,
    );
    await requiredStage(
      '个人课业状态',
      personalController.restoreCourseworkStateStage,
    );
    await requiredStage(
      '课程学期设置',
      personalController.restoreCourseTermPreferencesStage,
    );
    final reminderSettingsRead = await stage(
      '提醒设置',
      reminderController.restoreReminderSettingsStage,
    );
    final backgroundSettingsRead = await stage('自动同步设置', () async {
      await reminderController.restoreBackgroundCheckSettingsStage();
      await syncController.reloadServerBackoffDuringRestore();
    });
    reminderController.markRestoreSettingsHealth(
      reminderSettingsRead: reminderSettingsRead,
      backgroundSettingsRead: backgroundSettingsRead,
    );
    await stage('同步记录', syncController.restoreSyncMetadataStage);
    await stage('课程关注', personalController.restoreUnfollowedCoursesStage);
    await requiredStage('课程资料', syncController.restoreCoursesStage);
    await requiredStage(
      '个人计划与记录',
      personalController.restorePersonalWorkspaceStage,
    );
    final notebookRead = await requiredStage(
      '个人待办与学期归档',
      personalController.restoreNotebookStage,
    );
    await requiredStage('待办云同步', cloudSyncController.restoreCloudSyncStage);
    await stage('置顶解隐对账', () async {
      final session = sessionController.captureSnapshot();
      if (!session.authenticated || session.account == null) return;
      await _completePendingPinUnhideIntentIfAny(
        session,
        canCommit: sessionController.scopedWriteGateFor(session),
        refreshDependents: false,
      );
    });
    await stage('课程通知', personalController.restoreCourseNoticesStage);
    await stage('章节进度', personalController.restoreCourseChaptersStage);
    final journalRevisionBefore =
        accountSessionRepository.accountReloadRecoveryRevision;
    final journalRead = await requiredStage('作业记录', () async {
      await syncController.restoreJournalStage(updateDependents: false);
    });
    if (accountSessionRepository.accountReloadRecoveryRevision !=
        journalRevisionBefore) {
      sessionController.setJournalRestoreFailed(true);
    }
    await stage('作业变化', syncController.restoreAssignmentChangesStage);
    await stage(
      '时间变更确认状态',
      personalController.restoreAcknowledgedDeadlineChangesStage,
    );
    await sessionController.purgeLegacyHistoricalSweepKeysIfAuthenticated();
    final dataHealthy =
        allCriticalRead &&
        !sessionController.journalRestoreFailed &&
        (afterBackupImport ||
            !accountSessionRepository.accountReloadDataNeedsRecovery);
    var backgroundControlsReconciled = false;
    if (pendingPublication == null &&
        dataHealthy &&
        journalRead &&
        !sessionController.journalRestoreFailed) {
      final updateAssignmentReminders =
          reminderSettingsRead && backgroundSettingsRead;
      final completed = await reminderController.afterAssignmentsChanged(
        updateAssignmentReminders: updateAssignmentReminders,
        updateSummary: reminderSettingsRead,
        updateManual: notebookRead,
        updateWidget: true,
      );
      backgroundControlsReconciled =
          completed &&
          updateAssignmentReminders &&
          !reminderController.notificationPrivacyPending &&
          sessionController.isAuthenticated;
    }
    return AccountRestoreOutcome(
      allCriticalRead: allCriticalRead,
      reminderSettingsRead: reminderSettingsRead,
      backgroundSettingsRead: backgroundSettingsRead,
      notebookRead: notebookRead,
      journalRead: journalRead,
      dataHealthy: dataHealthy,
      backgroundControlsReconciled: backgroundControlsReconciled,
    );
  }

  // --- Collaboration hook wiring ---
  DisplayPreferencesCollaborationHooks _buildDisplayHooks() =>
      DisplayPreferencesCollaborationHooks(
        readCourseworkState: () => personalController.courseworkState,
        readTermCatalog: () => personalController.termCatalog,
        readCourseAssignments: () => personalController.courseAssignments,
        syncWidgetThemeOnRestore: reminderController.syncWidgetThemeOnRestore,
        syncWidgetThemeOnDisplayChange:
            reminderController.syncWidgetThemeOnDisplayChange,
        onPublish: () => _onDomainPublished(_DomainSource.display),
      );

  PersonalCollaborationHooks _buildPersonalHooks() =>
      PersonalCollaborationHooks(
        readIsAuthenticated: () => sessionController.isAuthenticated,
        readAccount: () => sessionController.account,
        readAccountEpoch: () => sessionController.epoch,
        readCourses: () => syncController.courses,
        readVisibleRawAssignments: () => syncController.rawAssignments,
        readHiddenRawAssignments: () => syncController.rawHiddenAssignments,
        readHomePreviewAssignments: () =>
            syncController.rawHomePreviewAssignments,
        readVisibleAssignments: () => syncController.visibleAssignments,
        readHomeCatalogAssignments: () => syncController.homeCatalogAssignments,
        readChanges: () => syncController.changes,
        followsCourse: personalController.follows,
        isCourseActive: personalController.isCourseActive,
        readTermCatalog: () => personalController.termCatalog,
        readLocalRecordGroups: () => personalController.localRecordGroups,
        readCourseworkGroups: () => personalController.courseworkGroups,
        readStatsAssignments: () => personalController.statsAssignments,
        readHiddenCourseworkGroups: () =>
            personalController.hiddenCourseworkGroups,
        courseworkEntryFor: personalController.courseworkEntryFor,
        isLocallyCompleted: personalController.isLocallyCompleted,
        isEffectivelyCompleted: personalController.isEffectivelyCompleted,
        latestDeadlineChangeFor: personalController.latestDeadlineChangeFor,
        canTogglePin: personalController.canTogglePin,
        canToggleManualPin: personalController.canToggleManualPin,
        findAssignment: personalController.findAssignment,
        findAnyAssignment: personalController.findAnyAssignment,
        newManualEntryId: personalController.newManualEntryId,
        invokeSaveHomeFilters: personalController.saveHomeFilters,
        invalidateHomeDisplayIndex: syncController.invalidateHomeDisplayIndex,
        reloadJournal: () => syncController.reloadJournal(),
        republishCloudStateIfPending:
            cloudSyncController.republishCloudStateIfPending,
        completePendingPinUnhideIntent: _completePendingPinUnhideIntentIfAny,
        readCloudSettings: () => cloudSyncController.cloudSettings,
        onTrackedNotebookCloudSettingsUpdated:
            cloudSyncController.applyTrackedNotebookSettings,
        scheduleCloudEdit: cloudSyncController.scheduleCloudEdit,
        syncedCourseworkKeys: cloudSyncController.syncedCourseworkKeys,
        courseworkAliasConflictsForSession:
            sessionController.courseworkAliasConflictsForSession,
        addRecoveryWarning: sessionController.addRecoveryWarning,
        markReminderMutationPending:
            reminderController.markReminderMutationPending,
        afterAssignmentsChanged:
            ({
              updateAssignmentReminders = true,
              updateSummary = true,
              updateManual = true,
              updateWidget = true,
            }) => reminderController.afterAssignmentsChanged(
              updateAssignmentReminders: updateAssignmentReminders,
              updateSummary: updateSummary,
              updateManual: updateManual,
              updateWidget: updateWidget,
            ),
        recordManualCancellationOutcomes:
            reminderController.recordManualCancellationOutcomes,
        onPersonalErrorUpdated: (next) => _updateErrorSource(4, next),
        onQueuedOperationStart: _clearActiveOperationalError,
        onQueuedOperationFinally:
            syncController.clearActiveSyncAndPreviewOnQueueFinally,
        onPublish: () => _onDomainPublished(_DomainSource.personal),
        onHomeFiltersPublished: () =>
            _onDomainPublished(_DomainSource.homeFilters),
      );

  CloudSyncCollaborationHooks _buildCloudSyncHooks() =>
      CloudSyncCollaborationHooks(
        readNotebook: () => personalController.notebook,
        readLocalRecordGroups: () => personalController.localRecordGroups,
        readAllAccountAssignments: () => <Assignment>[
          ...syncController.rawAssignments,
          ...syncController.rawHiddenAssignments,
        ],
        readCourseworkState: () => personalController.courseworkState,
        readCourseTermPreferences: () =>
            personalController.courseTermPreferences,
        readPinsNeedSave: () => personalController.pinsNeedSave,
        savePendingPinsForCloudSettings:
            personalController.savePendingPinsForCloudSettings,
        reconcileCourseworkState: personalController.reconcileCourseworkState,
        completePendingPinUnhideIntent: _completePendingPinUnhideIntentIfAny,
        applyCommittedNotebook: (next) {
          personalController.applyCommittedCloudNotebook(next);
          _pendingPersonalProjectionBump = true;
        },
        applyCommittedCloudSettings:
            ({required pins, required coursework, courses}) {
              personalController.applyCommittedCloudSettings(
                pins: pins,
                coursework: coursework,
                courses: courses,
              );
              _pendingPersonalProjectionBump = true;
            },
        applyPublishedCloudState:
            ({
              required pins,
              required courses,
              required coursework,
              required notebook,
            }) {
              personalController.applyPublishedCloudState(
                pins: pins,
                courses: courses,
                coursework: coursework,
                notebook: notebook,
              );
              _pendingPersonalProjectionBump = true;
            },
        restoreAccountDataForPendingPublication:
            (pending, {required afterBackupImport}) async =>
                (await _restoreAccountData(
                  pendingPublication: pending,
                  afterBackupImport: afterBackupImport,
                )).dataHealthy,
        afterManualNotebookSaved: personalController.afterManualNotebookSaved,
        afterAssignmentsChanged: () =>
            reminderController.afterAssignmentsChanged(),
        markReminderMutationPending:
            reminderController.markReminderMutationPending,
        readReminderReplanAccountHash: () =>
            sessionController.reminderReplanAccountHash,
        setReminderReplanAccountHash:
            sessionController.setReminderReplanAccountHash,
        courseworkAliasConflictsForSession:
            sessionController.courseworkAliasConflictsForSession,
        addRecoveryWarning: sessionController.addRecoveryWarning,
        addServiceWarning: reminderController.addServiceWarning,
        onPublish: () => _onDomainPublished(_DomainSource.cloudSync),
      );

  SyncCollaborationHooks _buildSyncHooks() => SyncCollaborationHooks(
    refreshChaoxingSession: ({syncOperation}) =>
        sessionController.refreshChaoxingSession(syncOperation: syncOperation),
    needsProfileRecovery: () => sessionController.needsProfileRecovery,
    setNeedsProfileRecovery: sessionController.setNeedsProfileRecovery,
    setJournalRestoreFailed: sessionController.setJournalRestoreFailed,
    addRecoveryWarning: sessionController.addRecoveryWarning,
    readRepublishInFlight: () => cloudSyncController.republishInFlight,
    republishCloudStateIfPending:
        cloudSyncController.republishCloudStateIfPending,
    checkActiveScopeFence: accountSessionRepository.checkActiveScopeFence,
    acknowledgeObservedPinKeys:
        accountSessionRepository.acknowledgeObservedPinKeys,
    readCourseNotices: () => personalController.courseNotices,
    writeCourseNotices: personalController.setCourseNoticesFromSync,
    readCourseChapters: () => personalController.courseChapters,
    writeCourseChapters: personalController.setCourseChaptersFromSync,
    readCourseworkState: () => personalController.courseworkState,
    writeCourseworkState: personalController.setCourseworkStateFromSync,
    reconcileCourseworkState: personalController.reconcileCourseworkState,
    readCourseTermPreferences: () => personalController.courseTermPreferences,
    readUnfollowedCourses: () => personalController.unfollowedCourseKeys,
    followsCourse: personalController.follows,
    isCourseActive: personalController.isCourseActive,
    findVisibleAssignment: personalController.findAssignment,
    readCourseAssignments: () => personalController.courseAssignments,
    isPreScopedCourseAssignments:
        personalController.isPreScopedCourseAssignments,
    readHomeCatalogAssignments: () => syncController.homeCatalogAssignments,
    readHomeDisplayIndex: () => syncController.homeDisplayIndex,
    readAccountEpoch: () => sessionController.epoch,
    invokeReconcileExternalSyncState: syncController.reconcileExternalSyncState,
    onDerivedCachesInvalidated: personalController.clearDerivedCaches,
    readBackgroundCheckSettings: () =>
        reminderController.backgroundCheckSettings,
    markReminderMutationPending: reminderController.markReminderMutationPending,
    afterAssignmentsChanged:
        ({
          completeSync = false,
          detectNewAssignments = false,
          syncCompleted = false,
          allowSourceBaselineUpdate = true,
          syncFailure,
          completedAt,
        }) => reminderController.afterAssignmentsChanged(
          completeSync: completeSync,
          detectNewAssignments: detectNewAssignments,
          syncCompleted: syncCompleted,
          allowSourceBaselineUpdate: allowSourceBaselineUpdate,
          syncFailure: syncFailure,
          completedAt: completedAt,
        ),
    reconcileBackgroundControls: ({now}) =>
        reminderController.reconcileBackgroundControls(now: now),
    recordBackgroundCheckObservation:
        reminderController.recordBackgroundCheckObservation,
    setBackgroundWarning: reminderController.setBackgroundWarning,
    hasAnyWarningBuckets: () => reminderController.hasAnyWarningBuckets,
    hasWidgetWarningOnly: () => _hasWidgetWarningOnly,
    onSyncErrorUpdated: (next) => _updateErrorSource(2, next),
    onQueuedOperationStart: _clearActiveOperationalError,
    onPublish: () => _onDomainPublished(_DomainSource.sync),
  );

  SessionCollaborationHooks _buildSessionHooks() => SessionCollaborationHooks(
    isSyncOperationActive: syncController.isSyncOperationActive,
    clearServiceWarnings: reminderController.clearServiceWarnings,
    addServiceWarning: reminderController.addServiceWarning,
    readServiceWarnings: () => reminderController.serviceWarnings,
    prepareReminderHistorySession:
        reminderController.prepareReminderHistorySession,
    clearReminderHistorySessionState:
        reminderController.clearReminderHistorySessionState,
    retireReminderHistoryBeforeLogout:
        reminderController.retireReminderHistoryBeforeLogout,
    restoreAccountData: ({afterBackupImport = false}) async =>
        (await _restoreAccountData(
          afterBackupImport: afterBackupImport,
        )).dataHealthy,
    restoreAccountDataWithOutcome:
        ({afterBackupImport = false, deviceGlobalOnly = false}) =>
            _restoreAccountData(
              afterBackupImport: afterBackupImport,
              deviceGlobalOnly: deviceGlobalOnly,
            ),
    resetAccountMemoryState: _resetAccountMemoryState,
    onAccountRestoreFailed: () async {
      syncController.clearAssignmentsOnRestoreFailure();
      await reminderController.clearWidgetOnAccountRestoreFailed();
    },
    afterSessionRestoredWithOutcome: (outcome, fenced) async {
      final auth = sessionController.isAuthenticated;
      if (!fenced &&
          (!auth ||
              (!outcome.backgroundControlsReconciled &&
                  outcome.dataHealthy &&
                  outcome.allCriticalRead &&
                  outcome.backgroundSettingsRead &&
                  outcome.reminderSettingsRead))) {
        await reminderController.reconcileBackgroundControls();
      }
      if (auth && !fenced && outcome.dataHealthy && outcome.allCriticalRead) {
        await syncController.syncLaunchVersionMarker();
      }
      if (auth &&
          !fenced &&
          outcome.dataHealthy &&
          outcome.allCriticalRead &&
          outcome.reminderSettingsRead &&
          outcome.notebookRead &&
          outcome.journalRead &&
          !sessionController.journalRestoreFailed) {
        final legacyAssignmentVerified = await reminderController
            .maybeMigrateLegacyAssignmentSchedules();
        await reminderController.maybeMigrateLegacyManualSchedules(
          legacyAssignmentVerified: legacyAssignmentVerified,
        );
      }
    },
    cancelPrivateNotifications: () =>
        reminderController.cancelPrivateNotifications(),
    clearWidgetForAccountTransition:
        reminderController.clearWidgetForAccountTransition,
    readWidgetRange: () => displayPreferencesController.display.widgetRange,
    onLoginStarting: () {
      syncController.handleLoginStarting();
      reminderController.handleLoginStarting();
      personalController.handleLoginStarting();
    },
    deferRestoreToPendingCloudPublication:
        cloudSyncController.deferRestoreToPendingCloudPublication,
    hasPendingCloudPublication: () =>
        cloudSyncController.hasPendingCloudPublication,
    republishCloudStateIfPending:
        cloudSyncController.republishCloudStateIfPending,
    hasLocalAssignments: () => syncController.hasLocalAssignments,
    afterLoginCommittedWithOutcome: (outcome, fenced) async {
      if (fenced) return;
      syncController.setPendingVersionUpgradeRefresh(false);
      if (outcome.dataHealthy && outcome.allCriticalRead) {
        await syncController.markCurrentAppVersionLaunched();
      }
      if (!outcome.backgroundControlsReconciled &&
          outcome.dataHealthy &&
          outcome.allCriticalRead &&
          outcome.backgroundSettingsRead &&
          outcome.reminderSettingsRead) {
        await reminderController.reconcileBackgroundControls();
      }
      if (outcome.dataHealthy &&
          outcome.allCriticalRead &&
          outcome.reminderSettingsRead &&
          outcome.notebookRead &&
          outcome.journalRead &&
          !sessionController.journalRestoreFailed) {
        await reminderController.maybeMigrateLegacyManualSchedules();
      }
    },
    startPostLoginSync:
        ({
          required scope,
          required preferIncrementalDetails,
          required loginTiming,
          required initialAllTerms,
        }) => syncController.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.manual,
          skipTaskEngineProbe: true,
          scope: scope,
          preferIncrementalDetails: preferIncrementalDetails,
          loginTiming: loginTiming,
          initialAllTerms: initialAllTerms,
        ),
    shouldSkipPostLoginProfileHydration: () =>
        syncController.shouldSkipPostLoginProfileHydration,
    afterAssignmentsChanged: ({updateWidget = true}) =>
        reminderController.afterAssignmentsChanged(updateWidget: updateWidget),
    markReminderMutationPending: reminderController.markReminderMutationPending,
    syncedCourseworkKeys: cloudSyncController.syncedCourseworkKeys,
    readCurrentNotebook: () => personalController.notebook,
    markCloudPublication: cloudSyncController.markCloudPublication,
    clearReturnCheckAfterBackupRestore: () {
      syncController.returnCheckTracker.clearAfterBackupRestore();
      syncController.syncStateNotifierOnly();
    },
    onLogoutImmediateReset: () {
      cloudSyncController.handleLogoutImmediateReset();
      personalController.handleLogoutImmediateReset();
      syncController.handleLogoutImmediateReset();
      reminderController.handleLogoutImmediateReset();
    },
    recordFailedNativeLogoutCleanup:
        reminderController.recordFailedNativeLogoutCleanup,
    markPrivacyCleanupPending: reminderController.markPrivacyCleanupPending,
    hasPendingNativeCleanupAccounts: () =>
        reminderController.hasPendingNativeCleanupAccounts,
    reconcileBackgroundControls: reminderController.reconcileBackgroundControls,
    onCloudCheckpointRecoveryCleared:
        cloudSyncController.handleCloudCheckpointRecoveryCleared,
    onSessionErrorUpdated: (next) => _updateErrorSource(1, next),
    onQueuedOperationStart: _clearActiveOperationalError,
    onQueuedOperationFinally:
        syncController.clearActiveSyncAndPreviewOnQueueFinally,
    onPublish: () => _onDomainPublished(_DomainSource.session),
  );

  ReminderCollaborationHooks _buildReminderHooks() =>
      ReminderCollaborationHooks(
        republishCloudStateIfPending:
            cloudSyncController.republishCloudStateIfPending,
        prunePins: personalController.prunePins,
        readCourseAssignments: () => personalController.courseAssignments,
        readAllAccountAssignments: () => <Assignment>[
          ...syncController.rawAssignments,
          ...syncController.rawHiddenAssignments,
        ],
        readEffectiveHiddenAssignmentIds:
            personalController.effectiveHiddenAssignmentIds,
        readUnfollowedCourseKeys: () => personalController.unfollowedCourseKeys,
        readCourseworkState: () => personalController.courseworkState,
        readDailyPlanAssignmentLookup: () =>
            personalController.dailyPlanAssignmentLookup,
        readPersonalWorkspace: () => personalController.personal,
        readNotebook: () => personalController.notebook,
        readDisplayPreferences: () => displayPreferencesController.display,
        readTermCatalog: () => personalController.termCatalog,
        readLastSyncAt: () => syncController.rawLastSyncAt,
        readCompletedSyncSourceResults: () =>
            syncController.lastSyncSourceResults.isNotEmpty
            ? syncController.lastSyncSourceResults
            : syncController.chaoxingClient.sourceResults,
        courseworkGroupFor: personalController.courseworkGroupFor,
        findAssignment: personalController.findAssignment,
        inspectReminderSubjects: reminderController.inspectReminderSubjects,
        nextBackgroundTarget: syncController.nextBackgroundTarget,
        onReminderErrorUpdated: (next) => _updateErrorSource(3, next),
        onQueuedOperationStart: _clearActiveOperationalError,
        onQueuedOperationFinally:
            syncController.clearActiveSyncAndPreviewOnQueueFinally,
        onPublish: () => _onDomainPublished(_DomainSource.reminders),
      );

  Map<String, String> get _knownCourseNamesByKey => <String, String>{
    for (final course in syncController.chaoxingClient.courses)
      '${course.courseId}:${course.clazzId}': course.courseName,
    for (final course in syncController.courses) course.key: course.name,
    for (final assignment in personalController.courseAssignments)
      if (assignment.courseKey case final key?) key: assignment.courseName,
  };

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    operationQueue.isBusyListenable.removeListener(
      _onOperationQueueBusyChanged,
    );
    sessionController.markDisposing();
    syncController.markDisposing();
    reminderController.markDisposing();
    displayPreferencesController.markDisposing();
    personalController.markDisposing();
    cloudSyncController.markDisposing();
    cloudSyncController.cancelForegroundCloudRequest();
    syncController.cancelForDispose();
    _onDisposeResources?.call();
    _syncFeedNotifier.dispose();
    _reminderFeedNotifier.dispose();
    _homeFeedNotifier.dispose();
    _coursesFeedNotifier.dispose();
    _notebookFeedNotifier.dispose();
    cloudSyncController.dispose();
    personalController.dispose();
    displayPreferencesController.dispose();
    reminderController.dispose();
    syncController.dispose();
    sessionController.dispose();
    operationQueue.dispose();
  }
}

class _SessionScopeAdapter implements SessionAuthActions {
  const _SessionScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<SessionContext> get contextListenable =>
      _root.sessionController.contextListenable;
  @override
  ValueListenable<bool> get isBusyListenable =>
      _root.operationQueue.isBusyListenable;
  @override
  Listenable get authListenable => _root.sessionController.authListenable;
  @override
  SessionContext get context => _root.sessionController.context;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get agreementAccepted => _root.sessionController.agreementAccepted;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  int get nativeSessionEpoch => _root.sessionController.nativeSessionEpoch;
  @override
  String get profileDisplayName =>
      _root.sessionController.context.profileDisplayName;
  @override
  String? get profileAvatarUrl => _root.sessionController.avatarUrl;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      _root.sessionController.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy =>
      _root.sessionController.hasUnverifiedCheckpointCopy;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      _root.sessionController.cloudCheckpointRecoveryFingerprint;

  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) => _root.sessionController.loginChaoxing(
    account: account,
    password: password,
    agreementAccepted: agreementAccepted,
  );

  @override
  Future<void> logout() => _root.sessionController.logout();

  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      _root.sessionController.createBackupSnapshot(account);

  @override
  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      _root.sessionController.validateBackupOwner(snapshot, account);

  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) =>
      _root.sessionController.restoreLocalBackup(snapshot);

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

class _DisplayScopeAdapter implements DisplayPreferencesActions {
  const _DisplayScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _root.displayPreferencesController.displayListenable;
  @override
  DisplayPreferences get display => _root.displayPreferencesController.display;
  @override
  Future<String?> loadIgnoredUpdateVersion() => _root
      .displayPreferencesController
      .deviceSettings
      .loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) => _root
      .displayPreferencesController
      .deviceSettings
      .saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) =>
      _root.displayPreferencesController.saveDisplay(next);
}

class _SyncScopeAdapter implements SyncStatusFeed {
  const _SyncScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _root._syncFeedNotifier;
  @override
  SyncStatusSnapshot get snapshot => _root._syncFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  SyncReport get syncReport => _root.syncController.syncReport;
  @override
  String get syncSummary => _root.syncController.syncSummary;
  @override
  DateTime? get lastSyncAt => _root.syncController.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync =>
      _root.syncController.hadCacheBeforeLastSync;
  @override
  bool get isChapterSyncing => _root.syncController.isChapterSyncing;
  @override
  String? get chapterSyncProgressText =>
      _root.syncController.chapterSyncProgressText;
  @override
  List<AssignmentChange> get changes => _root.syncController.changes;
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      _root.syncController.lastQuickRefreshDiscovery;
  @override
  String? get returnCheckMessage => _root.syncController.returnCheckMessage;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      _root.syncController.pendingReturnConfirmation;
  @override
  bool get hasNonQuietServiceWarning => _root._hasNonQuietServiceWarning;
  @override
  bool get hasWidgetWarningOnly => _root._hasWidgetWarningOnly;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  SyncDiagnostics get syncDiagnostics => _root.syncController.syncDiagnostics;
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => _root.syncController.syncRequestTimings;
  @override
  Map<String, String> get knownCourseNamesByKey => _root._knownCourseNamesByKey;
  @override
  String exportSanitizedSyncDiagnostics() =>
      _root.syncController.exportSanitizedSyncDiagnostics();
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      _root.syncController.consumeReturnCheckConfirmation();
  @override
  void beginAssignmentVisit(String id) =>
      _root.syncController.beginAssignmentVisit(id);
  @override
  void cancelAssignmentVisit(String id) =>
      _root.syncController.cancelAssignmentVisit(id);
  @override
  void markAssignmentVisitLeftApp() =>
      _root.syncController.markAssignmentVisitLeftApp();
  @override
  void dismissReturnCheck() => _root.syncController.dismissReturnCheck();
  @override
  Future<void> checkReturnedAssignment() =>
      _root.syncController.checkReturnedAssignment();
  @override
  Future<bool> runDueAutoSync({DateTime? now}) =>
      _root.syncController.runDueAutoSync(now: now);
  @override
  void cancelSynchronization() => _root.syncController.cancelSynchronization();
  @override
  Future<void> syncAssignments() => _root.syncController.syncAssignments();
  @override
  Future<void> syncDeepCheck() => _root.syncController.syncDeepCheck();
  @override
  Future<void> syncAllTerms() => _root.syncController.syncAllTerms();
  @override
  Future<void> refreshSingleCourse(String courseKey) =>
      _root.syncController.refreshSingleCourse(courseKey);
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      _root.syncController.syncTargetedCourses(courseKeys);
  @override
  Future<void> retryLastSyncAfterVerification() =>
      _root.syncController.retryLastSyncAfterVerification();
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) => _root
      .syncController
      .verifySessionInBrowser(courseInspection: courseInspection);
  @override
  Future<bool> syncCourseChapters({String? courseKey}) =>
      _root.syncController.syncCourseChapters(courseKey: courseKey);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.personalController.findAnyAssignment(assignmentId);
}

class _ReminderScopeAdapter implements ReminderSettingsActions {
  const _ReminderScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable =>
      _root._reminderFeedNotifier;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _root.reminderController.settingsListenable;
  @override
  ValueListenable<ReminderHealthView> get healthListenable =>
      _root.reminderController.healthListenable;
  @override
  ReminderScopeSnapshot get snapshot => _root._reminderFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  int get nativeSessionEpoch => _root.sessionController.nativeSessionEpoch;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  int get reminderHistoryGeneration =>
      _root.reminderController.reminderHistoryGeneration;
  @override
  List<int> get reminderOffsetsMinutes =>
      _root.reminderController.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId =>
      _root.reminderController.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel =>
      _root.reminderController.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel =>
      _root.reminderController.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => _root.reminderController.notificationDetails;
  @override
  bool get notificationPrivacyPending =>
      _root.reminderController.notificationPrivacyPending;
  @override
  int get campusPrivacyCleanupRevision =>
      _root.reminderController.campusPrivacyCleanupRevision;
  @override
  bool get backgroundCheckEnabled =>
      _root.reminderController.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes =>
      _root.reminderController.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes =>
      _root.reminderController.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled =>
      _root.reminderController.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled =>
      _root.reminderController.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => _root.reminderController.backgroundWarning;
  @override
  DateTime? get nextBackgroundCheckAt =>
      _root.reminderController.nextBackgroundCheckAt;
  @override
  DateTime? get lastSyncAt => _root.syncController.lastSyncAt;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  StudyNotebook get notebook => _root.personalController.notebook;

  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) =>
      _root.reminderController.saveReminderRule(offsetsMinutes);
  @override
  Future<void> saveNotificationDetails(bool value) =>
      _root.reminderController.saveNotificationDetails(value);
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      _root.reminderController.saveBackgroundCheckEnabled(enabled);
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      _root.reminderController.saveBackgroundCheckIntervalMinutes(minutes);
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      _root.reminderController.saveNotificationListenerEnabled(enabled);
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      _root.reminderController.saveNewAssignmentReminderEnabled(enabled);
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) => _root
      .reminderController
      .saveAllowUrgentDeadlineNightBreakthrough(enabled);
  @override
  Future<bool> saveDeadlineChannelId(String channelId) =>
      _root.reminderController.saveDeadlineChannelId(channelId);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => _root.reminderController.sendTestDeadlineNotification(
    delayMillis: delayMillis,
  );
  @override
  Future<bool> showTestManualNotification({Duration delay = Duration.zero}) =>
      _root.reminderController.showTestManualNotification(delay: delay);
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() =>
      _root.reminderController.previewNotificationChime();
  @override
  Future<ReminderHealth> inspectNotificationHealth() =>
      _root.reminderController.inspectNotificationHealth();
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      _root.reminderController.inspectBackgroundReminderHealth();
  @override
  Future<bool> requestNotificationsPermission() =>
      _root.reminderController.requestNotificationsPermission();
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => _root.reminderController.loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => _root.reminderController.explainReminder(kind: kind, id: id);
  @override
  Future<void> retryReminderRecovery() =>
      _root.reminderController.retryReminderRecovery();
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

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

class _HomeScopeAdapter implements HomeCourseworkFeed {
  const _HomeScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable =>
      _root._homeFeedNotifier;
  @override
  HomeCourseworkSnapshot get snapshot => _root._homeFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  String? get pinSaveError => _root.personalController.pinSaveErrorMessage;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  List<String> get manualSaveWarnings =>
      _root.reminderController.manualSaveWarnings;

  @override
  List<Assignment> get assignments => _root.syncController.assignments;
  @override
  List<Assignment> get visibleAssignments =>
      _root.syncController.visibleAssignments;
  @override
  List<Assignment> get hiddenAssignments =>
      _root.syncController.hiddenAssignments;
  @override
  List<Assignment> get courseAssignments =>
      _root.personalController.courseAssignments;
  @override
  List<Assignment> get statsAssignments =>
      _root.personalController.statsAssignments;
  @override
  List<Assignment> get homeDisplayAssignments =>
      _root.syncController.homeDisplayAssignments;
  @override
  List<Assignment> get homeCatalogAssignments =>
      _root.syncController.homeCatalogAssignments;
  @override
  AssignmentDisplayIndex get homeDisplayIndex =>
      _root.syncController.homeDisplayIndex;
  @override
  AssignmentSyncProgress? get homeSyncProgress =>
      _root.syncController.homeSyncProgress;
  @override
  List<CourseworkGroup> get localRecordGroups =>
      _root.personalController.localRecordGroups;
  @override
  List<CourseworkGroup> get courseworkGroups =>
      _root.personalController.courseworkGroups;
  @override
  List<CourseworkGroup> get hiddenCourseworkGroups =>
      _root.personalController.hiddenCourseworkGroups;
  @override
  List<CourseworkGroup> get localCourseTaskGroups =>
      _root.personalController.localCourseTaskGroups;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  CourseTermCatalog get termCatalog => _root.personalController.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      _root.personalController.courseTermPreferences;
  @override
  HomeFilters get homeFilters => _root.personalController.homeFilters;
  @override
  PinnedAssignments get pinnedAssignments =>
      _root.personalController.pinnedAssignments;
  @override
  List<String> get pinnedKeys => _root.personalController.pinnedKeys;
  @override
  bool get hasManualPinOrder => _root.personalController.hasManualPinOrder;
  @override
  LocalCourseworkState get courseworkState =>
      _root.personalController.courseworkState;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  StudyNotebook get notebook => _root.personalController.notebook;
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup =>
      _root.personalController.dailyPlanAssignmentLookup;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) =>
      _root.personalController.isCourseActive(courseKey);
  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _root.personalController.statsAssignmentsForScope(scope, now: now);
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _root.personalController.homeCatalogAssignmentsWithSelectedCourse(
    selectedCourseKey,
  );
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.personalController.findAnyAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      _root.personalController.assignmentForDailyPlan(assignmentId);
  @override
  bool isHomeDeadlinePending(String assignmentId) =>
      _root.syncController.isHomeDeadlinePending(assignmentId);
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _root.syncController.isHomeAssignmentPreviewOnly(assignmentId);
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      _root.personalController.courseworkEntryFor(assignment);
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      _root.personalController.effectiveDeadlineFor(assignment);
  @override
  DateTime? manualDeadlineFor(Assignment assignment) =>
      _root.personalController.manualDeadlineFor(assignment);
  @override
  bool isLocallyCompleted(Assignment assignment) =>
      _root.personalController.isLocallyCompleted(assignment);
  @override
  bool isEffectivelyCompleted(Assignment assignment) =>
      _root.personalController.isEffectivelyCompleted(assignment);
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      _root.personalController.latestDeadlineChangeFor(assignment);
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      _root.personalController.activeDeadlineAlertFor(assignment);
  @override
  bool isPinned(Assignment assignment) =>
      _root.personalController.isPinned(assignment);
  @override
  bool canTogglePin(Assignment assignment) =>
      _root.personalController.canTogglePin(assignment);
  @override
  bool isManualPinned(ManualEntry entry) =>
      _root.personalController.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) =>
      _root.personalController.canToggleManualPin(entry);

  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      _root.personalController.saveHomeFilters(next, expectedEpoch);
  @override
  Future<bool> togglePin(Assignment assignment) =>
      _root.personalController.togglePin(assignment);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      _root.personalController.toggleManualPin(entry);
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      _root.personalController.reorderPinned(visibleOrderedKeys);
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      _root.personalController.setManualDeadline(assignment, at);
  @override
  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      _root.personalController.setLocallyCompleted(assignment, completed);
  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      _root.personalController.acknowledgeDeadlineAlert(changeId);
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) =>
      setAssignmentsHidden(<String>[assignmentId], completed);
  @override
  Future<bool> hideAssignment(String assignmentId) =>
      setAssignmentsHidden(<String>[assignmentId], true);
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => _root.personalController.setAssignmentsHidden(assignmentIds, hidden);
  @override
  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden) =>
      setAssignmentsHidden(
        group.sources.map((assignment) => assignment.id),
        hidden,
      );
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class _CourseCatalogScopeAdapter implements CourseCatalogActions {
  const _CourseCatalogScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable =>
      _root._coursesFeedNotifier;
  @override
  CourseCatalogSnapshot get snapshot => _root._coursesFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  CourseTermCatalog get termCatalog => _root.personalController.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      _root.personalController.courseTermPreferences;
  @override
  CourseNoticeCollection get courseNotices =>
      _root.personalController.courseNotices;
  @override
  int get unreadCourseNoticeCount =>
      _root.personalController.unreadCourseNoticeCount;
  @override
  CourseChapterCatalog get courseChapters =>
      _root.personalController.courseChapters;
  @override
  int get pendingChapterSectionCount =>
      _root.personalController.pendingChapterSectionCount;
  @override
  List<CourseworkGroup> get localRecordGroups =>
      _root.personalController.localRecordGroups;
  @override
  List<Assignment> get courseAssignments =>
      _root.personalController.courseAssignments;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) =>
      _root.personalController.isCourseActive(courseKey);
  @override
  Future<void> followCourse(String courseKey, bool followed) =>
      _root.personalController.followCourse(courseKey, followed);
  @override
  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      _root.personalController.setCourseManualTerm(courseKey, term);
  @override
  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      _root.personalController.setCourseArchiveMode(courseKey, mode);
  @override
  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      _root.personalController.setCourseBlockMode(courseKey, mode);
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => _root.personalController.batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );
  @override
  Future<bool> dismissCourseRecall(String courseKey) =>
      _root.personalController.dismissCourseRecall(courseKey);
  @override
  Future<bool> archivePastCourses() =>
      _root.personalController.archivePastCourses();
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) => _root.personalController.markNoticeLocalRead(
    noticeId,
    read: read,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      _root.personalController.markAllNoticesLocalRead(noticeIds: noticeIds);
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => _root.personalController.createReminderFromNotice(
    notice,
    remindAt: remindAt,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) => _root.personalController.createTodoFromChapterNode(
    snapshot,
    node,
    remindAt: remindAt,
    minutes: minutes,
    expectedEpoch: expectedEpoch,
  );
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class _ManualNotebookScopeAdapter implements ManualNotebookActions {
  const _ManualNotebookScopeAdapter(this._root);
  final JournalControllers _root;

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable =>
      _root._notebookFeedNotifier;
  @override
  ManualNotebookSnapshot get snapshot => _root._notebookFeedNotifier.value;
  @override
  int get accountEpoch => _root.sessionController.epoch;
  @override
  String? get account => _root.sessionController.account;
  @override
  String? get accountHash => _root.sessionController.accountHash;
  @override
  bool get isAuthenticated => _root.sessionController.isAuthenticated;
  @override
  bool get isLoading => _root.operationQueue.isBusy;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      _root.reminderController.allowUrgentDeadlineNightBreakthrough;
  @override
  List<String> get manualSaveWarnings =>
      _root.reminderController.manualSaveWarnings;
  @override
  List<String> get serviceWarnings => _root.reminderController.serviceWarnings;
  @override
  String? get recoveryWarning => _root.accountSessionRepository.recoveryWarning;
  @override
  String? get pinSaveError => _root.personalController.pinSaveErrorMessage;
  @override
  String? get operationError => _root._operationError;
  @override
  String? get error => _root._combinedError;
  @override
  StudyNotebook get notebook => _root.personalController.notebook;
  @override
  PersonalWorkspace get personal => _root.personalController.personal;
  @override
  List<CourseRef> get courses => _root.syncController.courses;
  @override
  List<Assignment> get assignments => _root.syncController.visibleAssignments;
  @override
  List<Assignment> get hiddenAssignments =>
      _root.syncController.hiddenAssignments;
  @override
  PinnedAssignments get pinnedAssignments =>
      _root.personalController.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups =>
      _root.personalController.courseworkGroups;
  @override
  PersonalFileService get personalFileService =>
      _root.sessionController.personalFileService;
  @override
  ManualAttachmentService get manualAttachmentService =>
      _root.personalController.manualAttachmentService;

  @override
  bool follows(String courseKey) => _root.personalController.follows(courseKey);
  @override
  bool isManualPinned(ManualEntry entry) =>
      _root.personalController.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) =>
      _root.personalController.canToggleManualPin(entry);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      _root.personalController.toggleManualPin(entry);
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _root.personalController.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.personalController.findAssignment(assignmentId);
  @override
  String newManualEntryId() => _root.personalController.newManualEntryId();
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => _root.personalController.saveNotebook(update, expectedEpoch);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _root.personalController.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _root._formatSaveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}
