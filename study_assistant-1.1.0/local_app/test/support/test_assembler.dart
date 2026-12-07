import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/services/personal_file_service.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/manual_attachment_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import 'fakes/test_fakes.dart';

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

/// Shared test harness assembling [AssignmentStore] with configurable fakes
/// while preserving exact caller-supplied constructor arguments.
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

  /// Builds an [AssignmentStore] bound to this harness's fakes (with optional
  /// per-call overrides).
  AssignmentStore buildStore({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
    PersonalFileService personalFileService = const PersonalFileService(),
    ManualAttachmentService? manualAttachmentService,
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
  }) => createStore(
    sessionStore: sessionStore ?? this.sessionStore,
    notificationService: notificationService ?? this.notificationService,
    cancelCampusDetails: cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService ?? this.widgetSnapshotService,
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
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
  );

  /// Factory for constructing [AssignmentStore] with exact pass-through of all
  /// caller-supplied arguments. Unspecified required dependencies default to
  /// standard in-memory fakes from `test/support/fakes/`.
  static AssignmentStore createStore({
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    Future<void> Function()? cancelCampusDetails,
    WidgetSnapshotService? widgetSnapshotService,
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
  }) => AssignmentStore(
    sessionStore: sessionStore ?? FakeSecureSessionStore(),
    notificationService: notificationService ?? FakeNotificationService(),
    cancelCampusDetails: cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService ?? FakeWidgetSnapshotService(),
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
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
  );
}
