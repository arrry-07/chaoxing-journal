import 'package:campus_client/campus_client.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:journal_data/journal_data.dart';

import '../domain/campus/campus_controller.dart';
import '../domain/journal_controllers.dart';
import '../domain/serial_operation_queue.dart';
import '../domain/update/app_update_controller.dart';
import '../local/local_assignment_repository.dart';
import '../local/native_shared_prefs_adapter.dart';
import '../local/shared_prefs_campus_cache_repository.dart';
import '../local/shared_prefs_device_settings_repository.dart';
import '../local/shared_prefs_personal_state_direct_writes_repository.dart';
import '../local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import '../local/shared_prefs_sync_metadata_repository.dart';
import '../platform/campus_credential_store.dart';
import '../services/app_log_recorder.dart';
import '../services/app_update_service.dart';
import '../services/background_reminder_gateway.dart';
import '../services/backup_service.dart';
import '../services/cloud_sync_transport.dart';
import '../services/external_link_service.dart';
import '../services/local_notification_service.dart';
import '../services/manual_attachment_service.dart';
import '../services/personal_file_service.dart';
import '../services/secure_session_store.dart';
import '../services/widget_snapshot_service.dart';

export '../domain/journal_controllers.dart';

typedef LocalJournalAssembly = ({
  JournalControllers controllers,
  LocalAssignmentRepository repository,
});

/// Composition root wiring `src/local/` SharedPreferences repository adapters
/// into pure-domain [JournalControllers] outside `src/domain/` (`C3.5`).
LocalJournalAssembly assembleLocalJournalControllers({
  required SecureSessionStore sessionStore,
  required LocalNotificationService notificationService,
  required WidgetSnapshotService widgetSnapshotService,
  Future<void> Function()? cancelCampusDetails,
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
}) {
  final resolvedRepository =
      repository ??
      LocalAssignmentRepository(
        backgroundReminderGateway: backgroundReminderGateway,
        writeLeaseOwner: nativeLeaseOwner,
        clock: clock,
      );
  final resolvedClient =
      chaoxingClient ??
      ChaoxingLocalClient(
        clock: clock,
        sessionVerifier: ExternalLinkService.verifySession,
        debugLogger: debugPrint,
        debugMode: kDebugMode,
      );
  final controllers = JournalControllers(
    accountSessionRepository: resolvedRepository,
    courseworkRepository: resolvedRepository,
    personalStateRepository: resolvedRepository,
    personalStateDirectWrites:
        personalStateDirectWrites ??
        SharedPrefsPersonalStateDirectWritesRepository(
          repository: resolvedRepository,
        ),
    reminderSettingsRepository: resolvedRepository,
    reminderSettingsDirectWrites:
        reminderSettingsDirectWrites ??
        SharedPrefsReminderSettingsDirectWritesRepository(
          repository: resolvedRepository,
        ),
    syncMetadata:
        syncMetadata ??
        SharedPrefsSyncMetadataRepository(repository: resolvedRepository),
    deviceSettings:
        deviceSettings ??
        SharedPrefsDeviceSettingsRepository(repository: resolvedRepository),
    cloudSyncRepository: resolvedRepository,
    sessionStore: sessionStore,
    notificationService: notificationService,
    widgetSnapshotService: widgetSnapshotService,
    nativeSharedPrefs: nativeSharedPrefs,
    chaoxingClient: resolvedClient,
    cancelCampusDetails: cancelCampusDetails,
    personalFileService: personalFileService,
    manualAttachmentService: manualAttachmentService,
    backupService: backupService,
    backgroundReminderGateway: backgroundReminderGateway,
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
    mergePreviewAssignments: LocalAssignmentRepository.mergeAssignments,
    customOperationQueue: operationQueue,
    onDisposeResources: resolvedRepository.dispose,
  );
  return (controllers: controllers, repository: resolvedRepository);
}

JournalControllers createLocalJournalControllers({
  required SecureSessionStore sessionStore,
  required LocalNotificationService notificationService,
  required WidgetSnapshotService widgetSnapshotService,
  Future<void> Function()? cancelCampusDetails,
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
  sessionStore: sessionStore,
  notificationService: notificationService,
  widgetSnapshotService: widgetSnapshotService,
  cancelCampusDetails: cancelCampusDetails,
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

CampusController createLocalCampusController({
  CampusCredentialStore credentials = const CampusCredentialStore(),
  CampusCacheRepository? cacheRepository,
  CampusHttp Function()? createHttp,
  CampusNotificationWriter? writeNotifications,
  DateTime Function()? clock,
}) => CampusController(
  credentials: credentials,
  cacheRepository: cacheRepository ?? const SharedPrefsCampusCacheRepository(),
  createHttp: createHttp,
  writeNotifications: writeNotifications,
  clock: clock,
);

AppUpdateController createLocalAppUpdateController({
  AppUpdateService? service,
  ExternalLinkService? links,
  DeviceSettingsAndFenceRepository? deviceSettingsRepository,
}) => AppUpdateController(
  service: service,
  links: links,
  deviceSettingsRepository:
      deviceSettingsRepository ?? const SharedPrefsDeviceSettingsRepository(),
);
