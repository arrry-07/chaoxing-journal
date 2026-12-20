part of 'test_assembler.dart';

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
