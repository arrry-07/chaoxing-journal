import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:crypto/crypto.dart' show sha256;

import '../app/app_version.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import '../domain/serial_operation_queue.dart';
import '../domain/session/session_controller.dart';
import '../local/local_assignment_repository.dart';
import '../local/native_shared_prefs_adapter.dart';
import '../local/shared_prefs_device_settings_repository.dart';
import '../local/shared_prefs_personal_state_direct_writes_repository.dart';
import '../local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import '../local/shared_prefs_sync_metadata_repository.dart';
import 'local_notification_service.dart';
import 'manual_attachment_service.dart';
import 'personal_file_service.dart';
import 'secure_session_store.dart';
import 'widget_snapshot_service.dart';
import 'background_reminder_gateway.dart';
import 'cloud_sync_transport.dart';
import 'assignment_sync_coordinator.dart';
import 'external_link_service.dart';
import 'manual_cloud_sync_engine.dart';
import 'settings_cloud_sync_engine.dart';

part 'assignment_store_personal.dart';
part 'assignment_store_session.dart';
part 'assignment_store_sync.dart';
part 'assignment_store_reminders.dart';
part 'assignment_store_foreground_sync.dart';

class ReturnCheckConfirmation {
  const ReturnCheckConfirmation({
    required this.id,
    required this.accountEpoch,
    required this.assignmentId,
    required this.title,
    required this.message,
    required this.confirmedAt,
  });

  final int id;
  final int accountEpoch;
  final String assignmentId;
  final String title;
  final String message;
  final DateTime confirmedAt;
}

class BackgroundCheckResult {
  const BackgroundCheckResult({
    required this.success,
    required this.skipped,
    required this.nextTargetAt,
    this.message,
    this.skipReason,
    this.remoteReadInvoked = false,
  });

  static const outsideWindowSkipReason = 'outsideWindow';

  final bool success;
  final bool skipped;
  final DateTime? nextTargetAt;
  final String? message;
  final String? skipReason;
  final bool remoteReadInvoked;
}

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
  static const _networkRetryCooldown = Duration(minutes: 2);

  AssignmentStore({
    required SecureSessionStore sessionStore,
    required this.notificationService,
    Future<void> Function()? cancelCampusDetails,
    required this.widgetSnapshotService,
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
    this.notificationRemoteStart,
    this.backgroundSignalVersion,
    this.reminderHistoryEnabled = false,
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
       chaoxingClient =
           chaoxingClient ??
           ChaoxingLocalClient(
             clock: clock,
             sessionVerifier: ExternalLinkService.verifySession,
             debugLogger: debugPrint,
             debugMode: kDebugMode,
           ),
       backgroundReminderGateway = backgroundReminderGateway,
       _manageBackgroundSchedule = manageBackgroundSchedule,
       _cancelCampusDetails = cancelCampusDetails,
       _logRecorder = logRecorder ?? AppLogRecorder.foreground,
       _clock = clock ?? DateTime.now,
       _appVersionCode = appVersionCode ?? AppVersion.code,
       _manualCloudSync = ManualCloudSyncEngine(
         transport: cloudSyncTransport ?? SupabaseCloudSyncTransport(),
         clock: clock,
       ),
       _settingsCloudSync = SettingsCloudSyncEngine(
         cloudSettingsTransport ?? SupabaseCloudSettingsTransport(),
       ) {
    _personalStateDirectWrites =
        personalStateDirectWrites ??
        SharedPrefsPersonalStateDirectWritesRepository(
          repository: this.repository,
        );
    _reminderSettingsDirectWrites =
        reminderSettingsDirectWrites ??
        SharedPrefsReminderSettingsDirectWritesRepository(
          repository: this.repository,
        );
    _syncMetadata =
        syncMetadata ??
        SharedPrefsSyncMetadataRepository(repository: this.repository);
    _deviceSettings =
        deviceSettings ??
        SharedPrefsDeviceSettingsRepository(repository: this.repository);
    _operationQueue = SerialOperationQueue();
    _sessionController = SessionController(
      sessionStore: sessionStore,
      accountSessionRepository: this.repository,
      reminderSettingsDirectWrites: _reminderSettingsDirectWrites,
      chaoxingClient: this.chaoxingClient,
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
    _sessionController.bindHooks(_buildSessionHooks());
    this.chaoxingClient.onVerificationProbe = _recordVerificationProbe;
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

  final DateTime Function() _clock;
  final AppLogRecorder _logRecorder;
  late final SerialOperationQueue _operationQueue;
  late final SessionController _sessionController;

  SessionController get sessionController => _sessionController;
  SessionReadPort get session => _sessionController;
  SerialOperationQueue get operationQueue => _operationQueue;

  SecureSessionStore get sessionStore => _sessionController.sessionStore;
  final LocalNotificationService notificationService;
  final Future<void> Function()? _cancelCampusDetails;
  final WidgetSnapshotService widgetSnapshotService;
  PersonalFileService get personalFileService =>
      _sessionController.personalFileService;
  final ManualAttachmentService manualAttachmentService;
  final LocalAssignmentRepository repository;
  final ChaoxingLocalClient chaoxingClient;
  final BackgroundReminderGateway backgroundReminderGateway;
  late final PersonalStateDirectWritesRepository _personalStateDirectWrites;
  late final ReminderSettingsDirectWritesRepository
  _reminderSettingsDirectWrites;
  late final SyncMetadataRepository _syncMetadata;
  late final DeviceSettingsAndFenceRepository _deviceSettings;
  final bool _manageBackgroundSchedule;
  final String? nativeLeaseOwner;
  final NotificationRemoteStartContext? notificationRemoteStart;
  final int? backgroundSignalVersion;
  final bool reminderHistoryEnabled;
  bool get nativeReminderDeliveryEnabled =>
      _sessionController.nativeReminderDeliveryEnabled;
  PersonalWorkspace personal = PersonalWorkspace();
  StudyNotebook notebook = StudyNotebook();
  HomeFilters homeFilters = const HomeFilters();
  CourseNoticeCollection _courseNotices = CourseNoticeCollection();
  CourseChapterCatalog _courseChapters = CourseChapterCatalog();
  bool _isChapterSyncing = false;
  String? _chapterSyncProgressText;

  CourseNoticeCollection get courseNotices => _courseNotices;
  int get unreadCourseNoticeCount => _courseNotices.primaryUnreadCount;
  CourseChapterCatalog get courseChapters => _courseChapters;
  int get pendingChapterSectionCount => _courseChapters.totalPendingSections;
  bool get isChapterSyncing => _isChapterSyncing;
  String? get chapterSyncProgressText => _chapterSyncProgressText;

  String exportSanitizedSyncDiagnostics() => _exportSanitizedSyncDiagnostics();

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
  int get reminderHistoryGeneration => _reminderHistoryGeneration;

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
      _syncCourseChapters(courseKey: courseKey);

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

  List<AssignmentChange> _changes = const [];
  List<AssignmentChange> get changes => _changes;
  set changes(List<AssignmentChange> value) =>
      _changes = List.unmodifiable(value);
  Set<String> _acknowledgedDeadlineChangeIds = <String>{};
  String? returnCheckMessage;
  String? _visitedAssignment;
  int? _visitGeneration;
  int _nextVisitTicket = 0;
  int? _activeVisitTicket;
  bool _visitLeftApp = false;
  int _nextConfirmationId = 0;
  ReturnCheckConfirmation? _pendingReturnConfirmation;

  ({int accountEpoch, DateTime observedAt, String? assignmentId})?
  _lastQuickRefreshDiscovery;
  ({int accountEpoch, DateTime observedAt, String? assignmentId})?
  get lastQuickRefreshDiscovery => _lastQuickRefreshDiscovery;

  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      _pendingReturnConfirmation;

  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      _consumeReturnCheckConfirmation();

  void beginAssignmentVisit(String id) => _beginAssignmentVisit(id);

  void cancelAssignmentVisit(String id) => _cancelAssignmentVisit(id);

  void markAssignmentVisitLeftApp() => _markAssignmentVisitLeftApp();

  void dismissReturnCheck() => _dismissReturnCheck();

  Future<void> checkReturnedAssignment() => _checkReturnedAssignment();

  SyncReport syncReport = const SyncReport();
  SyncEvidenceProbes _lastSyncEvidence = const SyncEvidenceProbes.empty();
  ({
    int generation,
    SyncReport report,
    BackgroundSyncTrigger trigger,
    _SyncRequest request,
    bool preferIncrementalDetails,
  })?
  _verificationRetry;
  List<SyncSourceResult> _lastSyncSourceResults = const [];
  int get _generation => _sessionController.epoch;
  bool get _disposed => _sessionController.isDisposed;
  bool get _loginRunning => _sessionController.isLoginRunning;
  String get syncSummary => _syncSummary;

  bool get hasWidgetWarningOnly => _warningBuckets.hasWidgetWarningOnly(
    hasRecoveryWarnings: _recoveryWarnings.isNotEmpty,
    hasOperationError: _error != null,
    hasRepositoryRecoveryWarning: repository.recoveryWarning != null,
  );

  bool get hasNonQuietServiceWarning =>
      _warningBuckets.isNotEmpty && !hasWidgetWarningOnly;
  bool get _authenticated => _sessionController.isAuthenticated;
  bool get _loading => _operationQueue.isBusy;
  bool get _agreementAccepted => _sessionController.agreementAccepted;
  ({String? message, bool showSessionError}) _facadeError = (
    message: null,
    showSessionError: false,
  );
  String? get _error => _facadeError.showSessionError
      ? _sessionController.errorMessage
      : _facadeError.message;
  set _error(String? value) {
    _facadeError = (message: value, showSessionError: false);
  }

  String? get _account => _sessionController.account;
  String? get _chaoxingDisplayName => _sessionController.displayName;
  String? get _chaoxingAvatarUrl => _sessionController.avatarUrl;
  DateTime? _lastSyncAt;
  List<int> _reminderOffsetsMinutes = ReminderRulePolicy.defaultOffsetsMinutes;
  bool _allowUrgentDeadlineNightBreakthrough = false;
  String _deadlineChannelId = LocalNotificationService.assignmentV3Channel;
  bool _migratedDeadlineChannelToV3ThisRestore = false;
  BackgroundCheckSettings _backgroundCheckSettings =
      const BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: defaultAutoSyncIntervalMinutes,
        notificationListenerEnabled: false,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: false,
      );
  final List<Assignment> _assignments = [];
  final int _appVersionCode;
  bool _pendingVersionUpgradeRefresh = false;
  bool _autoSyncRunning = false;
  bool get _nativeReminderAvailable =>
      _sessionController.nativeReminderAvailable;
  bool _reminderHistoryReady = false;
  int _reminderHistoryGeneration = 0;
  String? get _accountHash => _sessionController.accountHash;
  int get _nativeSessionEpoch => _sessionController.nativeSessionEpoch;
  DateTime? _serverBackoffUntil;
  String? _backgroundWarning;

  bool get isAuthenticated => _authenticated;
  bool get isLoading => _loading;
  bool get agreementAccepted => _agreementAccepted;
  final ReminderWarningBuckets _warningBuckets = ReminderWarningBuckets();
  List<String> get _recoveryWarnings => _sessionController.recoveryWarnings;
  List<String> get serviceWarnings => _warningBuckets.serviceWarnings;
  List<String> get manualSaveWarnings => _warningBuckets.manualSaveWarnings;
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

  List<Assignment> _hiddenAssignments = [];
  List<Assignment> get hiddenAssignments =>
      List.unmodifiable(_hiddenAssignments);
  DateTime? _lastSyncAttemptAt;
  String? get account => _account;
  String? get accountHash => _accountHash;
  int get nativeSessionEpoch => _nativeSessionEpoch;
  String? get profileAvatarUrl => _chaoxingAvatarUrl;

  String get profileDisplayName => _profileDisplayName;

  DateTime? get lastSyncAt => _effectiveLastSyncAt;
  int get autoSyncIntervalMinutes => _backgroundCheckSettings.enabled
      ? _backgroundCheckSettings.intervalMinutes
      : 0;
  int get backgroundCheckIntervalMinutes =>
      _backgroundCheckSettings.intervalMinutes;
  bool get backgroundCheckEnabled => _backgroundCheckSettings.enabled;
  bool get notificationListenerEnabled =>
      _backgroundCheckSettings.notificationListenerEnabled;
  bool get newAssignmentReminderEnabled =>
      _backgroundCheckSettings.newAssignmentReminderEnabled;
  bool get allowUrgentDeadlineNightBreakthrough =>
      _allowUrgentDeadlineNightBreakthrough;
  String get activeDeadlineChannelId => _deadlineChannelId;
  bool get isUsingV3DeadlineChannel =>
      _deadlineChannelId == LocalNotificationService.assignmentV3Channel;
  bool get isUsingV2DeadlineChannel =>
      _deadlineChannelId == LocalNotificationService.assignmentV2Channel;
  String? get backgroundWarning => _backgroundWarning;
  DateTime? get nextBackgroundCheckAt => _nextBackgroundCheckAt;

  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      _inspectBackgroundReminderHealth();

  List<int> get reminderOffsetsMinutes =>
      List.unmodifiable(_reminderOffsetsMinutes);
  List<Assignment> get assignments => List.unmodifiable(_assignments);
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

  List<CourseRef> _courses = const [];
  List<CourseRef> get courses => _courses;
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
  bool _privacyCleanupPending = false;
  int _campusPrivacyCleanupRevision = 0;
  final Set<String> _pendingNativeCleanupAccounts = <String>{};
  bool get notificationPrivacyPending => _privacyCleanupPending;
  int get campusPrivacyCleanupRevision => _campusPrivacyCleanupRevision;
  bool get notificationDetails => notificationService.showDetails;
  Future<void> saveNotificationDetails(bool value) =>
      _saveNotificationDetails(value);

  DisplayPreferences display = const DisplayPreferences();
  Future<void>? _displayWrites;
  bool _widgetThemeSyncPending = false;

  Future<String?> saveDisplay(DisplayPreferences next) => _saveDisplay(next);

  List<Assignment> get visibleAssignments => _visibleAssignments;
  AssignmentSyncProgress? _homeSyncProgress;
  List<Assignment> _homePreviewAssignments = [];
  Set<String> _homePendingDeadlineIds = {};
  AssignmentSyncProgress? _queuedHomeProgress;
  Timer? _homeProgressTimer;
  bool _hadCacheBeforeLastSync = false;

  bool get hadCacheBeforeLastSync => _hadCacheBeforeLastSync;

  AssignmentSyncProgress? get homeSyncProgress => _homeSyncProgress;

  List<Assignment> get homeDisplayAssignments => _homeDisplayAssignments;

  /// Complete scoped source catalog for the home list, including submitted
  /// homework and ended exams. It retains notice sources for display-time
  /// ordering and stays consistent while a sync preview is published;
  /// current-todo callers continue to use [homeDisplayAssignments].
  List<Assignment> get homeCatalogAssignments => _homeCatalogAssignments;

  List<Assignment>? _homeCatalogCache;
  AssignmentDisplayIndex? _homeDisplayIndex;
  Set<String>? _persistedIdsCache;
  Set<String>? _previewIdsCache;

  AssignmentDisplayIndex get homeDisplayIndex => _resolveHomeDisplayIndex;

  void _invalidateHomeDisplayIndex() {
    _termCatalogCache = null;
    _homeCatalogCache = null;
    _homeDisplayIndex = null;
    _courseworkGroupsCache = null;
    _localRecordGroupsCache = null;
    _courseworkSourcesCache = null;
    _statsAssignmentsCache = null;
    _pinnableKeysCache = null;
    _pinnableKeysCacheMinute = null;
    _persistedIdsCache = null;
    _previewIdsCache = null;
  }

  bool isHomeDeadlinePending(String assignmentId) =>
      _homePendingDeadlineIds.contains(assignmentId);

  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _isHomeAssignmentPreviewOnly(assignmentId);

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

  Future<String?>? _syncInFlight;
  int _syncOperation = 0;
  bool _syncCancelled = false;
  bool _remoteReadInvoked = false;
  String? _syncSkipReason;
  int? _syncSkipReasonOperation;
  int? _syncSkipReasonGeneration;

  /// Stopping is explicit: it invalidates the current operation and cancels
  /// transport before the serial cleanup queue, so a cancelled fetch can never
  /// be committed as a successful empty sync.
  void cancelSynchronization() => _cancelSynchronization();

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
        retry.generation != _generation ||
        !identical(retry.report, syncReport)) {
      return syncAssignments();
    }
    return _syncAssignmentsForTrigger(
      retry.trigger,
      skipTaskEngineProbe: retry.request.skipTaskEngineProbe,
      preferIncrementalDetails: retry.preferIncrementalDetails,
      scope: retry.request.scope,
      targetedCourseKeys: retry.request.targetedCourseKeys,
      verificationResume: true,
      initialAllTerms: retry.request.initialAllTerms,
    );
  }

  Future<bool> verifySessionInBrowser({bool courseInspection = false}) =>
      chaoxingClient.verifyInBrowser(courseInspection: courseInspection);

  SyncDiagnostics get syncDiagnostics => chaoxingClient.diagnostics;

  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => chaoxingClient.requestTimings;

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
  }) => _syncAssignmentsForTrigger(
    trigger,
    skipTaskEngineProbe: skipTaskEngineProbe,
    preferIncrementalDetails: preferIncrementalDetails,
    scope: scope,
    targetedCourseKeys: targetedCourseKeys,
  );

  Future<void> refreshAssignments() => _run(_reloadJournal);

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
      _saveReminderRule(offsetsMinutes);

  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      _saveBackgroundCheckEnabled(enabled);

  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      _saveBackgroundCheckIntervalMinutes(minutes);

  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      _saveNotificationListenerEnabled(enabled);

  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      _saveNewAssignmentReminderEnabled(enabled);

  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) =>
      _saveAllowUrgentDeadlineNightBreakthrough(enabled);

  Future<bool> saveDeadlineChannelId(String channelId) =>
      _saveDeadlineChannelId(channelId);

  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => _sendTestDeadlineNotification(delayMillis: delayMillis);

  /// Reloads durable sync timestamps and journal records if a headless
  /// background check persisted newer state while this foreground store was idle.
  Future<bool> reconcileExternalSyncState() => _reconcileExternalSyncState();

  Future<bool> runDueAutoSync({DateTime? now}) => _runDueAutoSync(now: now);

  Future<BackgroundCheckResult> runBackgroundAutomaticCheck(
    BackgroundSyncTrigger trigger,
  ) => _runBackgroundAutomaticCheckAndRecord(trigger);

  Future<void> logout() => _sessionController.logout();

  @visibleForTesting
  void replaceAssignmentsForTest(List<Assignment> assignments) =>
      _replaceAssignmentsForTest(assignments);

  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const [],
  }) => _loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );

  Future<ReminderSubjectEvidence> inspectReminderSubjects(
    List<ReminderSubjectRef> refs,
  ) => _inspectReminderSubjects(refs);

  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => _explainReminder(kind: kind, id: id);

  Future<void> retryReminderRecovery() => _retryReminderRecovery();

  bool get _needsProfileRecovery => _sessionController.needsProfileRecovery;
  set _needsProfileRecovery(bool value) =>
      _sessionController.setNeedsProfileRecovery(value);

  _SessionSnapshot? _activeSyncSession;

  Future<void> _run(
    Future<void> Function() action, {
    bool automaticSync = false,
  }) => _operationQueue.run(
    action,
    isDisposed: () => _disposed,
    onStart: () {
      _error = null;
      notifyListeners();
    },
    onError: (error, _) =>
        _handleQueuedOperationError(error, automaticSync: automaticSync),
    onFinally: () {
      _activeSyncSession = null;
      _clearHomePreview();
      if (!_disposed) notifyListeners();
    },
  );

  Future<T> _enqueueOperation<T>(Future<T> Function() action) =>
      _operationQueue.enqueue(action);

  Future<void> _handleQueuedOperationError(
    Object error, {
    required bool automaticSync,
  }) async {
    if (error is LoginInterruptedException ||
        error is StaleSessionWriteException) {
      return;
    }
    final failedSyncSession = _activeSyncSession;
    if (error is SyncCancelledException) {
      // A stopped operation never advances full-success time and is not
      // merged as an empty snapshot. Already committed data stays committed.
      if (failedSyncSession != null &&
          (failedSyncSession.generation != _generation ||
              failedSyncSession.account != _account ||
              _disposed)) {
        return;
      }
      _error = AssignmentSyncCoordinator.cancelledMessage;
      syncReport = AssignmentSyncCoordinator.cancelledReport(
        syncReport,
        lastFullSuccessAt: _lastSyncAt,
        succeededCourses: chaoxingClient.succeededCourses,
        failedCourses: chaoxingClient.failedCourses,
      );
      _attachSyncTiming();
      if (SyncTimingRecorder.current?.reportStarted == true) {
        chaoxingClient.recordVerificationRetry(VerificationRetryOutcome.cancel);
      }
      try {
        await _persistSyncReport(
          session: failedSyncSession?.withoutSyncOperation(),
        );
      } catch (_) {
        // The in-memory cancelled phase still prevents a success claim.
      }
      return;
    }
    if (failedSyncSession != null &&
        (failedSyncSession.generation != _generation ||
            failedSyncSession.account != _account ||
            _disposed)) {
      return;
    }
    _error = _friendlyError(error);
    if (syncReport.phase == SyncPhase.running) {
      syncReport = AssignmentSyncCoordinator.failedReport(
        syncReport,
        lastAttemptAt: _lastSyncAttemptAt,
        lastFullSuccessAt: _lastSyncAt,
        readIssues: chaoxingClient.issues,
        error: error,
        message: _error!,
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
        await _updateServerBackoff(
          syncReport.issues,
          session: failedSyncSession,
          automatic: automaticSync,
        );
      } catch (_) {
        // Backoff mirror failure must not abort failure-report persistence or
        // poison the serial operation queue.
      }
      await _recordBackgroundAttempt(
        attemptedAt: syncReport.attemptedAt ?? _clock(),
        dataSucceeded:
            syncReport.lastDataSuccessAt?.isAfter(
              syncReport.attemptedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
            ) ??
            false,
        fullSucceeded: false,
        failure: _error,
      );
      try {
        await _persistSyncReport(session: failedSyncSession);
      } catch (_) {
        _error = '$_error；同步结果未能保存，请重试';
      }
    }
  }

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

  Future<void> _persistSyncReport({_SessionSnapshot? session}) {
    final snap = session ?? _captureSession();
    return _syncMetadata.saveSyncReport(
      syncReport,
      account: snap.authenticated ? snap.account : null,
      canCommit: _scopedWriteGateFor(snap),
    );
  }

  String _friendlyError(Object error) =>
      DomainErrorMessages.friendlyMessageFromObject(error);

  SessionCollaborationHooks _buildSessionHooks() => SessionCollaborationHooks(
    isSyncOperationActive: (syncOp) =>
        !_syncCancelled && syncOp == _syncOperation,
    clearServiceWarnings: _warningBuckets.clearAll,
    addServiceWarning: _warningBuckets.addServiceWarning,
    readServiceWarnings: () => _warningBuckets.serviceWarnings,
    prepareReminderHistorySession: _prepareReminderHistorySession,
    clearReminderHistorySessionState: () {
      _reminderHistoryReady = false;
      _reminderHistoryGeneration = 0;
    },
    retireReminderHistoryBeforeLogout: _retireReminderHistoryBeforeLogout,
    restoreAccountData: ({afterBackupImport = false}) =>
        _restoreAccountData(afterBackupImport: afterBackupImport),
    resetAccountMemoryState: _resetAccountMemoryState,
    onAccountRestoreFailed: () async {
      _assignments.clear();
      _hiddenAssignments = [];
      widgetSnapshotService.clock = _clock;
      widgetSnapshotService.courseworkState =
          const LocalCourseworkState.empty();
      widgetSnapshotService.termCatalog = null;
      if (_manageBackgroundSchedule) {
        try {
          await widgetSnapshotService.saveAssignmentsForContext(
            const [],
            authenticated: false,
            range: display.widgetRange,
          );
        } catch (widgetError) {
          debugPrint(
            '[WidgetSnapshot] restore_clear: ${widgetError.runtimeType}',
          );
        }
      }
    },
    afterSessionRestored: () async {
      await _reconcileBackgroundControls();
      await _syncLaunchVersionMarker();
      final legacyAssignmentVerified =
          await _maybeMigrateLegacyAssignmentSchedules();
      await _maybeMigrateLegacyManualSchedules(
        legacyAssignmentVerified: legacyAssignmentVerified,
      );
    },
    cancelPrivateNotifications: () => _cancelPrivateNotifications(),
    clearWidgetForAccountTransition: () async {
      widgetSnapshotService.clock = _clock;
      widgetSnapshotService.courseworkState =
          const LocalCourseworkState.empty();
      widgetSnapshotService.termCatalog = null;
      await widgetSnapshotService.saveAssignmentsForContext(
        const [],
        authenticated: false,
        range: display.widgetRange,
      );
    },
    readWidgetRange: () => display.widgetRange,
    onLoginStarting: () {
      cancelSynchronization();
      _visitedAssignment = null;
      _activeVisitTicket = null;
      _visitLeftApp = false;
      _pendingReturnConfirmation = null;
      returnCheckMessage = null;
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
    hasLocalAssignments: () =>
        _assignments.isNotEmpty || _hiddenAssignments.isNotEmpty,
    afterLoginCommitted: () async {
      _pendingVersionUpgradeRefresh = false;
      await _markCurrentAppVersionLaunched();
      await _reconcileBackgroundControls();
      await _maybeMigrateLegacyManualSchedules();
    },
    startPostLoginSync:
        ({
          required scope,
          required preferIncrementalDetails,
          required loginTiming,
          required initialAllTerms,
        }) => _syncAssignmentsForTrigger(
          BackgroundSyncTrigger.manual,
          skipTaskEngineProbe: true,
          scope: scope,
          preferIncrementalDetails: preferIncrementalDetails,
          loginTiming: loginTiming,
          initialAllTerms: initialAllTerms,
        ),
    shouldSkipPostLoginProfileHydration: () =>
        chaoxingClient.syncReadWasRestricted ||
        syncReport.phase == SyncPhase.cancelled ||
        syncReport.issues.any(
          (issue) =>
              issue.kind == SyncIssueKind.verificationRequired ||
              issue.kind == SyncIssueKind.rateLimited ||
              issue.circuitOpen,
        ),
    afterAssignmentsChanged: ({updateWidget = true}) =>
        _afterAssignmentsChanged(updateWidget: updateWidget),
    markReminderMutationPending: _markReminderMutationPending,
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
      _visitedAssignment = null;
      returnCheckMessage = null;
    },
    onLogoutImmediateReset: () {
      _cancelForegroundCloudRequest();
      _cloudSettingsAccountHash = null;
      _cloudPauseRequested = false;
      _lastCloudResult = null;
      _lastCloudSettingsStatus = null;
      cancelSynchronization();
      chaoxingClient.clearSession();
      _clearHomePreview(notify: true);
      _visitedAssignment = null;
      _activeVisitTicket = null;
      _visitLeftApp = false;
      _pendingReturnConfirmation = null;
      returnCheckMessage = null;
      changes = [];
      _termCatalogCache = null;
      _acknowledgedDeadlineChangeIds = <String>{};
    },
    recordFailedNativeLogoutCleanup: (outgoingAccountHash) async {
      _pendingNativeCleanupAccounts.add(outgoingAccountHash);
      await _persistNativeCleanupAccounts();
    },
    markPrivacyCleanupPending: () {
      _privacyCleanupPending = true;
    },
    hasPendingNativeCleanupAccounts: () =>
        _pendingNativeCleanupAccounts.isNotEmpty,
    reconcileBackgroundControls: _reconcileBackgroundControls,
    onCloudCheckpointRecoveryCleared: () {
      _lastCloudResult = null;
      _lastCloudSettingsStatus = null;
    },
    onSessionErrorUpdated: (next) {
      _facadeError = (message: null, showSessionError: next != null);
    },
    onQueuedOperationStart: () {
      _facadeError = (message: null, showSessionError: false);
    },
    onQueuedOperationFinally: () {
      _activeSyncSession = null;
      _clearHomePreview();
    },
    onPublish: notifyListeners,
  );

  @override
  void dispose() {
    if (chaoxingClient.onVerificationProbe == _recordVerificationProbe) {
      chaoxingClient.onVerificationProbe = null;
    }
    _sessionController.markDisposing();
    _cancelForegroundCloudRequest();
    _syncCancelled = true;
    _syncOperation++;
    repository.dispose();
    chaoxingClient.cancelActiveRequests();
    _clearHomePreview();
    _sessionController.dispose();
    _operationQueue.dispose();
    super.dispose();
  }
}

typedef _SessionSnapshot = SessionSnapshot;
