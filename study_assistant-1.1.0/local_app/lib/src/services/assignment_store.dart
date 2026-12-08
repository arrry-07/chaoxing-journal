import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:crypto/crypto.dart' show sha256;

import '../app/app_version.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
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
import 'local_notification_service.dart';
import 'manual_attachment_service.dart';
import 'personal_file_service.dart';
import 'secure_session_store.dart';
import 'widget_snapshot_service.dart';
import 'background_reminder_gateway.dart';
import 'cloud_sync_transport.dart';
import 'external_link_service.dart';
import 'manual_cloud_sync_engine.dart';
import 'settings_cloud_sync_engine.dart';

export '../domain/sync/return_check_tracker.dart'
    show BackgroundCheckResult, ReturnCheckConfirmation;

part 'assignment_store_personal.dart';
part 'assignment_store_session.dart';
part 'assignment_store_sync.dart';
part 'assignment_store_reminders.dart';
part 'assignment_store_foreground_sync.dart';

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

  final bool isConfigured, enabled, hasRecoveryCode, isSyncing, hasStorageError;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final CloudSyncResult? lastResult;
  final CloudSyncStatus? settingsStatus;
}

/// A sanitized local persistence failure, distinct from transport results.
class CloudSyncStorageException implements Exception {
  const CloudSyncStorageException();

  @override
  String toString() => '待办云同步本机存储操作失败，请重试';
}

class _RetiredCloudSyncKeyCleanupException extends CloudSyncStorageException {
  const _RetiredCloudSyncKeyCleanupException();

  @override
  String toString() => '恢复已提交，旧云同步恢复码清理未完成';
}

enum _CloudSyncAction { sync, newKey, recovery, resume }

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
    this.nativeLeaseOwner,
    NotificationRemoteStartContext? notificationRemoteStart,
    int? backgroundSignalVersion,
    bool reminderHistoryEnabled = false,
    bool nativeReminderDeliveryEnabled = false,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    int? appVersionCode,
    CloudSyncTransport? cloudSyncTransport,
    CloudSyncTransport? cloudSettingsTransport,
  }) : manualAttachmentService =
           manualAttachmentService ?? ManualAttachmentService(),
       repository =
           repository ??
           LocalAssignmentRepository(
             backgroundReminderGateway: backgroundReminderGateway,
             writeLeaseOwner: nativeLeaseOwner,
             clock: clock,
           ),
       _manageBackgroundSchedule = manageBackgroundSchedule,
       _logRecorder = logRecorder ?? AppLogRecorder.foreground,
       _clock = clock ?? DateTime.now,
       _manualCloudSync = ManualCloudSyncEngine(
         transport: cloudSyncTransport ?? SupabaseCloudSyncTransport(),
         clock: clock,
       ),
       _settingsCloudSync = SettingsCloudSyncEngine(
         cloudSettingsTransport ?? SupabaseCloudSettingsTransport(),
       ) {
    final resolvedClient =
        chaoxingClient ??
        ChaoxingLocalClient(
          clock: clock,
          sessionVerifier: ExternalLinkService.verifySession,
          debugLogger: debugPrint,
          debugMode: kDebugMode,
        );
    _personalStateDirectWrites =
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
    _deviceSettings =
        deviceSettings ??
        SharedPrefsDeviceSettingsRepository(repository: this.repository);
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
      manualAttachmentService: this.manualAttachmentService,
      logRecorder: _logRecorder,
      clock: _clock,
      operationQueue: _operationQueue,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      warningLogger: (tag, code, message, stack) =>
          assignmentStoreLogWarning?.call(tag, code, message, stack),
    );
    _syncController = SyncController(
      session: _sessionController,
      courseworkRepository: this.repository,
      personalStateRepository: this.repository,
      syncMetadata: resolvedSyncMetadata,
      deviceSettings: _deviceSettings,
      chaoxingClient: resolvedClient,
      backgroundReminderGateway: backgroundReminderGateway,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      logRecorder: _logRecorder,
      clock: _clock,
      appVersionCode: appVersionCode ?? AppVersion.code,
      operationQueue: _operationQueue,
      mergePreviewAssignments: LocalAssignmentRepository.mergeAssignments,
      warningLogger: (tag, code, message, stack) =>
          assignmentStoreLogWarning?.call(tag, code, message, stack),
    );
    _reminderController = ReminderController(
      session: _sessionController,
      reminderSettingsRepository: this.repository,
      reminderSettingsDirectWrites: resolvedReminderSettingsDirectWrites,
      deviceSettings: _deviceSettings,
      notificationService: notificationService,
      widgetSnapshotService: widgetSnapshotService,
      backgroundReminderGateway: backgroundReminderGateway,
      cancelCampusDetails: cancelCampusDetails,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      backgroundSignalVersion: backgroundSignalVersion,
      reminderHistoryEnabled: reminderHistoryEnabled,
      logRecorder: _logRecorder,
      clock: _clock,
      operationQueue: _operationQueue,
    );
    _sessionController.bindHooks(_buildSessionHooks());
    _syncController.bindHooks(_buildSyncHooks());
    _reminderController.bindHooks(_buildReminderHooks());
  }

  final DateTime Function() _clock;
  final AppLogRecorder _logRecorder;
  late final SerialOperationQueue _operationQueue;
  late final SessionController _sessionController;
  late final SyncController _syncController;
  late final ReminderController _reminderController;

  SessionController get sessionController => _sessionController;
  SessionReadPort get session => _sessionController;
  SyncController get syncController => _syncController;
  ReminderController get reminderController => _reminderController;
  SerialOperationQueue get operationQueue => _operationQueue;

  SecureSessionStore get sessionStore => _sessionController.sessionStore;
  LocalNotificationService get notificationService =>
      _reminderController.notificationService;
  WidgetSnapshotService get widgetSnapshotService =>
      _reminderController.widgetSnapshotService;
  PersonalFileService get personalFileService =>
      _sessionController.personalFileService;
  final ManualAttachmentService manualAttachmentService;
  final LocalAssignmentRepository repository;
  ChaoxingLocalClient get chaoxingClient => _syncController.chaoxingClient;
  BackgroundReminderGateway get backgroundReminderGateway =>
      _reminderController.backgroundReminderGateway;
  late final PersonalStateDirectWritesRepository _personalStateDirectWrites;
  late final DeviceSettingsAndFenceRepository _deviceSettings;
  final bool _manageBackgroundSchedule;
  final String? nativeLeaseOwner;
  NotificationRemoteStartContext? get notificationRemoteStart =>
      _syncController.notificationRemoteStart;
  int? get backgroundSignalVersion =>
      _reminderController.backgroundSignalVersion;
  bool get reminderHistoryEnabled => _reminderController.reminderHistoryEnabled;
  bool get nativeReminderDeliveryEnabled =>
      _sessionController.nativeReminderDeliveryEnabled;
  PersonalWorkspace personal = PersonalWorkspace();
  StudyNotebook notebook = StudyNotebook();
  HomeFilters homeFilters = const HomeFilters();
  CourseNoticeCollection _courseNotices = CourseNoticeCollection();
  CourseChapterCatalog _courseChapters = CourseChapterCatalog();

  CourseNoticeCollection get courseNotices => _courseNotices;
  int get unreadCourseNoticeCount => _courseNotices.primaryUnreadCount;
  CourseChapterCatalog get courseChapters => _courseChapters;
  int get pendingChapterSectionCount => _courseChapters.totalPendingSections;
  bool get isChapterSyncing => _syncController.isChapterSyncing;
  String? get chapterSyncProgressText =>
      _syncController.chapterSyncProgressText;

  String exportSanitizedSyncDiagnostics() =>
      _syncController.exportSanitizedSyncDiagnostics();

  Future<void>? _filterWrites;

  final ManualCloudSyncEngine _manualCloudSync;
  final SettingsCloudSyncEngine _settingsCloudSync;
  CloudSyncSettings _cloudSettings = (metadata: null, alternateKey: false);
  String? _cloudSettingsAccountHash;
  bool _cloudHasKey = false, _cloudBusy = false, _cloudStorageFailed = false;
  bool _cloudPauseRequested = false;
  int _cloudRevision = 0;
  bool _cloudForeground = false;
  Timer? _cloudAutoTimer;
  int _cloudAutoRequest = 0;
  int? _cloudSettingsPendingEpoch;
  ({int epoch, DateTime at})? _lastForegroundCloudRequest;
  CloudSyncResult? _lastCloudResult;
  CloudSyncStatus? _lastCloudSettingsStatus;
  int get courseworkCloudSyncDropped => _courseworkCloudSyncDropped;
  int get courseworkCloudSyncUnabsorbed => _courseworkCloudSyncUnabsorbed;
  var _courseworkCloudSyncDropped = 0;
  var _courseworkCloudSyncUnabsorbed = 0;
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
  _PendingCloudPublication? _cloudPublication;
  Future<bool>? _republishInFlight;
  String? get _reminderReplanAccountHash =>
      _sessionController.reminderReplanAccountHash;
  set _reminderReplanAccountHash(String? value) =>
      _sessionController.setReminderReplanAccountHash(value);
  ({int accountEpoch, int revision, Future<CloudSyncResult> result})?
  _cloudFlight;

  ManualCloudSyncState get cloudSyncState {
    final active =
        _authenticated &&
        !_loginRunning &&
        _cloudSettingsAccountHash != null &&
        _cloudSettingsAccountHash == _accountHash;
    final metadata = active ? _cloudSettings.metadata : null;
    return ManualCloudSyncState(
      isConfigured: _manualCloudSync.transport.isConfigured,
      enabled: !_cloudPauseRequested && (metadata?.enabled ?? false),
      hasRecoveryCode: active && _cloudHasKey,
      isSyncing: active && _cloudBusy,
      pendingCount: metadata?.dirtyEntryIds.length ?? 0,
      lastSyncedAt: metadata?.lastSyncedAt,
      lastResult: active ? _lastCloudResult : null,
      hasStorageError: active && _cloudStorageFailed,
      settingsStatus: active ? _lastCloudSettingsStatus : null,
    );
  }

  /// Generates a device-independent ID. Existing entry IDs stay valid.
  String newManualEntryId() {
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'm-${_clock().millisecondsSinceEpoch}-$suffix';
  }

  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      _queueCloudSync(_CloudSyncAction.newKey);

  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) {
    final CloudSyncRecoveryCode parsed;
    try {
      parsed = CloudSyncRecoveryCode.parse(code);
    } on CloudSyncCryptoException {
      return Future.value(_cloudResult(CloudSyncStatus.invalidLocalData));
    }
    return _queueCloudSync(_CloudSyncAction.recovery, recovery: parsed);
  }

  Future<CloudSyncResult> resumeCloudSync() =>
      _queueCloudSync(_CloudSyncAction.resume);

  Future<CloudSyncResult> syncManualEntriesNow() {
    final flight = _cloudFlight;
    if (flight != null &&
        flight.accountEpoch == _generation &&
        flight.revision == _cloudRevision) {
      return flight.result;
    }
    return _queueCloudSync(_CloudSyncAction.sync);
  }

  bool get hasUnsyncedCloudChanges =>
      cloudSyncState.pendingCount != 0 || hasUnconfirmedCloudSettings;

  bool get hasUnconfirmedCloudSettings =>
      _authenticated &&
      _cloudSettingsAccountHash == _accountHash &&
      _cloudSettings.metadata != null &&
      _settingsCloudSync.transport.isConfigured &&
      (_cloudSettingsPendingEpoch == _generation ||
          _lastCloudSettingsStatus != CloudSyncStatus.synced);

  void setCloudForegroundActive(bool active) =>
      _setCloudForegroundActive(active);

  /// The home refresh uses the same queue and account gate as settings sync.
  Future<CloudSyncStatus?> refreshCloudFromHome() => _refreshCloudFromHome();

  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) =>
      _disableCloudSync(forgetKey: forgetKey);

  Future<String?> exportCloudSyncRecoveryCode() =>
      _exportCloudSyncRecoveryCode();

  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      _saveHomeFilters(next, expectedEpoch);

  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => _saveNotebook(update, expectedEpoch);

  int get accountEpoch => _generation;
  int get reminderHistoryGeneration =>
      _reminderController.reminderHistoryGeneration;

  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _savePersonal(update, expectedEpoch);

  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) =>
      _markNoticeLocalRead(noticeId, read: read, expectedEpoch: expectedEpoch);

  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      _markAllNoticesLocalRead(noticeIds: noticeIds);

  Future<bool> syncCourseChapters({String? courseKey}) =>
      _syncController.syncCourseChapters(courseKey: courseKey);

  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => _createReminderFromNotice(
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
  }) => _createTodoFromChapterNode(
    snapshot,
    node,
    remindAt: remindAt,
    minutes: minutes,
    expectedEpoch: expectedEpoch,
  );

  List<AssignmentChange> get changes => _syncController.changes;
  set changes(List<AssignmentChange> value) => _syncController.changes = value;
  Set<String> _acknowledgedDeadlineChangeIds = <String>{};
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
  bool get _loginRunning => _sessionController.isLoginRunning;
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
  ({String? message, int source, String? pinError}) _facadeError = (
    message: null,
    source: 0,
    pinError: null,
  );
  String? get pinSaveError => _facadeError.pinError;
  String? get _error {
    return switch (_facadeError.source) {
      1 => _sessionController.errorMessage,
      2 => _syncController.errorMessage,
      3 => _reminderController.errorMessage,
      _ => _facadeError.message,
    };
  }

  set _error(String? value) {
    _facadeError = (message: value, source: 0, pinError: _facadeError.pinError);
  }

  void _setPinSaveError(String? value) {
    _facadeError = (
      message: _facadeError.message,
      source: _facadeError.source,
      pinError: value,
    );
  }

  String? get _account => _sessionController.account;
  String? get _chaoxingDisplayName => _sessionController.displayName;
  String? get _chaoxingAvatarUrl => _sessionController.avatarUrl;
  DateTime? get _lastSyncAt => _syncController.rawLastSyncAt;
  List<Assignment> get _assignments => _syncController.rawAssignments;
  bool get _nativeReminderAvailable =>
      _sessionController.nativeReminderAvailable;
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
  final Set<String> _unfollowed = {};
  PinnedAssignments _pinned = const PinnedAssignments.empty();
  LocalCourseworkState _courseworkState = const LocalCourseworkState.empty();
  CourseTermPreferences _courseTermPreferences =
      const CourseTermPreferences.empty();
  CourseTermCatalog? _termCatalogCache;
  bool _pinsNeedSave = false;
  static const _pinSaveError = '置顶更改未保存，请稍后重试';
  bool get _journalRestoreFailed => _sessionController.journalRestoreFailed;
  set _journalRestoreFailed(bool value) =>
      _sessionController.setJournalRestoreFailed(value);

  static String pinKeyOf(Assignment assignment) =>
      AssignmentPersonalStateCoordinator.pinKeyOf(assignment);

  static String manualPinKeyOf(ManualEntry entry) => entry.pinKey;

  final _pendingPinChanges =
      <({int epoch, PinnedAssignments? Function(PinnedAssignments) apply})>[];

  PinnedAssignments get pinnedAssignments {
    var pins = _pinned;
    for (final change in _pendingPinChanges) {
      if (change.epoch == _generation) pins = change.apply(pins) ?? pins;
    }
    return pins;
  }

  List<String> get pinnedKeys => pinnedAssignments.keys;
  bool get hasManualPinOrder => pinnedAssignments.manuallyOrdered;
  LocalCourseworkState get courseworkState => _courseworkState;
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      _courseworkEntryFor(assignment);
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      _effectiveDeadlineFor(assignment);
  DateTime? manualDeadlineFor(Assignment assignment) =>
      _manualDeadlineFor(assignment);
  bool isLocallyCompleted(Assignment assignment) =>
      _isLocallyCompleted(assignment);
  bool isEffectivelyCompleted(Assignment assignment) =>
      _isEffectivelyCompleted(assignment);

  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      _latestDeadlineChangeFor(assignment);

  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      _activeDeadlineAlertFor(assignment);

  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      _acknowledgeDeadlineAlert(changeId);

  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      _setManualDeadline(assignment, at);

  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      _setLocallyCompleted(assignment, completed);

  /// Fires only when authentication status, account epoch, or account hash
  /// changes, so GoRouter does not re-evaluate redirects on filter/plan/sync
  /// ticks.
  Listenable get authListenable => _sessionController.authListenable;

  @override
  void notifyListeners() {
    if (_disposed) return;
    _sessionController.syncContextNotifierOnly();
    _syncController.syncStateNotifierOnly();
    _reminderController.syncNotifiersOnly();
    super.notifyListeners();
    _sessionController.notifyAuthIfChanged();
  }

  void _notify() => notifyListeners();

  bool isPinned(Assignment assignment) => _isPinned(assignment);

  Set<String>? _pinnableKeysCache;
  int? _pinnableKeysCacheMinute;

  bool canTogglePin(Assignment assignment) => _canTogglePin(assignment);

  Future<bool> togglePin(Assignment assignment) => _togglePin(assignment);

  bool isManualPinned(ManualEntry entry) => _isManualPinned(entry);

  bool canToggleManualPin(ManualEntry entry) => _canToggleManualPin(entry);

  Future<bool> toggleManualPin(ManualEntry entry) => _toggleManualPin(entry);

  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      _reorderPinned(visibleOrderedKeys);

  List<CourseRef> get courses => _syncController.courses;
  bool follows(String key) => !_unfollowed.contains(key);
  CourseTermPreferences get courseTermPreferences => _courseTermPreferences;

  CourseTermCatalog get termCatalog => _termCatalog;

  bool isCourseActive(String key) => _isCourseActive(key);

  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      _setCourseManualTerm(courseKey, term);

  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      _setCourseArchiveMode(courseKey, mode);

  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => _batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );

  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      _setCourseBlockMode(courseKey, mode);

  Future<bool> dismissCourseRecall(String courseKey) =>
      _dismissCourseRecall(courseKey);

  Future<bool> archivePastCourses() => _archivePastCourses();

  List<CourseworkGroup>? _courseworkGroupsCache;
  List<CourseworkGroup>? _localRecordGroupsCache;
  List<Assignment>? _courseworkSourcesCache;
  List<Assignment>? _statsAssignmentsCache;

  List<CourseworkGroup> get localRecordGroups => _localRecordGroups;

  List<CourseworkGroup> get courseworkGroups => _courseworkGroups;

  List<Assignment> get courseAssignments => _courseAssignments;

  /// Original primary records for statistics across followed courses.
  ///
  /// Uses all non-hidden followed records so past/archived terms remain
  /// inspectable via [statsAssignmentsForScope].
  List<Assignment> get statsAssignments => _statsAssignments;

  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _statsAssignmentsForScope(scope, now: now);

  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _homeCatalogAssignmentsWithSelectedCourse(selectedCourseKey);

  List<CourseworkGroup> get hiddenCourseworkGroups => _hiddenCourseworkGroups;

  List<CourseworkGroup> get localCourseTaskGroups => _localCourseTaskGroups;

  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      _courseworkGroupFor(assignmentId);
  bool get notificationPrivacyPending =>
      _reminderController.notificationPrivacyPending;
  int get campusPrivacyCleanupRevision =>
      _reminderController.campusPrivacyCleanupRevision;
  bool get notificationDetails => _reminderController.notificationDetails;
  Future<void> saveNotificationDetails(bool value) =>
      _reminderController.saveNotificationDetails(value);

  DisplayPreferences display = const DisplayPreferences();
  Future<void>? _displayWrites;

  Future<String?> saveDisplay(DisplayPreferences next) => _saveDisplay(next);

  List<Assignment> get visibleAssignments => _syncController.visibleAssignments;
  List<Assignment> get _homePreviewAssignments =>
      _syncController.rawHomePreviewAssignments;

  bool get hadCacheBeforeLastSync => _syncController.hadCacheBeforeLastSync;

  AssignmentSyncProgress? get homeSyncProgress =>
      _syncController.homeSyncProgress;

  List<Assignment> get homeDisplayAssignments =>
      _syncController.homeDisplayAssignments;

  /// Complete scoped source catalog for the home list, including submitted
  /// homework and ended exams. It retains notice sources for display-time
  /// ordering and stays consistent while a sync preview is published;
  /// current-todo callers continue to use [homeDisplayAssignments].
  List<Assignment> get homeCatalogAssignments =>
      _syncController.homeCatalogAssignments;

  AssignmentDisplayIndex get homeDisplayIndex =>
      _syncController.homeDisplayIndex;

  void _invalidateHomeDisplayIndex() {
    _syncController.invalidateHomeDisplayIndex();
  }

  void _clearPersonalDerivedCaches() {
    _termCatalogCache = null;
    _courseworkGroupsCache = null;
    _localRecordGroupsCache = null;
    _courseworkSourcesCache = null;
    _statsAssignmentsCache = null;
    _pinnableKeysCache = null;
    _pinnableKeysCacheMinute = null;
  }

  bool isHomeDeadlinePending(String assignmentId) =>
      _syncController.isHomeDeadlinePending(assignmentId);

  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _syncController.isHomeAssignmentPreviewOnly(assignmentId);

  Future<void> followCourse(String key, bool followed) =>
      _followCourse(key, followed);

  Assignment? findAssignment(String assignmentId) =>
      _findAssignment(assignmentId);

  /// Resolves either visible or hidden assignments on the current account,
  /// allowing read-only detail inspection and restore without exposing hidden
  /// records to [findAssignment] notification or visit callers.
  Assignment? findAnyAssignment(String assignmentId) =>
      _findAnyAssignment(assignmentId);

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

  /// Stopping is explicit: it invalidates the current operation and cancels
  /// transport before the serial cleanup queue, so a cancelled fetch can never
  /// be committed as a successful empty sync.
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

  Map<String, String> get knownCourseNamesByKey => {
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
      setAssignmentsHidden([assignmentId], completed);

  Future<bool> hideAssignment(String assignmentId) =>
      setAssignmentsHidden([assignmentId], true);

  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => _setAssignmentsHidden(assignmentIds, hidden);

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

  /// Reloads durable sync timestamps and journal records if a headless
  /// background check persisted newer state while this foreground store was idle.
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
    List<ReminderSubjectRef> subjectRefs = const [],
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

  Future<void> _run(Future<void> Function() action) => _operationQueue.run(
    action,
    isDisposed: () => _disposed,
    onStart: () {
      _error = null;
      notifyListeners();
    },
    onError: (error, _) async {
      if (error is LoginInterruptedException ||
          error is StaleSessionWriteException) {
        return;
      }
      _error = _friendlyError(error);
    },
    onFinally: () {
      _syncController.clearActiveSyncAndPreviewOnQueueFinally();
      if (!_disposed) notifyListeners();
    },
  );

  Future<T> _enqueueOperation<T>(Future<T> Function() action) =>
      _operationQueue.enqueue(action);

  _SessionSnapshot _captureSession({int? syncOperation}) =>
      _sessionController.captureSnapshot(syncOperation: syncOperation);

  bool _isSessionStateCurrent({
    required int epoch,
    String? account,
    bool checkAccount = false,
    String? accountHash,
    bool checkAccountHash = false,
    bool? expectedAuthenticated = true,
    bool requireNotDisposed = true,
    int? syncOperation,
  }) => _sessionController.isSessionStateCurrent(
    epoch: epoch,
    account: account,
    checkAccount: checkAccount,
    accountHash: accountHash,
    checkAccountHash: checkAccountHash,
    expectedAuthenticated: expectedAuthenticated,
    requireNotDisposed: requireNotDisposed,
    syncOperation: syncOperation,
  );

  bool _isSessionCurrent(_SessionSnapshot snap) =>
      _sessionController.isSessionCurrent(snap);

  Future<bool> Function() _scopedWriteGateFor(_SessionSnapshot snap) =>
      _sessionController.scopedWriteGateFor(snap);

  Future<T> _runSerializedSideEffect<T>(
    _SessionSnapshot snap,
    Future<T> Function() action, {
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) => _sessionController.runSerializedSideEffect(
    snap,
    action,
    rejectedMessage: rejectedMessage,
  );

  String _friendlyError(Object error) =>
      DomainErrorMessages.friendlyMessageFromObject(error);

  SyncCollaborationHooks _buildSyncHooks() => SyncCollaborationHooks(
    refreshChaoxingSession: ({syncOperation}) =>
        _sessionController.refreshChaoxingSession(syncOperation: syncOperation),
    needsProfileRecovery: () => _sessionController.needsProfileRecovery,
    setNeedsProfileRecovery: _sessionController.setNeedsProfileRecovery,
    setJournalRestoreFailed: _sessionController.setJournalRestoreFailed,
    addRecoveryWarning: _sessionController.addRecoveryWarning,
    readRepublishInFlight: () => _republishInFlight,
    republishCloudStateIfPending: _republishCloudStateIfPending,
    readCourseNotices: () => _courseNotices,
    writeCourseNotices: (next) {
      _courseNotices = next;
    },
    readCourseChapters: () => _courseChapters,
    writeCourseChapters: (next) {
      _courseChapters = next;
    },
    readCourseworkState: () => _courseworkState,
    writeCourseworkState: (next) {
      _courseworkState = next;
    },
    reconcileCourseworkState: _reconcileCourseworkState,
    readCourseTermPreferences: () => _courseTermPreferences,
    readUnfollowedCourses: () => _unfollowed,
    followsCourse: follows,
    isCourseActive: isCourseActive,
    findVisibleAssignment: findAssignment,
    readCourseAssignments: () => courseAssignments,
    isPreScopedCourseAssignments: (sources) =>
        identical(sources, _courseworkSourcesCache),
    readHomeCatalogAssignments: () => homeCatalogAssignments,
    readHomeDisplayIndex: () => homeDisplayIndex,
    readAccountEpoch: () => accountEpoch,
    invokeReconcileExternalSyncState: reconcileExternalSyncState,
    onDerivedCachesInvalidated: _clearPersonalDerivedCaches,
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
    onSyncErrorUpdated: (next) {
      if (next != null) {
        _facadeError = (
          message: null,
          source: 2,
          pinError: _facadeError.pinError,
        );
      } else if (_facadeError.source == 2) {
        _facadeError = (
          message: null,
          source: 0,
          pinError: _facadeError.pinError,
        );
      }
    },
    onQueuedOperationStart: () {
      _facadeError = (
        message: null,
        source: 0,
        pinError: _facadeError.pinError,
      );
    },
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
    },
    deferRestoreToPendingCloudPublication: (newAccountHash) {
      final pending = _cloudPublication;
      if (pending?.accountHash == newAccountHash) {
        pending!.reloadAccount = true;
        return true;
      }
      return false;
    },
    hasPendingCloudPublication: () => _cloudPublication != null,
    republishCloudStateIfPending: _republishCloudStateIfPending,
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
    syncedCourseworkKeys: _syncedCourseworkKeys,
    readCurrentNotebook: () => notebook,
    markCloudPublication:
        (
          accountHash, {
          refreshAll = false,
          reloadAccount = false,
          retryBackupReload = false,
          previousNotebook,
        }) => _markCloudPublication(
          accountHash,
          refreshAll: refreshAll,
          reloadAccount: reloadAccount,
          retryBackupReload: retryBackupReload,
          previousNotebook: previousNotebook,
        ),
    clearReturnCheckAfterBackupRestore: () {
      _syncController.returnCheckTracker.clearAfterBackupRestore();
      _syncController.syncStateNotifierOnly();
    },
    onLogoutImmediateReset: () {
      _cancelForegroundCloudRequest();
      _cloudSettingsAccountHash = null;
      _cloudPauseRequested = false;
      _lastCloudResult = null;
      _lastCloudSettingsStatus = null;
      _setPinSaveError(null);
      _syncController.handleLogoutImmediateReset();
      _reminderController.handleLogoutImmediateReset();
      _acknowledgedDeadlineChangeIds = <String>{};
    },
    recordFailedNativeLogoutCleanup:
        _reminderController.recordFailedNativeLogoutCleanup,
    markPrivacyCleanupPending: _reminderController.markPrivacyCleanupPending,
    hasPendingNativeCleanupAccounts: () =>
        _reminderController.hasPendingNativeCleanupAccounts,
    reconcileBackgroundControls:
        _reminderController.reconcileBackgroundControls,
    onCloudCheckpointRecoveryCleared: () {
      _lastCloudResult = null;
      _lastCloudSettingsStatus = null;
    },
    onSessionErrorUpdated: (next) {
      if (next != null) {
        _facadeError = (
          message: null,
          source: 1,
          pinError: _facadeError.pinError,
        );
      } else if (_facadeError.source == 1) {
        _facadeError = (
          message: null,
          source: 0,
          pinError: _facadeError.pinError,
        );
      }
    },
    onQueuedOperationStart: () {
      _facadeError = (
        message: null,
        source: 0,
        pinError: _facadeError.pinError,
      );
    },
    onQueuedOperationFinally:
        _syncController.clearActiveSyncAndPreviewOnQueueFinally,
    onPublish: notifyListeners,
  );

  ReminderCollaborationHooks _buildReminderHooks() =>
      ReminderCollaborationHooks(
        republishCloudStateIfPending: _republishCloudStateIfPending,
        prunePins: _prunePins,
        readCourseAssignments: () => courseAssignments,
        readAllAccountAssignments: () => <Assignment>[
          ..._assignments,
          ..._hiddenAssignments,
        ],
        readEffectiveHiddenAssignmentIds: _effectiveHiddenAssignmentIds,
        readUnfollowedCourseKeys: () => _unfollowed,
        readCourseworkState: () => _courseworkState,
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
        onReminderErrorUpdated: (next) {
          if (next != null) {
            _facadeError = (
              message: null,
              source: 3,
              pinError: _facadeError.pinError,
            );
          } else if (_facadeError.source == 3) {
            _facadeError = (
              message: null,
              source: 0,
              pinError: _facadeError.pinError,
            );
          }
        },
        onQueuedOperationStart: () {
          _facadeError = (
            message: null,
            source: 0,
            pinError: _facadeError.pinError,
          );
        },
        onQueuedOperationFinally:
            _syncController.clearActiveSyncAndPreviewOnQueueFinally,
        onPublish: notifyListeners,
      );

  @override
  void dispose() {
    _sessionController.markDisposing();
    _syncController.markDisposing();
    _reminderController.markDisposing();
    _cancelForegroundCloudRequest();
    _syncController.cancelForDispose();
    repository.dispose();
    _reminderController.dispose();
    _syncController.dispose();
    _sessionController.dispose();
    _operationQueue.dispose();
    super.dispose();
  }
}

typedef _SessionSnapshot = SessionSnapshot;
