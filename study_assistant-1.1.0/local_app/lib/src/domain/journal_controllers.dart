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

part 'journal_controllers_session_scope.dart';
part 'journal_controllers_display_scope.dart';
part 'journal_controllers_sync_scope.dart';
part 'journal_controllers_reminder_scope.dart';
part 'journal_controllers_cloud_sync_scope.dart';
part 'journal_controllers_home_scope.dart';
part 'journal_controllers_course_catalog_scope.dart';
part 'journal_controllers_manual_notebook_scope.dart';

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
