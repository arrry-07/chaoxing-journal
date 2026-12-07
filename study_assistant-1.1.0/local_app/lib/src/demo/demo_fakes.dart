import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:campus_client/campus_client.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:dio/dio.dart';
import 'package:journal_core/journal_core.dart';

import '../platform/campus_credential_store.dart';
import '../services/app_log_recorder.dart';
import '../services/app_update_controller.dart';
import '../services/app_update_service.dart';
import '../services/background_reminder_gateway.dart';
import '../services/backup_service.dart';
import '../services/cloud_sync_transport.dart';
import '../services/external_link_service.dart';
import '../services/feedback_submission_service.dart';
import '../services/local_notification_service.dart';
import '../services/manual_attachment_service.dart';
import '../services/permission_settings_service.dart';
import '../services/personal_file_service.dart';
import '../services/secure_session_store.dart';
import '../services/widget_snapshot_service.dart';
import 'demo_data_catalog.dart';

/// Pure in-memory session store for `DEMO_MODE=true`.
/// Never touches `FlutterSecureStorage`, Android Keystore, or WebView cookies.
class DemoSecureSessionStore extends SecureSessionStore {
  DemoSecureSessionStore({
    this.account,
    this.password,
    this.displayName,
    this.avatarUrl,
    Map<String, Uint8List>? cloudKeys,
  }) {
    if (cloudKeys != null) {
      for (final entry in cloudKeys.entries) {
        _cloudKeys[entry.key] = Uint8List.fromList(entry.value);
      }
    }
  }

  String? account;
  String? password;
  String? displayName;
  String? avatarUrl;
  final Map<String, Uint8List> _cloudKeys = <String, Uint8List>{};

  static String cloudKeySlot(String accountHash, bool alternate) =>
      '$accountHash:${alternate ? 'alt' : 'primary'}';

  void seedPrimaryCloudKey(String accountHash, Uint8List key) {
    _cloudKeys[cloudKeySlot(accountHash, false)] = Uint8List.fromList(key);
  }

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<String?> readChaoxingDisplayName() async => displayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => avatarUrl;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    this.password = password;
    this.displayName = displayName?.trim().isEmpty ?? true
        ? null
        : displayName!.trim();
    this.avatarUrl = avatarUrl?.trim().isEmpty ?? true
        ? null
        : avatarUrl!.trim();
  }

  @override
  Future<Uint8List?> readCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    final stored = _cloudKeys[cloudKeySlot(accountHash, alternate)];
    return stored == null ? null : Uint8List.fromList(stored);
  }

  @override
  Future<void> saveCloudSyncMasterKey(
    String accountHash,
    Uint8List key, {
    required bool alternate,
  }) async {
    _cloudKeys[cloudKeySlot(accountHash, alternate)] = Uint8List.fromList(key);
  }

  @override
  Future<void> deleteCloudSyncMasterKey(
    String accountHash, {
    required bool alternate,
  }) async {
    _cloudKeys.remove(cloudKeySlot(accountHash, alternate));
  }

  @override
  Future<void> clearWebSession() async {}

  @override
  Future<void> clearAuthentication() async {
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
  }

  @override
  Future<void> clear() async {
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
    _cloudKeys.clear();
  }
}

/// Offline no-op notification service for `DEMO_MODE=true`.
/// Never initializes `FlutterLocalNotificationsPlugin` or invokes native channels.
class DemoNotificationService extends LocalNotificationService {
  DemoNotificationService({super.clock, ReminderHealth? healthSnapshot})
    : _healthSnapshot = healthSnapshot ?? DemoDataCatalog.demoReminderHealth();

  final ReminderHealth _healthSnapshot;

  @override
  void setPayloadHandler(NotificationPayloadHandler? onPayload) {}

  @override
  Future<void> initializeSafely({
    NotificationPayloadHandler? onPayload,
  }) async {}

  @override
  Future<void> initialize({NotificationPayloadHandler? onPayload}) async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}

  @override
  Future<void> rescheduleManual(List<ManualEntry> entries) async {}

  @override
  Future<void> rescheduleCampus(
    List<CampusEntry> events, {
    required bool clearVisible,
    List<int>? courseworkOffsets,
  }) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}

  @override
  Future<bool> showTestManualNotification({
    Duration delay = Duration.zero,
  }) async => true;

  @override
  Future<bool> showTestNotification() async => true;

  @override
  Future<String> resolveDefaultDeadlineChannel({
    String? storedChannelId,
  }) async => storedChannelId ?? LocalNotificationService.assignmentV3Channel;

  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() async =>
      const NotificationChimePreviewResult(played: true, supported: false);

  @override
  Future<ReminderHealth> inspectHealth() async => _healthSnapshot;

  @override
  Future<bool> requestNotificationsPermission() async => true;

  @override
  Future<void> migrateLegacyManualChannelIfNeeded(
    List<ManualEntry> entries,
  ) async {}

  @override
  Future<void> migrateLegacySummaryChannelIfNeeded(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}

  @override
  Future<void> retireLegacyUpdatesAndDeadlineChannelsIfNeeded({
    required bool retireDeadlineV1,
    Future<bool> Function()? beforeRetireDeadlineV1,
  }) async {}

  @override
  Future<void> cancelPrivateSchedules() async {}

  @override
  Future<void> cancelCampusDetails() async {}

  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async => true;

  @override
  Future<void> removeLegacyAssignmentSchedules() async {}

  @override
  Future<void> recoverPendingSchedules() async {}

  @override
  Future<bool> hasPendingScheduleRecovery() async => false;

  @override
  Future<PluginScheduleEvidenceSnapshot> readScheduleEvidence() async =>
      PluginScheduleEvidenceSnapshot(
        items: const [],
        error: null,
        checkedAt: DemoDataCatalog.fixedNow,
      );
}

/// Offline no-op desktop widget service for `DEMO_MODE=true`.
class DemoWidgetSnapshotService extends WidgetSnapshotService {
  DemoWidgetSnapshotService({super.clock});

  @override
  Future<void> saveSnapshot(List<WidgetSnapshotItem> items) async {}

  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}

  @override
  Future<void> syncThemeMode(JournalThemeMode mode) async {
    themeMode = mode;
  }
}

/// Offline in-memory background reminder gateway for `DEMO_MODE=true`.
/// Never invokes `PlatformChannels.backgroundReminders`.
class DemoBackgroundReminderGateway extends BackgroundReminderGateway {
  DemoBackgroundReminderGateway({DateTime? clockNow})
    : _clockNow = clockNow ?? DemoDataCatalog.fixedNow;

  final DateTime _clockNow;
  String? _activeAccountHash;
  int _activeEpoch = 1;
  int _mutationVersion = 0;
  bool _pendingUpdate = false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<int> ensureActiveAccount(String accountHash) async {
    _activeAccountHash = accountHash;
    return _activeEpoch;
  }

  @override
  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) async {
    _activeAccountHash = accountHash;
    _activeEpoch++;
    return _activeEpoch;
  }

  @override
  Future<int> rotateSessionEpoch(String accountHash) async {
    _activeAccountHash = accountHash;
    _activeEpoch++;
    return _activeEpoch;
  }

  @override
  Future<int> clearActiveAccount(String accountHash) async {
    if (_activeAccountHash == accountHash) _activeAccountHash = null;
    _activeEpoch++;
    return _activeEpoch;
  }

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      (_activeAccountHash == null || _activeAccountHash == accountHash) &&
      sessionEpoch == _activeEpoch;

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {}

  @override
  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {}

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => SyncLeaseResult(
    acquired: true,
    waited: false,
    lastAttemptAt: _clockNow,
    lastFullSuccessAt: _clockNow,
  );

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}

  @override
  Future<bool> acquireWriteLease(String owner) async => true;

  @override
  Future<void> releaseWriteLease(String owner) async {}

  @override
  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderPlanState(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    baselineCompleted: true,
    baselinedSources: const {'courseWork'},
    knownAssignmentIds: const {},
    sentNewAssignmentIds: const {},
    lastAttemptAt: _clockNow,
    lastFullSuccessAt: _clockNow,
    pendingUpdate: _pendingUpdate,
    mutationVersion: _mutationVersion,
  );

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    _pendingUpdate = true;
    _mutationVersion++;
  }

  @override
  Future<NotificationRemoteAuthorization> authorizeNotificationRemoteStart(
    NotificationRemoteStartContext context,
  ) async => NotificationRemoteAuthorization.outsideWindow;

  @override
  Future<ReminderHistoryControl> getReminderHistoryControl({
    String? accountHash,
    int? sessionEpoch,
  }) async => const ReminderHistoryControl(
    historyGeneration: 1,
    recordingEnabled: false,
    ownerMatches: true,
    purgePending: false,
    purgeToken: null,
  );

  @override
  Future<ReminderObservationContext> acquireReminderObservationContext({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderObservationContext(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    historyGeneration: 1,
    operationSequence: 1,
  );

  @override
  Future<String> appendReminderObservation({
    required ReminderObservationContext context,
    required ReminderObservation observation,
  }) async => 'unavailable';

  @override
  Future<ReminderScheduleOutcomeResult> recordReminderScheduleOutcome({
    required ReminderObservationContext context,
    required List<ReminderScheduleOutcome> outcomes,
  }) async => const ReminderScheduleOutcomeResult(
    evidenceUpdated: 0,
    evidenceIgnored: 0,
    inserted: 0,
    duplicate: 0,
    expired: 0,
    warning: null,
  );

  @override
  Future<ReminderHistoryPage> listReminderHistory({
    required ReminderObservationContext context,
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const [],
  }) async => ReminderHistoryPage(
    items: const [],
    snapshotMaxId: 0,
    nextBeforeId: null,
    checkedAt: _clockNow,
    historyGeneration: 1,
  );

  @override
  Future<ReminderSubjectEvidence> inspectReminderSubjects({
    required ReminderObservationContext context,
    required List<ReminderSubjectRef> subjectRefs,
  }) async => ReminderSubjectEvidence(
    checkedAt: _clockNow,
    nativeEvents: const [],
    pluginEvidence: const [],
    queryWarnings: const [],
    historyGeneration: 1,
  );

  @override
  Future<ReminderHistoryLogoutStart> beginReminderHistoryLogout({
    required int expectedHistoryGeneration,
    required String requestId,
    required String accountHash,
    required int sessionEpoch,
  }) async => const ReminderHistoryLogoutStart(
    historyGeneration: 1,
    purgeToken: 'demo-purge',
  );

  @override
  Future<ReminderHistoryLogoutFinish> finishReminderHistoryLogout(
    String purgeToken,
  ) async =>
      const ReminderHistoryLogoutFinish(cleared: true, historyGeneration: 1);

  @override
  Future<int> enableReminderHistorySession({
    required String accountHash,
    required int sessionEpoch,
    required int expectedHistoryGeneration,
  }) async => 1;

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    _pendingUpdate = false;
    return ReminderPlanApplyResult(
      scheduledDeadlineCount: plan.deadlineEvents.length,
      pendingNewCount: plan.newEvents.length,
      warning: null,
    );
  }

  @override
  Future<void> recordAttempt({
    required String accountHash,
    required int sessionEpoch,
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {}

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async => const BackgroundReminderHealth(
    backgroundEnabled: false,
    intervalMinutes: DaytimeCheckPolicy.defaultIntervalMinutes,
    newAssignmentReminderEnabled: true,
    notificationListenerEnabled: false,
    notificationListenerGranted: false,
    nextCheckAt: null,
    pendingNewCount: 0,
    pendingDeadlineCount: 4,
    baselineCompleted: true,
    pendingSignalCount: 0,
    migrationPending: false,
    lastFailure: null,
  );

  @override
  Future<void> cancelAssignmentReminders(String accountHash) async {}

  @override
  Future<void> cancelAssignmentDeliveryKeepEvents(String accountHash) async {}

  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    String? accountHash,
    String? channelId,
    int delayMillis = 3000,
  }) async => TestDeadlineNotificationOutcome(
    status: TestDeadlineNotificationStatus.posted,
    channelId: channelId ?? DeadlineChannelIds.assignmentV3,
  );
}

/// Offline Chaoxing client for `DEMO_MODE=true`. Never sends HTTP requests.
class DemoChaoxingClient extends ChaoxingLocalClient {
  DemoChaoxingClient({
    super.clock,
    List<Assignment> assignments = const [],
    List<CourseNotice> notices = const [],
    CourseChapterCatalog? chapters,
  }) : _assignments = List<Assignment>.unmodifiable(assignments),
       _notices = List<CourseNotice>.unmodifiable(notices),
       _chapters = chapters ?? CourseChapterCatalog();

  final List<Assignment> _assignments;
  final List<CourseNotice> _notices;
  final CourseChapterCatalog _chapters;

  @override
  bool get needsSessionInitialization => false;

  @override
  List<CourseNotice> get lastFetchedNotices => _notices;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(
    success: true,
    displayName: DemoDataCatalog.demoDisplayName,
  );

  @override
  Future<List<Assignment>> fetchAssignments() async =>
      List<Assignment>.of(_assignments);

  @override
  Future<List<Assignment>> fetchAssignmentsForCourse({
    required String courseId,
    required String clazzId,
    bool collectCourseNotices = false,
  }) async => _assignments
      .where((a) => a.courseId == courseId && a.clazzId == clazzId)
      .toList();

  @override
  Future<CourseChapterSnapshot> fetchCourseChapters(
    ChaoxingCourseRef course,
  ) async =>
      _chapters.byCourse['${course.courseId}:${course.clazzId}'] ??
      CourseChapterSnapshot(
        courseId: course.courseId,
        clazzId: course.clazzId,
        courseName: course.courseName,
        lastSyncedAt: DemoDataCatalog.fixedNow,
      );

  @override
  Future<bool> verifyInBrowser({bool courseInspection = false}) async => false;
}

/// Offline in-memory campus credential store. Never calls native channels.
class DemoCampusCredentialStore extends CampusCredentialStore {
  DemoCampusCredentialStore({this.credentials});

  CampusCredentials? credentials;

  @override
  Future<CampusCredentials?> read() async => credentials;

  @override
  Future<void> save(CampusCredentials value) async {
    credentials = value;
  }

  @override
  Future<void> clear() async {
    credentials = null;
  }
}

/// Offline campus HTTP client that rejects all network traffic immediately.
class DemoCampusHttp extends CampusHttp {
  DemoCampusHttp({super.clock});

  @override
  Future<CampusHttpPage> request(
    Uri uri, {
    Map<String, String>? form,
    String? campusCardAuthorization,
    String? campusCardToken,
  }) async {
    throw const CampusRequestException(CampusRequestFailure.network);
  }
}

/// Offline cloud sync transport for `DEMO_MODE=true`. Zero network calls.
class DemoCloudSyncTransport implements CloudSyncTransport {
  const DemoCloudSyncTransport({this.isConfigured = false});

  @override
  final bool isConfigured;

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async => CloudSyncPullPage(
    items: const [],
    nextSinceSeq: sinceSeq,
    hasMore: false,
  );

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async => const CloudSyncPushResult(applied: [], conflicts: []);
}

/// Offline update service for `DEMO_MODE=true`. Never touches network or disk.
class DemoAppUpdateService extends AppUpdateService {
  DemoAppUpdateService({super.now});

  @override
  Future<UpdateCheckResult> checkConfigured({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => const UpdateCheckResult(UpdateCheckStatus.upToDate);

  @override
  Future<UpdateCheckResult> checkForStartup({
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => const UpdateCheckResult(UpdateCheckStatus.upToDate);

  @override
  Future<UpdateCheckResult> checkForManualUpdate({
    required String currentVersionName,
    required int currentVersionCode,
    CancelToken? cancelToken,
  }) async => const UpdateCheckResult(UpdateCheckStatus.upToDate);

  @override
  Future<File> downloadApk(
    AppUpdateInfo update, {
    String? targetDirectory,
    CancelToken? cancelToken,
    void Function(int receivedBytes, int totalBytes)? onProgress,
  }) async {
    throw StateError('演示模式不下载更新包');
  }
}

/// Offline update controller for `DEMO_MODE=true`.
/// Short-circuits startup checks so no network or dialog runs in demo mode.
class DemoAppUpdateController extends AppUpdateController {
  DemoAppUpdateController({
    AppUpdateService? service,
    ExternalLinkService? links,
    super.deviceSettingsRepository,
  }) : super(
         service: service ?? DemoAppUpdateService(),
         links: links ?? DemoExternalLinkService(),
       );

  @override
  Future<bool> checkOnStartup() async => false;
}

/// Offline external link service for `DEMO_MODE=true`.
class DemoExternalLinkService extends ExternalLinkService {
  @override
  Future<bool> openUrl(String url) async => false;

  @override
  Future<bool> openBrowser(String url) async => false;

  @override
  Future<bool> composeFeedbackEmail(String subject, String body) async => false;

  @override
  Future<AssignmentLaunchTarget> openAssignment(String url) async =>
      AssignmentLaunchTarget.unavailable;

  @override
  Future<Map<String, dynamic>> inspectApk(String filePath) async => const {};

  @override
  Future<bool> installApk(String filePath) async => false;
}

/// Offline permission settings service for `DEMO_MODE=true`.
class DemoPermissionSettingsService extends PermissionSettingsService {
  const DemoPermissionSettingsService();

  @override
  Future<SettingsOpenResult> openNotificationSettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openExactAlarmSettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openLockScreenNotificationSettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openNotificationChannelSettingsResult(
    String channelId,
  ) async => SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openBatterySettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openAppSettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<SettingsOpenResult> openNotificationListenerSettingsResult() async =>
      SettingsOpenResult.unavailable;

  @override
  Future<bool> openNotificationSettings() async => false;

  @override
  Future<bool> openExactAlarmSettings() async => false;

  @override
  Future<bool> openLockScreenNotificationSettings() async => false;

  @override
  Future<bool> openBatterySettings() async => false;

  @override
  Future<bool> openAppSettings() async => false;

  @override
  Future<bool> openNotificationListenerSettings() async => false;

  @override
  Future<bool> isNotificationListenerEnabled() async => false;
}

/// Offline backup service for `DEMO_MODE=true`. Never calls native channels.
class DemoBackupService extends BackupService {
  @override
  Future<String> encrypt(BackupSnapshot snapshot, String password) async {
    throw StateError('演示模式不执行本机加密导出');
  }

  @override
  Future<String> encryptRecoveryCopy(
    Map<String, Object?> recovery,
    String password,
  ) async {
    throw StateError('演示模式不执行恢复副本导出');
  }

  @override
  Future<BackupSnapshot> decrypt(String envelope, String password) async {
    throw StateError('演示模式不执行本机备份解密');
  }

  @override
  Future<String?> pick() async => null;

  @override
  Future<bool> save(String content, {required String suggestedName}) async =>
      false;
}

/// Offline personal file service for `DEMO_MODE=true`.
class DemoPersonalFileService extends PersonalFileService {
  const DemoPersonalFileService();

  @override
  Future<PersonalLink?> pick() async => null;

  @override
  Future<bool> open(String uri) async => false;

  @override
  Future<bool> releaseAll() async => true;
}

/// Offline manual attachment service for `DEMO_MODE=true`.
class DemoManualAttachmentService extends ManualAttachmentService {
  @override
  Future<String?> getAttachmentRoot({bool refresh = false}) async => null;

  @override
  Future<AttachmentSingleResult> capturePhoto() async =>
      const AttachmentSingleResult();

  @override
  Future<AttachmentSingleResult> pickAttachmentFile() async =>
      const AttachmentSingleResult();

  @override
  Future<AttachmentBatchResult> pickImages({required int maxCount}) async =>
      const AttachmentBatchResult();

  @override
  Future<AttachmentOpenStatus> openAttachment(
    ManualAttachment attachment,
  ) async => AttachmentOpenStatus.missingFile;

  @override
  Future<int> deleteFiles(Iterable<String> relativePaths) async => 0;

  @override
  Future<bool> deleteAllAttachments() async => true;
}

/// Offline feedback submission service for `DEMO_MODE=true`. Never posts.
class DemoFeedbackSubmissionService extends FeedbackSubmissionService {
  DemoFeedbackSubmissionService()
    : super(
        config: const FeedbackEndpointConfig(baseUrl: '', publishableKey: ''),
      );

  @override
  bool get isConfigured => false;

  @override
  Future<FeedbackSubmissionResult> submit(
    FeedbackDraft draft, {
    CancelToken? cancelToken,
  }) async => FeedbackSubmissionResult.unavailable;
}

/// No-op diagnostic log recorder for `DEMO_MODE=true`. Never reads or writes disk logs.
class DemoAppLogRecorder extends AppLogRecorder {
  DemoAppLogRecorder({super.clock});

  @override
  Future<void> flush() async {}

  @override
  Future<AppLogBundle> exportRecentBundle({
    String? syncDiagnosticsJson,
    DateTime? now,
  }) async => const AppLogBundle();

  @override
  Future<void> recordWarning({
    required String tag,
    required String code,
    required String message,
    StackTrace? stackTrace,
  }) async {}

  @override
  Future<void> recordError({
    required String tag,
    required String code,
    required String message,
    StackTrace? stackTrace,
  }) async {}
}
