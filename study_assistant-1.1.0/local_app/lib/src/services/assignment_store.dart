import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../app/app_version.dart';
import '../domain/cloud_sync/cloud_sync_controller.dart';
import '../domain/personal/personal_controller.dart';
import '../domain/reminders/reminder_controller.dart';
import '../domain/serial_operation_queue.dart';
import '../domain/session/session_controller.dart';
import '../domain/sync/sync_controller.dart';
import '../local/local_assignment_repository.dart';
import '../local/native_shared_prefs_adapter.dart';
import '../local/shared_prefs_device_settings_repository.dart';
import '../local/shared_prefs_personal_state_direct_writes_repository.dart';
import '../local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import '../local/shared_prefs_sync_metadata_repository.dart';
import 'app_log_recorder.dart';
import 'background_reminder_gateway.dart';
import 'cloud_sync_transport.dart';
import 'external_link_service.dart';
import 'local_notification_service.dart';
import 'manual_attachment_service.dart';
import 'personal_file_service.dart';
import 'secure_session_store.dart';
import 'widget_snapshot_service.dart';

export '../domain/cloud_sync/cloud_sync_controller.dart'
    show
        CloudSyncStorageException,
        ManualCloudSyncState,
        RetiredCloudSyncKeyCleanupException;
export '../domain/sync/return_check_tracker.dart'
    show BackgroundCheckResult, ReturnCheckConfirmation;

part 'assignment_store_personal.dart';
part 'assignment_store_session.dart';
part 'assignment_store_sync.dart';
part 'assignment_store_reminders.dart';
part 'assignment_store_foreground_sync.dart';

class AssignmentStore extends ChangeNotifier {
  static const defaultAutoSyncIntervalMinutes =
      DaytimeCheckPolicy.defaultIntervalMinutes;

  AssignmentStore({
    required SecureSessionStore sessionStore,
    required LocalNotificationService notificationService,
    Future<void> Function()? cancelCampusDetails,
    required WidgetSnapshotService widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    LocalAssignmentRepository? repository,
    ChaoxingLocalClient? chaoxingClient,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    NativeSharedPrefsPort nativeSharedPrefs = const NativeSharedPrefsAdapter(),
    PersonalStateDirectWritesRepository? personalStateDirectWrites,
    ReminderSettingsDirectWritesRepository? reminderSettingsDirectWrites,
    SyncMetadataRepository? syncMetadata,
    DeviceSettingsAndFenceRepository? deviceSettings,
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
  }) : repository =
           repository ??
           LocalAssignmentRepository(
             backgroundReminderGateway: backgroundReminderGateway,
             writeLeaseOwner: nativeLeaseOwner,
             clock: clock,
           ) {
    final resolvedClock = clock ?? DateTime.now;
    final resolvedLogger = logRecorder ?? AppLogRecorder.foreground;
    final resolvedAttachments =
        manualAttachmentService ?? ManualAttachmentService();
    final resolvedClient =
        chaoxingClient ??
        ChaoxingLocalClient(
          clock: clock,
          sessionVerifier: ExternalLinkService.verifySession,
          debugLogger: debugPrint,
          debugMode: kDebugMode,
        );
    final resolvedPersonalDirectWrites =
        personalStateDirectWrites ??
        SharedPrefsPersonalStateDirectWritesRepository(
          repository: this.repository,
        );
    final resolvedReminderSettingsDirectWrites =
        reminderSettingsDirectWrites ??
        SharedPrefsReminderSettingsDirectWritesRepository(
          repository: this.repository,
        );
    final resolvedSyncMetadata =
        syncMetadata ??
        SharedPrefsSyncMetadataRepository(repository: this.repository);
    final resolvedDeviceSettings =
        deviceSettings ??
        SharedPrefsDeviceSettingsRepository(repository: this.repository);
    void forwardWarning(
      String tag,
      String code,
      String message,
      StackTrace? stack,
    ) => assignmentStoreLogWarning?.call(tag, code, message, stack);

    _operationQueue = SerialOperationQueue();
    _sessionController = SessionController(
      sessionStore: sessionStore,
      accountSessionRepository: this.repository,
      reminderSettingsDirectWrites: resolvedReminderSettingsDirectWrites,
      chaoxingClient: resolvedClient,
      widgetSnapshotService: widgetSnapshotService,
      nativeSharedPrefs: nativeSharedPrefs,
      backgroundReminderGateway: backgroundReminderGateway,
      personalFileService: personalFileService,
      manualAttachmentService: resolvedAttachments,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      operationQueue: _operationQueue,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      warningLogger: forwardWarning,
    );
    _syncController = SyncController(
      session: _sessionController,
      courseworkRepository: this.repository,
      personalStateRepository: this.repository,
      syncMetadata: resolvedSyncMetadata,
      deviceSettings: resolvedDeviceSettings,
      chaoxingClient: resolvedClient,
      backgroundReminderGateway: backgroundReminderGateway,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      appVersionCode: appVersionCode ?? AppVersion.code,
      operationQueue: _operationQueue,
      mergePreviewAssignments: LocalAssignmentRepository.mergeAssignments,
      warningLogger: forwardWarning,
    );
    _reminderController = ReminderController(
      session: _sessionController,
      reminderSettingsRepository: this.repository,
      reminderSettingsDirectWrites: resolvedReminderSettingsDirectWrites,
      deviceSettings: resolvedDeviceSettings,
      notificationService: notificationService,
      widgetSnapshotService: widgetSnapshotService,
      backgroundReminderGateway: backgroundReminderGateway,
      cancelCampusDetails: cancelCampusDetails,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      backgroundSignalVersion: backgroundSignalVersion,
      reminderHistoryEnabled: reminderHistoryEnabled,
      logRecorder: resolvedLogger,
      clock: resolvedClock,
      operationQueue: _operationQueue,
    );
    _displayController = DisplayPreferencesController(
      session: _sessionController,
      deviceSettings: resolvedDeviceSettings,
      widgetSnapshotService: widgetSnapshotService,
      clock: resolvedClock,
    );
    _personalController = PersonalController(
      session: _sessionController,
      personalStateRepository: this.repository,
      personalStateDirectWrites: resolvedPersonalDirectWrites,
      courseworkRepository: this.repository,
      accountSessionRepository: this.repository,
      manualAttachmentService: resolvedAttachments,
      backgroundReminderGateway: backgroundReminderGateway,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: resolvedClock,
      operationQueue: _operationQueue,
      mergePreviewAssignments: LocalAssignmentRepository.mergeAssignments,
      warningLogger: forwardWarning,
    );
    _cloudSyncController = CloudSyncController(
      session: _sessionController,
      cloudSyncRepository: this.repository,
      personalStateRepository: this.repository,
      accountSessionRepository: this.repository,
      sessionStore: sessionStore,
      cloudSyncTransport: cloudSyncTransport,
      cloudSettingsTransport: cloudSettingsTransport,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: resolvedClock,
      operationQueue: _operationQueue,
      warningLogger: forwardWarning,
    );
    _sessionController.bindHooks(_buildSessionHooks());
    _syncController.bindHooks(_buildSyncHooks());
    _reminderController.bindHooks(_buildReminderHooks());
    _displayController.bindHooks(_buildDisplayHooks());
    _personalController.bindHooks(_buildPersonalHooks());
    _cloudSyncController.bindHooks(_buildCloudSyncHooks());
  }

  final LocalAssignmentRepository repository;
  late final SerialOperationQueue _operationQueue;
  late final SessionController _sessionController;
  late final SyncController _syncController;
  late final ReminderController _reminderController;
  late final DisplayPreferencesController _displayController;
  late final PersonalController _personalController;
  late final CloudSyncController _cloudSyncController;
  ({String? message, int source}) _facadeError = (message: null, source: 0);

  SessionController get sessionController => _sessionController;
  SessionReadPort get session => _sessionController;
  SyncController get syncController => _syncController;
  ReminderController get reminderController => _reminderController;
  DisplayPreferencesController get displayPreferencesController =>
      _displayController;
  PersonalController get personalController => _personalController;
  CloudSyncController get cloudSyncController => _cloudSyncController;
  SerialOperationQueue get operationQueue => _operationQueue;
  DeviceSettingsAndFenceRepository get deviceSettings =>
      _reminderController.deviceSettings;

  SecureSessionStore get sessionStore => _sessionController.sessionStore;
  LocalNotificationService get notificationService =>
      _reminderController.notificationService;
  WidgetSnapshotService get widgetSnapshotService =>
      _reminderController.widgetSnapshotService;
  PersonalFileService get personalFileService =>
      _sessionController.personalFileService;
  ManualAttachmentService get manualAttachmentService =>
      _personalController.manualAttachmentService;
  ChaoxingLocalClient get chaoxingClient => _syncController.chaoxingClient;
  BackgroundReminderGateway get backgroundReminderGateway =>
      _reminderController.backgroundReminderGateway;
  String? get nativeLeaseOwner => _reminderController.nativeLeaseOwner;
  NotificationRemoteStartContext? get notificationRemoteStart =>
      _syncController.notificationRemoteStart;
  int? get backgroundSignalVersion =>
      _reminderController.backgroundSignalVersion;
  bool get reminderHistoryEnabled => _reminderController.reminderHistoryEnabled;
  bool get nativeReminderDeliveryEnabled =>
      _sessionController.nativeReminderDeliveryEnabled;

  PersonalWorkspace get personal => _personalController.personal;
  set personal(PersonalWorkspace next) => _personalController.personal = next;

  StudyNotebook get notebook => _personalController.notebook;
  set notebook(StudyNotebook next) => _personalController.notebook = next;

  HomeFilters get homeFilters => _personalController.homeFilters;
  set homeFilters(HomeFilters next) => _personalController.homeFilters = next;

  CourseNoticeCollection get courseNotices => _personalController.courseNotices;
  int get unreadCourseNoticeCount =>
      _personalController.unreadCourseNoticeCount;
  CourseChapterCatalog get courseChapters => _personalController.courseChapters;
  int get pendingChapterSectionCount =>
      _personalController.pendingChapterSectionCount;
  bool get isChapterSyncing => _syncController.isChapterSyncing;
  String? get chapterSyncProgressText =>
      _syncController.chapterSyncProgressText;

  String exportSanitizedSyncDiagnostics() =>
      _syncController.exportSanitizedSyncDiagnostics();

  int get courseworkCloudSyncDropped =>
      _cloudSyncController.courseworkCloudSyncDropped;
  int get courseworkCloudSyncUnabsorbed =>
      _cloudSyncController.courseworkCloudSyncUnabsorbed;
  bool get hasCloudCheckpointRecoveryBackup =>
      _sessionController.hasCloudCheckpointRecoveryBackup;
  bool get hasUnverifiedCheckpointCopy =>
      _sessionController.hasUnverifiedCheckpointCopy;

  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() =>
      _sessionController.readCheckpointRecoveryCopies();

  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) => _sessionController.exportCheckpointRecoveryCopy(
    epoch: epoch,
    bundleFingerprint: bundleFingerprint,
    source: source,
    slot: slot,
    password: password,
  );

  String? get cloudCheckpointRecoveryFingerprint =>
      _sessionController.cloudCheckpointRecoveryFingerprint;
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) => _sessionController.clearCloudCheckpointRecoveryBackup(
    expectedEpoch,
    fingerprint,
  );

  ManualCloudSyncState get cloudSyncState =>
      _cloudSyncController.cloudSyncState;

  String newManualEntryId() => _personalController.newManualEntryId();

  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      _cloudSyncController.enableCloudSyncWithNewKey();

  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) =>
      _cloudSyncController.enableCloudSyncWithRecoveryCode(code);

  Future<CloudSyncResult> resumeCloudSync() =>
      _cloudSyncController.resumeCloudSync();

  Future<CloudSyncResult> syncManualEntriesNow() =>
      _cloudSyncController.syncManualEntriesNow();

  bool get hasUnsyncedCloudChanges =>
      cloudSyncState.pendingCount != 0 || hasUnconfirmedCloudSettings;

  bool get hasUnconfirmedCloudSettings =>
      _cloudSyncController.hasUnconfirmedCloudSettings;

  void setCloudForegroundActive(bool active) =>
      _cloudSyncController.setCloudForegroundActive(active);

  Future<CloudSyncStatus?> refreshCloudFromHome() =>
      _cloudSyncController.refreshCloudFromHome();

  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) =>
      _cloudSyncController.disableCloudSync(forgetKey: forgetKey);

  Future<String?> exportCloudSyncRecoveryCode() =>
      _cloudSyncController.exportCloudSyncRecoveryCode();

  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      _personalController.saveHomeFilters(next, expectedEpoch);

  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => _personalController.saveNotebook(update, expectedEpoch);

  int get accountEpoch => _generation;
  int get reminderHistoryGeneration =>
      _reminderController.reminderHistoryGeneration;

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _personalController.savePersonal(update, expectedEpoch);

  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) => _personalController.markNoticeLocalRead(
    noticeId,
    read: read,
    expectedEpoch: expectedEpoch,
  );

  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      _personalController.markAllNoticesLocalRead(noticeIds: noticeIds);

  Future<bool> syncCourseChapters({String? courseKey}) =>
      _syncController.syncCourseChapters(courseKey: courseKey);

  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => _personalController.createReminderFromNotice(
    notice,
    remindAt: remindAt,
    expectedEpoch: expectedEpoch,
  );

  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) => _personalController.createTodoFromChapterNode(
    snapshot,
    node,
    remindAt: remindAt,
    minutes: minutes,
    expectedEpoch: expectedEpoch,
  );

  List<AssignmentChange> get changes => _syncController.changes;
  set changes(List<AssignmentChange> value) => _syncController.changes = value;
  String? get returnCheckMessage => _syncController.returnCheckMessage;
  set returnCheckMessage(String? value) =>
      _syncController.returnCheckMessage = value;

  ({int accountEpoch, DateTime observedAt, String? assignmentId})?
  get lastQuickRefreshDiscovery => _syncController.lastQuickRefreshDiscovery;

  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      _syncController.pendingReturnConfirmation;

  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      _syncController.consumeReturnCheckConfirmation();

  void beginAssignmentVisit(String id) =>
      _syncController.beginAssignmentVisit(id);

  void cancelAssignmentVisit(String id) =>
      _syncController.cancelAssignmentVisit(id);

  void markAssignmentVisitLeftApp() =>
      _syncController.markAssignmentVisitLeftApp();

  void dismissReturnCheck() => _syncController.dismissReturnCheck();

  Future<void> checkReturnedAssignment() =>
      _syncController.checkReturnedAssignment();

  SyncReport get syncReport => _syncController.syncReport;
  set syncReport(SyncReport value) => _syncController.syncReport = value;
  List<SyncSourceResult> get _lastSyncSourceResults =>
      _syncController.lastSyncSourceResults;
  int get _generation => _sessionController.epoch;
  bool get _disposed => _sessionController.isDisposed;
  String get syncSummary => _syncController.syncSummary;

  bool get hasWidgetWarningOnly => _reminderController.hasWidgetWarningOnly(
    hasRecoveryWarnings: _recoveryWarnings.isNotEmpty,
    hasOperationError: _error != null,
    hasRepositoryRecoveryWarning: repository.recoveryWarning != null,
  );

  bool get hasNonQuietServiceWarning =>
      _reminderController.hasAnyWarningBuckets && !hasWidgetWarningOnly;
  bool get _authenticated => _sessionController.isAuthenticated;
  bool get _loading => _operationQueue.isBusy;
  bool get _agreementAccepted => _sessionController.agreementAccepted;

  String? get pinSaveError => _personalController.pinSaveErrorMessage;
  String? get _error {
    return switch (_facadeError.source) {
      1 => _sessionController.errorMessage,
      2 => _syncController.errorMessage,
      3 => _reminderController.errorMessage,
      4 => _personalController.errorMessage,
      _ => _facadeError.message,
    };
  }

  String? get _account => _sessionController.account;
  String? get _chaoxingDisplayName => _sessionController.displayName;
  String? get _chaoxingAvatarUrl => _sessionController.avatarUrl;
  DateTime? get _lastSyncAt => _syncController.rawLastSyncAt;
  List<Assignment> get _assignments => _syncController.rawAssignments;
  String? get _accountHash => _sessionController.accountHash;
  int get _nativeSessionEpoch => _sessionController.nativeSessionEpoch;

  bool get isAuthenticated => _authenticated;
  bool get isLoading => _loading;
  bool get agreementAccepted => _agreementAccepted;
  List<String> get _recoveryWarnings => _sessionController.recoveryWarnings;
  List<String> get serviceWarnings => _reminderController.serviceWarnings;
  List<String> get manualSaveWarnings => _reminderController.manualSaveWarnings;
  String? get recoveryWarning => repository.recoveryWarning;
  String? get operationError => _error;
  String? get error => _combinedError;

  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => _saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );

  List<Assignment> get _hiddenAssignments =>
      _syncController.rawHiddenAssignments;
  List<Assignment> get hiddenAssignments => _syncController.hiddenAssignments;
  String? get account => _account;
  String? get accountHash => _accountHash;
  int get nativeSessionEpoch => _nativeSessionEpoch;
  String? get profileAvatarUrl => _chaoxingAvatarUrl;
  String get profileDisplayName => _profileDisplayName;

  DateTime? get lastSyncAt => _syncController.lastSyncAt;
  int get autoSyncIntervalMinutes =>
      _reminderController.autoSyncIntervalMinutes;
  int get backgroundCheckIntervalMinutes =>
      _reminderController.backgroundCheckIntervalMinutes;
  bool get backgroundCheckEnabled => _reminderController.backgroundCheckEnabled;
  bool get notificationListenerEnabled =>
      _reminderController.notificationListenerEnabled;
  bool get newAssignmentReminderEnabled =>
      _reminderController.newAssignmentReminderEnabled;
  bool get allowUrgentDeadlineNightBreakthrough =>
      _reminderController.allowUrgentDeadlineNightBreakthrough;
  String get activeDeadlineChannelId =>
      _reminderController.activeDeadlineChannelId;
  bool get isUsingV3DeadlineChannel =>
      _reminderController.isUsingV3DeadlineChannel;
  bool get isUsingV2DeadlineChannel =>
      _reminderController.isUsingV2DeadlineChannel;
  String? get backgroundWarning => _reminderController.backgroundWarning;
  DateTime? get nextBackgroundCheckAt =>
      _reminderController.nextBackgroundCheckAt;

  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      _reminderController.inspectBackgroundReminderHealth();

  List<int> get reminderOffsetsMinutes =>
      _reminderController.reminderOffsetsMinutes;
  List<Assignment> get assignments => _syncController.assignments;

  static String pinKeyOf(Assignment assignment) =>
      PersonalController.pinKeyOf(assignment);

  static String manualPinKeyOf(ManualEntry entry) =>
      PersonalController.manualPinKeyOf(entry);

  PinnedAssignments get pinnedAssignments =>
      _personalController.pinnedAssignments;
  List<String> get pinnedKeys => _personalController.pinnedKeys;
  bool get hasManualPinOrder => _personalController.hasManualPinOrder;
  LocalCourseworkState get courseworkState =>
      _personalController.courseworkState;
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      _personalController.courseworkEntryFor(assignment);
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      _personalController.effectiveDeadlineFor(assignment);
  DateTime? manualDeadlineFor(Assignment assignment) =>
      _personalController.manualDeadlineFor(assignment);
  bool isLocallyCompleted(Assignment assignment) =>
      _personalController.isLocallyCompleted(assignment);
  bool isEffectivelyCompleted(Assignment assignment) =>
      _personalController.isEffectivelyCompleted(assignment);
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      _personalController.latestDeadlineChangeFor(assignment);
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      _personalController.activeDeadlineAlertFor(assignment);

  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      _personalController.acknowledgeDeadlineAlert(changeId);

  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      _personalController.setManualDeadline(assignment, at);

  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      _personalController.setLocallyCompleted(assignment, completed);

  Listenable get authListenable => _sessionController.authListenable;

  @override
  void notifyListeners() {
    if (_disposed) return;
    _sessionController.syncContextNotifierOnly();
    _syncController.syncStateNotifierOnly();
    _reminderController.syncNotifiersOnly();
    _personalController.syncNotifiersOnly();
    _cloudSyncController.syncNotifiersOnly();
    super.notifyListeners();
    _sessionController.notifyAuthIfChanged();
  }

  bool isPinned(Assignment assignment) =>
      _personalController.isPinned(assignment);
  bool canTogglePin(Assignment assignment) =>
      _personalController.canTogglePin(assignment);
  Future<bool> togglePin(Assignment assignment) =>
      _personalController.togglePin(assignment);
  bool isManualPinned(ManualEntry entry) =>
      _personalController.isManualPinned(entry);
  bool canToggleManualPin(ManualEntry entry) =>
      _personalController.canToggleManualPin(entry);
  Future<bool> toggleManualPin(ManualEntry entry) =>
      _personalController.toggleManualPin(entry);
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      _personalController.reorderPinned(visibleOrderedKeys);

  List<CourseRef> get courses => _syncController.courses;
  bool follows(String key) => _personalController.follows(key);
  CourseTermPreferences get courseTermPreferences =>
      _personalController.courseTermPreferences;
  CourseTermCatalog get termCatalog => _personalController.termCatalog;
  bool isCourseActive(String key) => _personalController.isCourseActive(key);

  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      _personalController.setCourseManualTerm(courseKey, term);

  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      _personalController.setCourseArchiveMode(courseKey, mode);

  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => _personalController.batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );

  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      _personalController.setCourseBlockMode(courseKey, mode);

  Future<bool> dismissCourseRecall(String courseKey) =>
      _personalController.dismissCourseRecall(courseKey);

  Future<bool> archivePastCourses() => _personalController.archivePastCourses();

  List<CourseworkGroup> get localRecordGroups =>
      _personalController.localRecordGroups;
  List<CourseworkGroup> get courseworkGroups =>
      _personalController.courseworkGroups;
  List<Assignment> get courseAssignments =>
      _personalController.courseAssignments;
  List<Assignment> get statsAssignments => _personalController.statsAssignments;

  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _personalController.statsAssignmentsForScope(scope, now: now);

  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _personalController.homeCatalogAssignmentsWithSelectedCourse(
    selectedCourseKey,
  );

  List<CourseworkGroup> get hiddenCourseworkGroups =>
      _personalController.hiddenCourseworkGroups;
  List<CourseworkGroup> get localCourseTaskGroups =>
      _personalController.localCourseTaskGroups;
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _personalController.courseworkGroupFor(assignmentId);

  bool get notificationPrivacyPending =>
      _reminderController.notificationPrivacyPending;
  int get campusPrivacyCleanupRevision =>
      _reminderController.campusPrivacyCleanupRevision;
  bool get notificationDetails => _reminderController.notificationDetails;
  Future<void> saveNotificationDetails(bool value) =>
      _reminderController.saveNotificationDetails(value);

  DisplayPreferences get display => _displayController.display;
  set display(DisplayPreferences next) => _displayController.display = next;

  Future<String?> saveDisplay(DisplayPreferences next) =>
      _displayController.saveDisplay(next);

  List<Assignment> get visibleAssignments => _syncController.visibleAssignments;
  List<Assignment> get _homePreviewAssignments =>
      _syncController.rawHomePreviewAssignments;
  bool get hadCacheBeforeLastSync => _syncController.hadCacheBeforeLastSync;
  AssignmentSyncProgress? get homeSyncProgress =>
      _syncController.homeSyncProgress;
  List<Assignment> get homeDisplayAssignments =>
      _syncController.homeDisplayAssignments;
  List<Assignment> get homeCatalogAssignments =>
      _syncController.homeCatalogAssignments;
  AssignmentDisplayIndex get homeDisplayIndex =>
      _syncController.homeDisplayIndex;

  bool isHomeDeadlinePending(String assignmentId) =>
      _syncController.isHomeDeadlinePending(assignmentId);

  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _syncController.isHomeAssignmentPreviewOnly(assignmentId);

  Future<void> followCourse(String key, bool followed) =>
      _personalController.followCourse(key, followed);

  Assignment? findAssignment(String assignmentId) =>
      _personalController.findAssignment(assignmentId);

  Assignment? findAnyAssignment(String assignmentId) =>
      _personalController.findAnyAssignment(assignmentId);

  Future<void> restoreSession() => _sessionController.restoreSession();

  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) => _sessionController.loginChaoxing(
    account: account,
    password: password,
    agreementAccepted: agreementAccepted,
  );

  void cancelSynchronization() => _syncController.cancelSynchronization();

  Future<void> syncAssignments() => _syncController.syncAssignments();

  Future<void> syncDeepCheck() => _syncController.syncDeepCheck();

  Future<void> refreshSingleCourse(String courseKey) =>
      _syncController.refreshSingleCourse(courseKey);

  Future<void> syncAllTerms() => _syncController.syncAllTerms();

  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      _syncController.syncTargetedCourses(courseKeys);

  Future<void> retryLastSyncAfterVerification() =>
      _syncController.retryLastSyncAfterVerification();

  Future<bool> verifySessionInBrowser({bool courseInspection = false}) =>
      _syncController.verifySessionInBrowser(
        courseInspection: courseInspection,
      );

  SyncDiagnostics get syncDiagnostics => _syncController.syncDiagnostics;

  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => _syncController.syncRequestTimings;

  Map<String, String> get knownCourseNamesByKey => <String, String>{
    for (final course in chaoxingClient.courses)
      '${course.courseId}:${course.clazzId}': course.courseName,
    for (final course in courses) course.key: course.name,
    for (final assignment in courseAssignments)
      if (assignment.courseKey case final key?) key: assignment.courseName,
  };

  Future<void> syncAssignmentsForTrigger(
    BackgroundSyncTrigger trigger, {
    bool skipTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    AssignmentSyncScope? scope,
    Set<String>? targetedCourseKeys,
  }) => _syncController.syncAssignmentsForTrigger(
    trigger,
    skipTaskEngineProbe: skipTaskEngineProbe,
    preferIncrementalDetails: preferIncrementalDetails,
    scope: scope,
    targetedCourseKeys: targetedCourseKeys,
  );

  Future<void> refreshAssignments() => _syncController.refreshAssignments();

  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) =>
      _sessionController.restoreLocalBackup(snapshot);

  Future<void> updateCompletion(String assignmentId, bool completed) =>
      setAssignmentsHidden(<String>[assignmentId], completed);

  Future<bool> hideAssignment(String assignmentId) =>
      setAssignmentsHidden(<String>[assignmentId], true);

  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => _personalController.setAssignmentsHidden(assignmentIds, hidden);

  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden) =>
      setAssignmentsHidden(
        group.sources.map((assignment) => assignment.id),
        hidden,
      );

  Future<bool> saveReminderRule(List<int> offsetsMinutes) =>
      _reminderController.saveReminderRule(offsetsMinutes);

  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      _reminderController.saveBackgroundCheckEnabled(enabled);

  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      _reminderController.saveBackgroundCheckIntervalMinutes(minutes);

  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      _reminderController.saveNotificationListenerEnabled(enabled);

  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      _reminderController.saveNewAssignmentReminderEnabled(enabled);

  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) =>
      _reminderController.saveAllowUrgentDeadlineNightBreakthrough(enabled);

  Future<bool> saveDeadlineChannelId(String channelId) =>
      _reminderController.saveDeadlineChannelId(channelId);

  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => _reminderController.sendTestDeadlineNotification(
    delayMillis: delayMillis,
  );

  Future<bool> reconcileExternalSyncState() =>
      _syncController.reconcileExternalSyncState();

  Future<bool> runDueAutoSync({DateTime? now}) =>
      _syncController.runDueAutoSync(now: now);

  Future<BackgroundCheckResult> runBackgroundAutomaticCheck(
    BackgroundSyncTrigger trigger,
  ) => _syncController.runBackgroundAutomaticCheckAndRecord(trigger);

  Future<void> logout() => _sessionController.logout();

  @visibleForTesting
  void replaceAssignmentsForTest(List<Assignment> assignments) =>
      _syncController.replaceAssignmentsForTest(assignments);

  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => _reminderController.loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );

  Future<ReminderSubjectEvidence> inspectReminderSubjects(
    List<ReminderSubjectRef> refs,
  ) => _reminderController.inspectReminderSubjects(refs);

  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => _reminderController.explainReminder(kind: kind, id: id);

  Future<void> retryReminderRecovery() =>
      _reminderController.retryReminderRecovery();

  void _clearFacadeOperationalError() {
    _facadeError = (message: null, source: 0);
  }

  void _updateFacadeErrorFromSource(int source, DomainError? next) {
    if (next != null) {
      _facadeError = (message: null, source: source);
    } else if (_facadeError.source == source) {
      _facadeError = (message: null, source: 0);
    }
  }

  DisplayPreferencesCollaborationHooks _buildDisplayHooks() =>
      DisplayPreferencesCollaborationHooks(
        readCourseworkState: () => courseworkState,
        readTermCatalog: () => termCatalog,
        readCourseAssignments: () => courseAssignments,
        syncWidgetThemeOnRestore: _reminderController.syncWidgetThemeOnRestore,
        syncWidgetThemeOnDisplayChange:
            _reminderController.syncWidgetThemeOnDisplayChange,
        onPublish: notifyListeners,
      );

  PersonalCollaborationHooks _buildPersonalHooks() =>
      PersonalCollaborationHooks(
        readIsAuthenticated: () => isAuthenticated,
        readAccount: () => account,
        readAccountEpoch: () => accountEpoch,
        readCourses: () => courses,
        readVisibleRawAssignments: () => _assignments,
        readHiddenRawAssignments: () => _hiddenAssignments,
        readHomePreviewAssignments: () => _homePreviewAssignments,
        readVisibleAssignments: () => visibleAssignments,
        readHomeCatalogAssignments: () => homeCatalogAssignments,
        readChanges: () => changes,
        followsCourse: follows,
        isCourseActive: isCourseActive,
        readTermCatalog: () => termCatalog,
        readLocalRecordGroups: () => localRecordGroups,
        readCourseworkGroups: () => courseworkGroups,
        readStatsAssignments: () => statsAssignments,
        readHiddenCourseworkGroups: () => hiddenCourseworkGroups,
        courseworkEntryFor: courseworkEntryFor,
        isLocallyCompleted: isLocallyCompleted,
        isEffectivelyCompleted: isEffectivelyCompleted,
        latestDeadlineChangeFor: latestDeadlineChangeFor,
        canTogglePin: canTogglePin,
        canToggleManualPin: canToggleManualPin,
        findAssignment: findAssignment,
        findAnyAssignment: findAnyAssignment,
        newManualEntryId: newManualEntryId,
        invokeSaveHomeFilters: saveHomeFilters,
        invalidateHomeDisplayIndex: _syncController.invalidateHomeDisplayIndex,
        reloadJournal: _reloadJournal,
        republishCloudStateIfPending:
            _cloudSyncController.republishCloudStateIfPending,
        readCloudSettings: () => _cloudSyncController.cloudSettings,
        onTrackedNotebookCloudSettingsUpdated:
            _cloudSyncController.applyTrackedNotebookSettings,
        scheduleCloudEdit: _cloudSyncController.scheduleCloudEdit,
        syncedCourseworkKeys: _cloudSyncController.syncedCourseworkKeys,
        courseworkAliasConflictsForSession:
            _sessionController.courseworkAliasConflictsForSession,
        addRecoveryWarning: _sessionController.addRecoveryWarning,
        markReminderMutationPending: _markReminderMutationPending,
        afterAssignmentsChanged:
            ({
              updateAssignmentReminders = true,
              updateSummary = true,
              updateManual = true,
              updateWidget = true,
            }) => _afterAssignmentsChanged(
              updateAssignmentReminders: updateAssignmentReminders,
              updateSummary: updateSummary,
              updateManual: updateManual,
              updateWidget: updateWidget,
            ),
        recordManualCancellationOutcomes: _recordManualCancellationOutcomes,
        onPersonalErrorUpdated: (next) => _updateFacadeErrorFromSource(4, next),
        onQueuedOperationStart: _clearFacadeOperationalError,
        onQueuedOperationFinally:
            _syncController.clearActiveSyncAndPreviewOnQueueFinally,
        onPublish: notifyListeners,
      );

  CloudSyncCollaborationHooks _buildCloudSyncHooks() =>
      CloudSyncCollaborationHooks(
        readNotebook: () => notebook,
        readLocalRecordGroups: () => localRecordGroups,
        readAllAccountAssignments: () => <Assignment>[
          ..._assignments,
          ..._hiddenAssignments,
        ],
        readCourseworkState: () => courseworkState,
        readCourseTermPreferences: () => courseTermPreferences,
        readPinsNeedSave: () => _personalController.pinsNeedSave,
        savePendingPinsForCloudSettings:
            _personalController.savePendingPinsForCloudSettings,
        reconcileCourseworkState: _personalController.reconcileCourseworkState,
        applyCommittedNotebook: _personalController.applyCommittedCloudNotebook,
        applyCommittedCloudSettings:
            _personalController.applyCommittedCloudSettings,
        applyPublishedCloudState: _personalController.applyPublishedCloudState,
        restoreAccountDataForPendingPublication:
            (pending, {required afterBackupImport}) => _restoreAccountData(
              pendingPublication: pending,
              afterBackupImport: afterBackupImport,
            ),
        afterManualNotebookSaved: _personalController.afterManualNotebookSaved,
        afterAssignmentsChanged: () => _afterAssignmentsChanged(),
        markReminderMutationPending: _markReminderMutationPending,
        readReminderReplanAccountHash: () =>
            _sessionController.reminderReplanAccountHash,
        setReminderReplanAccountHash:
            _sessionController.setReminderReplanAccountHash,
        courseworkAliasConflictsForSession:
            _sessionController.courseworkAliasConflictsForSession,
        addRecoveryWarning: _sessionController.addRecoveryWarning,
        addServiceWarning: _reminderController.addServiceWarning,
        onPublish: notifyListeners,
      );

  SyncCollaborationHooks _buildSyncHooks() => SyncCollaborationHooks(
    refreshChaoxingSession: ({syncOperation}) =>
        _sessionController.refreshChaoxingSession(syncOperation: syncOperation),
    needsProfileRecovery: () => _sessionController.needsProfileRecovery,
    setNeedsProfileRecovery: _sessionController.setNeedsProfileRecovery,
    setJournalRestoreFailed: _sessionController.setJournalRestoreFailed,
    addRecoveryWarning: _sessionController.addRecoveryWarning,
    readRepublishInFlight: () => _cloudSyncController.republishInFlight,
    republishCloudStateIfPending:
        _cloudSyncController.republishCloudStateIfPending,
    readCourseNotices: () => _personalController.courseNotices,
    writeCourseNotices: _personalController.setCourseNoticesFromSync,
    readCourseChapters: () => _personalController.courseChapters,
    writeCourseChapters: _personalController.setCourseChaptersFromSync,
    readCourseworkState: () => _personalController.courseworkState,
    writeCourseworkState: _personalController.setCourseworkStateFromSync,
    reconcileCourseworkState: _personalController.reconcileCourseworkState,
    readCourseTermPreferences: () => _personalController.courseTermPreferences,
    readUnfollowedCourses: () => _personalController.unfollowedCourseKeys,
    followsCourse: follows,
    isCourseActive: isCourseActive,
    findVisibleAssignment: findAssignment,
    readCourseAssignments: () => courseAssignments,
    isPreScopedCourseAssignments:
        _personalController.isPreScopedCourseAssignments,
    readHomeCatalogAssignments: () => homeCatalogAssignments,
    readHomeDisplayIndex: () => homeDisplayIndex,
    readAccountEpoch: () => accountEpoch,
    invokeReconcileExternalSyncState: reconcileExternalSyncState,
    onDerivedCachesInvalidated: _personalController.clearDerivedCaches,
    readBackgroundCheckSettings: () =>
        _reminderController.backgroundCheckSettings,
    markReminderMutationPending:
        _reminderController.markReminderMutationPending,
    afterAssignmentsChanged:
        ({
          completeSync = false,
          detectNewAssignments = false,
          syncCompleted = false,
          allowSourceBaselineUpdate = true,
          syncFailure,
          completedAt,
        }) => _reminderController.afterAssignmentsChanged(
          completeSync: completeSync,
          detectNewAssignments: detectNewAssignments,
          syncCompleted: syncCompleted,
          allowSourceBaselineUpdate: allowSourceBaselineUpdate,
          syncFailure: syncFailure,
          completedAt: completedAt,
        ),
    reconcileBackgroundControls: ({now}) =>
        _reminderController.reconcileBackgroundControls(now: now),
    recordBackgroundCheckObservation:
        _reminderController.recordBackgroundCheckObservation,
    setBackgroundWarning: _reminderController.setBackgroundWarning,
    hasAnyWarningBuckets: () => _reminderController.hasAnyWarningBuckets,
    hasWidgetWarningOnly: () => hasWidgetWarningOnly,
    onSyncErrorUpdated: (next) => _updateFacadeErrorFromSource(2, next),
    onQueuedOperationStart: _clearFacadeOperationalError,
    onPublish: notifyListeners,
  );

  SessionCollaborationHooks _buildSessionHooks() => SessionCollaborationHooks(
    isSyncOperationActive: _syncController.isSyncOperationActive,
    clearServiceWarnings: _reminderController.clearServiceWarnings,
    addServiceWarning: _reminderController.addServiceWarning,
    readServiceWarnings: () => _reminderController.serviceWarnings,
    prepareReminderHistorySession:
        _reminderController.prepareReminderHistorySession,
    clearReminderHistorySessionState:
        _reminderController.clearReminderHistorySessionState,
    retireReminderHistoryBeforeLogout:
        _reminderController.retireReminderHistoryBeforeLogout,
    restoreAccountData: ({afterBackupImport = false}) =>
        _restoreAccountData(afterBackupImport: afterBackupImport),
    resetAccountMemoryState: _resetAccountMemoryState,
    onAccountRestoreFailed: () async {
      _syncController.clearAssignmentsOnRestoreFailure();
      await _reminderController.clearWidgetOnAccountRestoreFailed();
    },
    afterSessionRestored: () async {
      await _reminderController.reconcileBackgroundControls();
      await _syncController.syncLaunchVersionMarker();
      final legacyAssignmentVerified = await _reminderController
          .maybeMigrateLegacyAssignmentSchedules();
      await _reminderController.maybeMigrateLegacyManualSchedules(
        legacyAssignmentVerified: legacyAssignmentVerified,
      );
    },
    cancelPrivateNotifications: () =>
        _reminderController.cancelPrivateNotifications(),
    clearWidgetForAccountTransition:
        _reminderController.clearWidgetForAccountTransition,
    readWidgetRange: () => display.widgetRange,
    onLoginStarting: () {
      _syncController.handleLoginStarting();
      _reminderController.handleLoginStarting();
      _personalController.handleLoginStarting();
    },
    deferRestoreToPendingCloudPublication:
        _cloudSyncController.deferRestoreToPendingCloudPublication,
    hasPendingCloudPublication: () =>
        _cloudSyncController.hasPendingCloudPublication,
    republishCloudStateIfPending:
        _cloudSyncController.republishCloudStateIfPending,
    hasLocalAssignments: () => _syncController.hasLocalAssignments,
    afterLoginCommitted: () async {
      _syncController.setPendingVersionUpgradeRefresh(false);
      await _syncController.markCurrentAppVersionLaunched();
      await _reminderController.reconcileBackgroundControls();
      await _reminderController.maybeMigrateLegacyManualSchedules();
    },
    startPostLoginSync:
        ({
          required scope,
          required preferIncrementalDetails,
          required loginTiming,
          required initialAllTerms,
        }) => _syncController.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.manual,
          skipTaskEngineProbe: true,
          scope: scope,
          preferIncrementalDetails: preferIncrementalDetails,
          loginTiming: loginTiming,
          initialAllTerms: initialAllTerms,
        ),
    shouldSkipPostLoginProfileHydration: () =>
        _syncController.shouldSkipPostLoginProfileHydration,
    afterAssignmentsChanged: ({updateWidget = true}) =>
        _reminderController.afterAssignmentsChanged(updateWidget: updateWidget),
    markReminderMutationPending:
        _reminderController.markReminderMutationPending,
    syncedCourseworkKeys: _cloudSyncController.syncedCourseworkKeys,
    readCurrentNotebook: () => notebook,
    markCloudPublication: _cloudSyncController.markCloudPublication,
    clearReturnCheckAfterBackupRestore: () {
      _syncController.returnCheckTracker.clearAfterBackupRestore();
      _syncController.syncStateNotifierOnly();
    },
    onLogoutImmediateReset: () {
      _cloudSyncController.handleLogoutImmediateReset();
      _personalController.handleLogoutImmediateReset();
      _syncController.handleLogoutImmediateReset();
      _reminderController.handleLogoutImmediateReset();
    },
    recordFailedNativeLogoutCleanup:
        _reminderController.recordFailedNativeLogoutCleanup,
    markPrivacyCleanupPending: _reminderController.markPrivacyCleanupPending,
    hasPendingNativeCleanupAccounts: () =>
        _reminderController.hasPendingNativeCleanupAccounts,
    reconcileBackgroundControls:
        _reminderController.reconcileBackgroundControls,
    onCloudCheckpointRecoveryCleared:
        _cloudSyncController.handleCloudCheckpointRecoveryCleared,
    onSessionErrorUpdated: (next) => _updateFacadeErrorFromSource(1, next),
    onQueuedOperationStart: _clearFacadeOperationalError,
    onQueuedOperationFinally:
        _syncController.clearActiveSyncAndPreviewOnQueueFinally,
    onPublish: notifyListeners,
  );

  ReminderCollaborationHooks _buildReminderHooks() =>
      ReminderCollaborationHooks(
        republishCloudStateIfPending:
            _cloudSyncController.republishCloudStateIfPending,
        prunePins: _personalController.prunePins,
        readCourseAssignments: () => courseAssignments,
        readAllAccountAssignments: () => <Assignment>[
          ..._assignments,
          ..._hiddenAssignments,
        ],
        readEffectiveHiddenAssignmentIds:
            _personalController.effectiveHiddenAssignmentIds,
        readUnfollowedCourseKeys: () =>
            _personalController.unfollowedCourseKeys,
        readCourseworkState: () => courseworkState,
        readDailyPlanAssignmentLookup: () => dailyPlanAssignmentLookup,
        readPersonalWorkspace: () => personal,
        readNotebook: () => notebook,
        readDisplayPreferences: () => display,
        readTermCatalog: () => termCatalog,
        readLastSyncAt: () => _lastSyncAt,
        readCompletedSyncSourceResults: () => _lastSyncSourceResults.isNotEmpty
            ? _lastSyncSourceResults
            : chaoxingClient.sourceResults,
        courseworkGroupFor: courseworkGroupFor,
        findAssignment: findAssignment,
        inspectReminderSubjects: inspectReminderSubjects,
        nextBackgroundTarget: _syncController.nextBackgroundTarget,
        onReminderErrorUpdated: (next) => _updateFacadeErrorFromSource(3, next),
        onQueuedOperationStart: _clearFacadeOperationalError,
        onQueuedOperationFinally:
            _syncController.clearActiveSyncAndPreviewOnQueueFinally,
        onPublish: notifyListeners,
      );

  @override
  void dispose() {
    _sessionController.markDisposing();
    _syncController.markDisposing();
    _reminderController.markDisposing();
    _displayController.markDisposing();
    _personalController.markDisposing();
    _cloudSyncController.markDisposing();
    _cloudSyncController.cancelForegroundCloudRequest();
    _syncController.cancelForDispose();
    repository.dispose();
    _cloudSyncController.dispose();
    _personalController.dispose();
    _displayController.dispose();
    _reminderController.dispose();
    _syncController.dispose();
    _sessionController.dispose();
    _operationQueue.dispose();
    super.dispose();
  }
}
