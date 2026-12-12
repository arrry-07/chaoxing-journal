import 'package:campus_client/campus_client.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart';
import 'package:study_assistant_mobile/src/domain/campus/campus_controller.dart';
import 'package:study_assistant_mobile/src/domain/cloud_sync/cloud_sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/personal/personal_controller.dart';
import 'package:study_assistant_mobile/src/domain/reminders/reminder_controller.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/domain/sync/sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/update/app_update_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_campus_cache_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_notification_ledger_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_personal_state_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
import 'package:study_assistant_mobile/src/services/app_update_service.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/backup_service.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/manual_attachment_service.dart';
import 'package:study_assistant_mobile/src/services/personal_file_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import 'fakes/test_fakes.dart';

export 'package:journal_data/journal_data.dart'
    show CampusLocalSnapshot, NotificationScheduleJournal;
export 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart'
    show
        JournalControllers,
        LocalJournalAssembly,
        assembleLocalJournalControllers,
        createLocalAppUpdateController,
        createLocalCampusController,
        createLocalJournalControllers;
export 'package:study_assistant_mobile/src/domain/campus/campus_controller.dart';
export 'package:study_assistant_mobile/src/domain/scope/journal_scope.dart';
export 'package:study_assistant_mobile/src/domain/update/app_update_controller.dart';
export 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
export 'package:study_assistant_mobile/src/services/app_update_service.dart';
export 'fake_journal_scope.dart';
export 'fakes/test_fakes.dart';

/// Centralized storage seeder for business and UI tests.
///
/// Every method maps transparently and field-for-field to the exact in-memory
/// preference or secure-storage entries requested—never injecting hidden keys
/// unless explicitly asked (for example via [autoSyncDisabled]).
abstract final class TestStorageSeeder {
  static const String autoSyncIntervalMinutesPref =
      'auto_sync_interval_minutes';
  static const String reminderOffsetsMinutesPref = 'reminder_offsets_minutes';
  static const String notificationDetailsPref = 'notification_details_v1';
  static const String homeFiltersPref = 'home_filters_v1';
  static const String syncReportPref = 'sync_report_v1';
  static const String unfollowedCoursesPref = 'unfollowed_courses';
  static const String courseRefsPref = 'course_refs';
  static const String lastLaunchedAppVersionCodePref =
      'last_launched_app_version_code_v1';
  static const String backgroundCheckEnabledPref =
      'background_check_enabled_v1';
  static const String backgroundCheckIntervalMinutesPref =
      'background_check_interval_minutes_v1';
  static const String notificationListenerEnabledPref =
      'notification_listener_enabled_v1';
  static const String newAssignmentReminderEnabledPref =
      'new_assignment_reminder_enabled_v1';

  /// Seeds an empty in-memory [SharedPreferences] store (`{}`).
  static void empty() => seedRaw(const <String, Object>{});

  /// Seeds [SharedPreferences] with `auto_sync_interval_minutes: 0` (exact
  /// equivalent of disabling background/auto polling in UI/service tests),
  /// merged with optional [extra] entries.
  static void autoSyncDisabled([
    Map<String, Object> extra = const <String, Object>{},
  ]) {
    seedRaw(<String, Object>{autoSyncIntervalMinutesPref: 0, ...extra});
  }

  /// Seeds [SharedPreferences] via typed semantic options plus optional [extra]
  /// entries. Only non-null arguments are written so callers never get hidden
  /// defaults that could mask production behavior.
  static void seed({
    int? autoSyncIntervalMinutes,
    List<String>? reminderOffsetsMinutes,
    bool? showNotificationDetails,
    String? homeFiltersJson,
    String? syncReportJson,
    List<String>? unfollowedCourses,
    String? courseRefsJson,
    int? lastLaunchedAppVersionCode,
    bool? backgroundCheckEnabled,
    int? backgroundCheckIntervalMinutes,
    bool? notificationListenerEnabled,
    bool? newAssignmentReminderEnabled,
    Map<String, Object> extra = const <String, Object>{},
  }) {
    final values = <String, Object>{
      if (autoSyncIntervalMinutes != null)
        autoSyncIntervalMinutesPref: autoSyncIntervalMinutes,
      if (reminderOffsetsMinutes != null)
        reminderOffsetsMinutesPref: reminderOffsetsMinutes,
      if (showNotificationDetails != null)
        notificationDetailsPref: showNotificationDetails,
      if (homeFiltersJson != null) homeFiltersPref: homeFiltersJson,
      if (syncReportJson != null) syncReportPref: syncReportJson,
      if (unfollowedCourses != null) unfollowedCoursesPref: unfollowedCourses,
      if (courseRefsJson != null) courseRefsPref: courseRefsJson,
      if (lastLaunchedAppVersionCode != null)
        lastLaunchedAppVersionCodePref: lastLaunchedAppVersionCode,
      if (backgroundCheckEnabled != null)
        backgroundCheckEnabledPref: backgroundCheckEnabled,
      if (backgroundCheckIntervalMinutes != null)
        backgroundCheckIntervalMinutesPref: backgroundCheckIntervalMinutes,
      if (notificationListenerEnabled != null)
        notificationListenerEnabledPref: notificationListenerEnabled,
      if (newAssignmentReminderEnabled != null)
        newAssignmentReminderEnabledPref: newAssignmentReminderEnabled,
      ...extra,
    };
    seedRaw(values);
  }

  /// Resets in-memory [SharedPreferences] to empty and populates domain state
  /// strictly through production repository interfaces (zero raw key maps).
  static Future<void> seedThroughRepositories({
    String? activeAccount,
    StudyNotebook? notebook,
    List<CourseRef>? courses,
    Set<String>? unfollowedCourses,
    BackgroundCheckSettings? backgroundCheck,
    int? autoSyncIntervalMinutes,
    List<int>? reminderOffsetsMinutes,
    String? deadlineChannelId,
    bool markDeadlineChannelV3AutoMigrated = false,
    bool? showNotificationDetails,
    bool notificationPrivacyVerifiedHidden = false,
    bool? privacyCleanupPending,
    bool legacyScheduleCleanupDone = false,
    int? lastLaunchedAppVersionCode,
    DateTime? syncAttemptAt,
    DateTime? syncDataAt,
    SyncReport? syncReport,
    DateTime? serverBackoffUntil,
    bool initializeEmptyAssignmentChanges = false,
    CampusLocalSnapshot? campusSnapshot,
    Map<String, List<int>>? notificationActiveIds,
    Map<String, NotificationScheduleJournal>? notificationJournals,
  }) async {
    empty();
    final repo = LocalAssignmentRepository();
    if (activeAccount != null) {
      await repo.activateAccount(activeAccount);
    }
    if (notebook != null) {
      if (activeAccount == null) {
        throw ArgumentError('activeAccount is required when seeding notebook');
      }
      await repo.saveNotebook(notebook, activeAccount);
    }
    if (courses != null) {
      await repo.saveCourses(courses);
    }
    if (unfollowedCourses != null) {
      final personal = SharedPrefsPersonalStateDirectWritesRepository(
        repository: repo,
      );
      await personal.saveUnfollowedCourses(unfollowedCourses, null);
    }
    final reminderDirect = SharedPrefsReminderSettingsDirectWritesRepository(
      repository: repo,
    );
    if (backgroundCheck != null) {
      await reminderDirect.saveBackgroundCheck(backgroundCheck);
    } else if (autoSyncIntervalMinutes != null) {
      await reminderDirect.saveBackgroundCheck(
        BackgroundCheckSettings(
          enabled: autoSyncIntervalMinutes != 0,
          intervalMinutes: autoSyncIntervalMinutes == 0
              ? DaytimeCheckPolicy.defaultIntervalMinutes
              : autoSyncIntervalMinutes,
          notificationListenerEnabled: false,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
    }
    if (reminderOffsetsMinutes != null) {
      await reminderDirect.saveOffsetsMinutes(reminderOffsetsMinutes);
    }
    if (deadlineChannelId != null) {
      await reminderDirect.saveDeadlineChannelSelection(
        deadlineChannelId,
        null,
        markV3AutoMigrated: markDeadlineChannelV3AutoMigrated,
      );
    }
    final device = SharedPrefsDeviceSettingsRepository(repository: repo);
    if (showNotificationDetails != null) {
      await device.saveNotificationDetailsSetting(
        showDetails: showNotificationDetails,
        verifiedHidden: notificationPrivacyVerifiedHidden,
      );
    }
    if (privacyCleanupPending != null) {
      await device.setPrivacyCleanupPending(privacyCleanupPending);
    }
    if (legacyScheduleCleanupDone) {
      await device.markLegacyScheduleCleanupDone();
    }
    if (lastLaunchedAppVersionCode != null) {
      await device.saveLastLaunchedVersionCode(lastLaunchedAppVersionCode);
    }
    final syncMeta = SharedPrefsSyncMetadataRepository(repository: repo);
    if (syncAttemptAt != null) {
      await syncMeta.saveSyncAttemptAt(syncAttemptAt);
    }
    if (syncDataAt != null) {
      await syncMeta.saveSyncDataAt(syncDataAt);
    }
    if (syncReport != null) {
      await syncMeta.saveSyncReport(syncReport);
    }
    if (serverBackoffUntil != null) {
      await syncMeta.updateServerBackoff(
        candidateUntil: serverBackoffUntil,
        inMemoryBackoffUntil: () => null,
        clock: () => serverBackoffUntil.subtract(const Duration(seconds: 1)),
      );
    }
    if (initializeEmptyAssignmentChanges) {
      await syncMeta.recordAndLoadAssignmentChanges(
        const <Assignment>[],
        const <Assignment>[],
        const <String>{},
        completeSync: true,
      );
    }
    if (campusSnapshot != null) {
      await const SharedPrefsCampusCacheRepository().saveCampusLocalSnapshot(
        campusSnapshot,
      );
    }
    if (notificationActiveIds != null || notificationJournals != null) {
      const ledger = SharedPrefsNotificationLedgerRepository();
      if (notificationActiveIds != null) {
        for (final entry in notificationActiveIds.entries) {
          await ledger.writeActiveIds(entry.key, entry.value);
        }
      }
      if (notificationJournals != null) {
        for (final entry in notificationJournals.entries) {
          await ledger.writeJournal(entry.key, entry.value);
        }
      }
    }
  }

  /// Single sanctioned entrypoint for seeding raw in-memory [SharedPreferences]
  /// maps from tests that require explicit pre-seeded payloads.
  static void seedRaw(Map<String, Object> values) {
    SharedPreferences.setMockInitialValues(Map<String, Object>.of(values));
  }

  /// Single sanctioned entrypoint for seeding in-memory [FlutterSecureStorage]
  /// values in business and UI tests.
  ///
  /// Copies [values] into a mutable map because
  /// `FlutterSecureStorage.setMockInitialValues` mutates the backing map
  /// directly on subsequent `write`/`delete` calls.
  static void seedSecureStorage([
    Map<String, String> values = const <String, String>{},
  ]) {
    FlutterSecureStorage.setMockInitialValues(Map<String, String>.of(values));
  }
}

/// Shared test harness assembling [JournalControllers] with configurable fakes
/// while preserving exact caller-supplied constructor arguments (`C3.5`).
class JournalTestHarness {
  JournalTestHarness({
    FakeSecureSessionStore? sessionStore,
    FakeNotificationService? notificationService,
    FakeWidgetSnapshotService? widgetSnapshotService,
    FakeChaoxingClient? chaoxingClient,
    FakeBackgroundReminderGateway? backgroundReminderGateway,
    bool seedAutoSyncDisabled = false,
    bool seedEmptyPrefs = false,
    Map<String, Object>? initialPrefs,
    Map<String, String>? initialSecureStorage,
  }) : sessionStore = sessionStore ?? FakeSecureSessionStore(),
       notificationService = notificationService ?? FakeNotificationService(),
       widgetSnapshotService =
           widgetSnapshotService ?? FakeWidgetSnapshotService(),
       chaoxingClient = chaoxingClient ?? FakeChaoxingClient(),
       backgroundReminderGateway =
           backgroundReminderGateway ?? FakeBackgroundReminderGateway() {
    if (initialPrefs != null) {
      if (seedAutoSyncDisabled) {
        TestStorageSeeder.autoSyncDisabled(initialPrefs);
      } else {
        TestStorageSeeder.seedRaw(initialPrefs);
      }
    } else if (seedAutoSyncDisabled) {
      TestStorageSeeder.autoSyncDisabled();
    } else if (seedEmptyPrefs) {
      TestStorageSeeder.empty();
    }
    if (initialSecureStorage != null) {
      TestStorageSeeder.seedSecureStorage(initialSecureStorage);
    }
  }

  final FakeSecureSessionStore sessionStore;
  final FakeNotificationService notificationService;
  final FakeWidgetSnapshotService widgetSnapshotService;
  final FakeChaoxingClient chaoxingClient;
  final FakeBackgroundReminderGateway backgroundReminderGateway;

  LocalAssignmentRepository? lastRepository;

  /// Builds a [LocalJournalAssembly] (`controllers` + `repository`) bound to
  /// this harness's fakes (with optional per-call overrides).
  LocalJournalAssembly buildAssembly({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
    LocalAssignmentRepository? repository,
    ChaoxingLocalClient? chaoxingClient,
    BackgroundReminderGateway? backgroundReminderGateway,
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
    SerialOperationQueue? operationQueue,
  }) {
    final assembly = assembleControllers(
      sessionStore: sessionStore ?? this.sessionStore,
      notificationService: notificationService ?? this.notificationService,
      cancelCampusDetails: cancelCampusDetails,
      widgetSnapshotService:
          widgetSnapshotService ?? this.widgetSnapshotService,
      personalFileService: personalFileService,
      manualAttachmentService: manualAttachmentService,
      backupService: backupService,
      repository: repository,
      chaoxingClient: chaoxingClient ?? this.chaoxingClient,
      backgroundReminderGateway:
          backgroundReminderGateway ?? this.backgroundReminderGateway,
      nativeSharedPrefs: nativeSharedPrefs,
      personalStateDirectWrites: personalStateDirectWrites,
      reminderSettingsDirectWrites: reminderSettingsDirectWrites,
      syncMetadata: syncMetadata,
      deviceSettings: deviceSettings,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      backgroundSignalVersion: backgroundSignalVersion,
      reminderHistoryEnabled: reminderHistoryEnabled,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      logRecorder: logRecorder,
      clock: clock,
      appVersionCode: appVersionCode,
      cloudSyncTransport: cloudSyncTransport,
      cloudSettingsTransport: cloudSettingsTransport,
      operationQueue: operationQueue,
    );
    lastRepository = assembly.repository;
    return assembly;
  }

  /// Builds [JournalControllers] bound to this harness's fakes (with optional
  /// per-call overrides).
  JournalControllers buildControllers({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
    LocalAssignmentRepository? repository,
    ChaoxingLocalClient? chaoxingClient,
    BackgroundReminderGateway? backgroundReminderGateway,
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
    SerialOperationQueue? operationQueue,
  }) => buildAssembly(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
    backupService: backupService,
    repository: repository,
    chaoxingClient: chaoxingClient,
    backgroundReminderGateway: backgroundReminderGateway,
    nativeSharedPrefs: nativeSharedPrefs,
    personalStateDirectWrites: personalStateDirectWrites,
    reminderSettingsDirectWrites: reminderSettingsDirectWrites,
    syncMetadata: syncMetadata,
    deviceSettings: deviceSettings,
    manageBackgroundSchedule: manageBackgroundSchedule,
    nativeLeaseOwner: nativeLeaseOwner,
    notificationRemoteStart: notificationRemoteStart,
    backgroundSignalVersion: backgroundSignalVersion,
    reminderHistoryEnabled: reminderHistoryEnabled,
    nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
    logRecorder: logRecorder,
    clock: clock,
    appVersionCode: appVersionCode,
    cloudSyncTransport: cloudSyncTransport,
    cloudSettingsTransport: cloudSettingsTransport,
    operationQueue: operationQueue,
  ).controllers;

  /// Factory assembling [JournalControllers] together with the resolved
  /// [LocalAssignmentRepository] outside `src/domain/`.
  static LocalJournalAssembly assembleControllers({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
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
    SerialOperationQueue? operationQueue,
  }) => assembleLocalJournalControllers(
    sessionStore: sessionStore ?? FakeSecureSessionStore(),
    notificationService: notificationService ?? FakeNotificationService(),
    cancelCampusDetails: cancelCampusDetails ?? () async {},
    widgetSnapshotService: widgetSnapshotService ?? FakeWidgetSnapshotService(),
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
    backupService: backupService,
    repository: repository,
    chaoxingClient: chaoxingClient,
    backgroundReminderGateway: backgroundReminderGateway,
    nativeSharedPrefs: nativeSharedPrefs,
    personalStateDirectWrites: personalStateDirectWrites,
    reminderSettingsDirectWrites: reminderSettingsDirectWrites,
    syncMetadata: syncMetadata,
    deviceSettings: deviceSettings,
    manageBackgroundSchedule: manageBackgroundSchedule,
    nativeLeaseOwner: nativeLeaseOwner,
    notificationRemoteStart: notificationRemoteStart,
    backgroundSignalVersion: backgroundSignalVersion,
    reminderHistoryEnabled: reminderHistoryEnabled,
    nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
    logRecorder: logRecorder,
    clock: clock,
    appVersionCode: appVersionCode,
    cloudSyncTransport: cloudSyncTransport,
    cloudSettingsTransport: cloudSettingsTransport,
    operationQueue: operationQueue,
  );

  /// Factory for constructing [JournalControllers] with exact pass-through of
  /// all caller-supplied arguments. Unspecified required dependencies default
  /// to standard in-memory fakes from `test/support/fakes/`.
  static JournalControllers createControllers({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    BackupService? backupService,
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
    SerialOperationQueue? operationQueue,
  }) => assembleControllers(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
    backupService: backupService,
    repository: repository,
    chaoxingClient: chaoxingClient,
    backgroundReminderGateway: backgroundReminderGateway,
    nativeSharedPrefs: nativeSharedPrefs,
    personalStateDirectWrites: personalStateDirectWrites,
    reminderSettingsDirectWrites: reminderSettingsDirectWrites,
    syncMetadata: syncMetadata,
    deviceSettings: deviceSettings,
    manageBackgroundSchedule: manageBackgroundSchedule,
    nativeLeaseOwner: nativeLeaseOwner,
    notificationRemoteStart: notificationRemoteStart,
    backgroundSignalVersion: backgroundSignalVersion,
    reminderHistoryEnabled: reminderHistoryEnabled,
    nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
    logRecorder: logRecorder,
    clock: clock,
    appVersionCode: appVersionCode,
    cloudSyncTransport: cloudSyncTransport,
    cloudSettingsTransport: cloudSettingsTransport,
    operationQueue: operationQueue,
  ).controllers;

  /// Factory for constructing a standalone [SessionController] in domain unit
  /// tests without instantiating `AssignmentStore` or unrelated domains.
  static SessionController createSessionController({
    SecureSessionStore? sessionStore,
    AccountSessionRepository? accountSessionRepository,
    ReminderSettingsDirectWritesRepository? reminderSettingsDirectWrites,
    ChaoxingLocalClient? chaoxingClient,
    WidgetSnapshotService? widgetSnapshotService,
    NativeSharedPrefsPort nativeSharedPrefs = const NativeSharedPrefsAdapter(),
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    bool manageBackgroundSchedule = true,
    bool nativeReminderDeliveryEnabled = false,
    SessionWarningLogger? warningLogger,
    SessionCollaborationHooks hooks = const SessionCollaborationHooks(),
  }) {
    final fallbackRepo =
        accountSessionRepository == null || reminderSettingsDirectWrites == null
        ? LocalAssignmentRepository(
            backgroundReminderGateway: backgroundReminderGateway,
            clock: clock,
          )
        : null;
    return SessionController(
      sessionStore: sessionStore ?? FakeSecureSessionStore(),
      accountSessionRepository: accountSessionRepository ?? fallbackRepo!,
      reminderSettingsDirectWrites:
          reminderSettingsDirectWrites ??
          SharedPrefsReminderSettingsDirectWritesRepository(
            repository: fallbackRepo!,
          ),
      chaoxingClient: chaoxingClient ?? FakeChaoxingClient(clock: clock),
      widgetSnapshotService:
          widgetSnapshotService ?? FakeWidgetSnapshotService(),
      nativeSharedPrefs: nativeSharedPrefs,
      backgroundReminderGateway: backgroundReminderGateway,
      personalFileService: personalFileService,
      manualAttachmentService: manualAttachmentService,
      logRecorder: logRecorder,
      clock: clock,
      operationQueue: operationQueue,
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      warningLogger: warningLogger,
      hooks: hooks,
    );
  }

  /// Factory for constructing a standalone [SyncController] paired with a
  /// [SessionReadPort] in domain unit tests without instantiating
  /// `AssignmentStore` or unrelated domains.
  static SyncController createSyncController({
    required SessionReadPort session,
    CourseworkRepository? courseworkRepository,
    PersonalStateRepository? personalStateRepository,
    SyncMetadataRepository? syncMetadata,
    DeviceSettingsAndFenceRepository? deviceSettings,
    ChaoxingLocalClient? chaoxingClient,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    String? nativeLeaseOwner,
    NotificationRemoteStartContext? notificationRemoteStart,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    int? appVersionCode,
    SerialOperationQueue? operationQueue,
    ReturnCheckTracker? returnCheckTracker,
    PreviewAssignmentsMerger? mergePreviewAssignments,
    SyncWarningLogger? warningLogger,
    SyncCollaborationHooks hooks = const SyncCollaborationHooks(),
    bool bindClientVerificationProbe = true,
  }) {
    final fallbackRepo =
        courseworkRepository == null ||
            personalStateRepository == null ||
            syncMetadata == null ||
            deviceSettings == null
        ? LocalAssignmentRepository(
            backgroundReminderGateway: backgroundReminderGateway,
            writeLeaseOwner: nativeLeaseOwner,
            clock: clock,
          )
        : null;
    return SyncController(
      session: session,
      courseworkRepository: courseworkRepository ?? fallbackRepo!,
      personalStateRepository: personalStateRepository ?? fallbackRepo!,
      syncMetadata:
          syncMetadata ??
          SharedPrefsSyncMetadataRepository(repository: fallbackRepo!),
      deviceSettings:
          deviceSettings ??
          SharedPrefsDeviceSettingsRepository(repository: fallbackRepo!),
      chaoxingClient: chaoxingClient ?? FakeChaoxingClient(clock: clock),
      backgroundReminderGateway: backgroundReminderGateway,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      logRecorder: logRecorder,
      clock: clock,
      appVersionCode: appVersionCode,
      operationQueue: operationQueue,
      returnCheckTracker: returnCheckTracker,
      mergePreviewAssignments:
          mergePreviewAssignments ?? LocalAssignmentRepository.mergeAssignments,
      warningLogger: warningLogger,
      hooks: hooks,
      bindClientVerificationProbe: bindClientVerificationProbe,
    );
  }

  /// Factory for constructing a standalone [ReminderController] paired with a
  /// [SessionReadPort] in domain unit tests without instantiating
  /// `AssignmentStore` or unrelated domains.
  static ReminderController createReminderController({
    required SessionReadPort session,
    ReminderSettingsRepository? reminderSettingsRepository,
    ReminderSettingsDirectWritesRepository? reminderSettingsDirectWrites,
    DeviceSettingsAndFenceRepository? deviceSettings,
    LocalNotificationService? notificationService,
    WidgetSnapshotService? widgetSnapshotService,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    Future<void> Function()? cancelCampusDetails,
    bool manageBackgroundSchedule = true,
    bool nativeReminderDeliveryEnabled = false,
    String? nativeLeaseOwner,
    NotificationRemoteStartContext? notificationRemoteStart,
    int? backgroundSignalVersion,
    bool reminderHistoryEnabled = false,
    AppLogRecorder? logRecorder,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    ReminderCollaborationHooks hooks = const ReminderCollaborationHooks(),
  }) {
    final fallbackRepo =
        reminderSettingsRepository == null ||
            reminderSettingsDirectWrites == null ||
            deviceSettings == null
        ? LocalAssignmentRepository(
            backgroundReminderGateway: backgroundReminderGateway,
            writeLeaseOwner: nativeLeaseOwner,
            clock: clock,
          )
        : null;
    return ReminderController(
      session: session,
      reminderSettingsRepository: reminderSettingsRepository ?? fallbackRepo!,
      reminderSettingsDirectWrites:
          reminderSettingsDirectWrites ??
          SharedPrefsReminderSettingsDirectWritesRepository(
            repository: fallbackRepo!,
          ),
      deviceSettings:
          deviceSettings ??
          SharedPrefsDeviceSettingsRepository(repository: fallbackRepo!),
      notificationService: notificationService ?? FakeNotificationService(),
      widgetSnapshotService:
          widgetSnapshotService ?? FakeWidgetSnapshotService(),
      backgroundReminderGateway: backgroundReminderGateway,
      cancelCampusDetails: cancelCampusDetails ?? () async {},
      manageBackgroundSchedule: manageBackgroundSchedule,
      nativeReminderDeliveryEnabled: nativeReminderDeliveryEnabled,
      nativeLeaseOwner: nativeLeaseOwner,
      notificationRemoteStart: notificationRemoteStart,
      backgroundSignalVersion: backgroundSignalVersion,
      reminderHistoryEnabled: reminderHistoryEnabled,
      logRecorder: logRecorder,
      clock: clock,
      operationQueue: operationQueue,
      hooks: hooks,
    );
  }

  /// Factory for constructing a standalone [DisplayPreferencesController]
  /// without instantiating `AssignmentStore` or unrelated domains (`C3.4`).
  static DisplayPreferencesController createDisplayPreferencesController({
    required SessionReadPort session,
    DeviceSettingsAndFenceRepository? deviceSettings,
    WidgetSnapshotService? widgetSnapshotService,
    DateTime Function()? clock,
    DisplayPreferencesCollaborationHooks hooks =
        const DisplayPreferencesCollaborationHooks(),
  }) => DisplayPreferencesController(
    session: session,
    deviceSettings:
        deviceSettings ?? const SharedPrefsDeviceSettingsRepository(),
    widgetSnapshotService: widgetSnapshotService ?? FakeWidgetSnapshotService(),
    clock: clock,
    hooks: hooks,
  );

  /// Factory for constructing a standalone [PersonalController] paired with a
  /// [SessionReadPort] in domain unit tests without instantiating
  /// `AssignmentStore` or unrelated domains (`C3.4`).
  static PersonalController createPersonalController({
    required SessionReadPort session,
    PersonalStateRepository? personalStateRepository,
    PersonalStateDirectWritesRepository? personalStateDirectWrites,
    CourseworkRepository? courseworkRepository,
    AccountSessionRepository? accountSessionRepository,
    ManualAttachmentService? manualAttachmentService,
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    bool manageBackgroundSchedule = true,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    PreviewAssignmentsMerger? mergePreviewAssignments,
    PersonalWarningLogger? warningLogger,
    PersonalCollaborationHooks hooks = const PersonalCollaborationHooks(),
  }) {
    final fallbackRepo =
        personalStateRepository == null ||
            personalStateDirectWrites == null ||
            courseworkRepository == null ||
            accountSessionRepository == null
        ? LocalAssignmentRepository(
            backgroundReminderGateway: backgroundReminderGateway,
            clock: clock,
          )
        : null;
    return PersonalController(
      session: session,
      personalStateRepository: personalStateRepository ?? fallbackRepo!,
      personalStateDirectWrites:
          personalStateDirectWrites ??
          SharedPrefsPersonalStateDirectWritesRepository(
            repository: fallbackRepo!,
          ),
      courseworkRepository: courseworkRepository ?? fallbackRepo!,
      accountSessionRepository: accountSessionRepository ?? fallbackRepo!,
      manualAttachmentService: manualAttachmentService,
      backgroundReminderGateway: backgroundReminderGateway,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: clock,
      operationQueue: operationQueue,
      mergePreviewAssignments:
          mergePreviewAssignments ?? LocalAssignmentRepository.mergeAssignments,
      warningLogger: warningLogger,
      hooks: hooks,
    );
  }

  /// Factory for constructing a standalone [CloudSyncController] paired with a
  /// [SessionReadPort] in domain unit tests without instantiating
  /// `AssignmentStore` or unrelated domains (`C3.4`).
  static CloudSyncController createCloudSyncController({
    required SessionReadPort session,
    CloudSyncRepository? cloudSyncRepository,
    PersonalStateRepository? personalStateRepository,
    AccountSessionRepository? accountSessionRepository,
    SecureSessionStore? sessionStore,
    CloudSyncTransport? cloudSyncTransport,
    CloudSyncTransport? cloudSettingsTransport,
    bool manageBackgroundSchedule = true,
    DateTime Function()? clock,
    SerialOperationQueue? operationQueue,
    CloudSyncWarningLogger? warningLogger,
    CloudSyncCollaborationHooks hooks = const CloudSyncCollaborationHooks(),
  }) {
    final fallbackRepo =
        cloudSyncRepository == null ||
            personalStateRepository == null ||
            accountSessionRepository == null
        ? LocalAssignmentRepository(clock: clock)
        : null;
    return CloudSyncController(
      session: session,
      cloudSyncRepository: cloudSyncRepository ?? fallbackRepo!,
      personalStateRepository: personalStateRepository ?? fallbackRepo!,
      accountSessionRepository: accountSessionRepository ?? fallbackRepo!,
      sessionStore: sessionStore ?? FakeSecureSessionStore(),
      cloudSyncTransport: cloudSyncTransport,
      cloudSettingsTransport: cloudSettingsTransport,
      manageBackgroundSchedule: manageBackgroundSchedule,
      clock: clock,
      operationQueue: operationQueue,
      warningLogger: warningLogger,
      hooks: hooks,
    );
  }

  /// Factory for constructing a standalone [CampusController] without
  /// `src/local/` coupling in domain code (`C3.4`).
  static CampusController createCampusController({
    CampusCredentialStore credentials = const CampusCredentialStore(),
    CampusCacheRepository? cacheRepository,
    CampusHttp Function()? createHttp,
    CampusNotificationWriter? writeNotifications,
    DateTime Function()? clock,
  }) => CampusController(
    credentials: credentials,
    cacheRepository:
        cacheRepository ?? const SharedPrefsCampusCacheRepository(),
    createHttp: createHttp,
    writeNotifications: writeNotifications,
    clock: clock,
  );

  /// Factory for constructing a standalone [AppUpdateController] backed by
  /// [SharedPrefsDeviceSettingsRepository] by default (`C3.4`).
  static AppUpdateController createAppUpdateController({
    AppUpdateService? service,
    ExternalLinkService? links,
    DeviceSettingsAndFenceRepository? deviceSettingsRepository,
  }) => AppUpdateController(
    service: service,
    links: links,
    deviceSettingsRepository:
        deviceSettingsRepository ?? const SharedPrefsDeviceSettingsRepository(),
  );
}
