import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/bootstrap/journal_bootstrap.dart';
import 'package:study_assistant_mobile/src/domain/cloud_sync/cloud_sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/personal/personal_controller.dart';
import 'package:study_assistant_mobile/src/domain/reminders/reminder_controller.dart';
import 'package:study_assistant_mobile/src/domain/scope/journal_scope.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/domain/sync/sync_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import 'fakes/test_fakes.dart';

/// Wraps [child] in a [JournalScope] publishing [scope] and optional [campus].
///
/// Prefer placing [JournalScope] above [MaterialApp] (matching production
/// `StudyAssistantAppShell`) so pushed routes, dialogs, and modal bottom sheets
/// inherit the narrow domain contracts automatically.
Widget wrapWithJournalScope({
  required JournalScopeData scope,
  CampusController? campus,
  required Widget child,
}) => JournalScope(data: scope, campus: campus, child: child);

/// Manual pulse notifier allowing narrow test fake views to trigger rebuilds on
/// [ValueListenable]-backed UI subscribers without subclassing a God class.
class ScopePulse extends ChangeNotifier {
  bool _disposed = false;

  void pulse() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }
}

/// Bridges an underlying [ValueListenable] with an optional [Listenable] pulse
/// and optional value synthesis callback for narrow delegating test views.
class PulseValueListenable<T> implements ValueListenable<T> {
  PulseValueListenable(this._source, [Listenable? pulse, this._computeValue])
    : _merged = pulse == null
          ? _source
          : Listenable.merge(<Listenable>[_source, pulse]);

  final ValueListenable<T> _source;
  final T Function()? _computeValue;
  final Listenable _merged;

  @override
  T get value => _computeValue != null ? _computeValue() : _source.value;

  @override
  void addListener(VoidCallback listener) => _merged.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _merged.removeListener(listener);
}

/// Composable [JournalScopeData] decorator allowing widget tests to override
/// one or more narrow contracts on top of real [JournalControllers] without
/// subclassing a God class (`C3.5`).
class TestJournalScope implements JournalScopeData {
  TestJournalScope({
    required JournalScopeData base,
    this.controllers,
    SessionAuthActions? session,
    DisplayPreferencesActions? display,
    SyncStatusFeed? sync,
    ReminderSettingsActions? reminders,
    CloudSyncActions? cloudSync,
    HomeCourseworkFeed? home,
    CourseCatalogActions? courses,
    ManualNotebookActions? notebook,
    VoidCallback? onDispose,
  }) : _session = session ?? base.session,
       _display = display ?? base.display,
       _sync = sync ?? base.sync,
       _reminders = reminders ?? base.reminders,
       _cloudSync = cloudSync ?? base.cloudSync,
       _home = home ?? base.home,
       _courses = courses ?? base.courses,
       _notebook = notebook ?? base.notebook,
       _onDispose = onDispose;

  TestJournalScope.create({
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
  }) : this._fromCreated(
         createLocalJournalControllers(
           sessionStore: sessionStore ?? FakeSecureSessionStore(),
           notificationService:
               notificationService ?? FakeNotificationService(),
           cancelCampusDetails: cancelCampusDetails ?? () async {},
           widgetSnapshotService:
               widgetSnapshotService ?? FakeWidgetSnapshotService(),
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
         ),
       );

  TestJournalScope._fromCreated(JournalControllers c)
    : controllers = c,
      _session = c.session,
      _display = c.display,
      _sync = c.sync,
      _reminders = c.reminders,
      _cloudSync = c.cloudSync,
      _home = c.home,
      _courses = c.courses,
      _notebook = c.notebook,
      _onDispose = c.dispose;

  factory TestJournalScope.fromControllers(
    JournalControllers controllers, {
    SessionAuthActions Function(SessionAuthActions base)? session,
    DisplayPreferencesActions Function(DisplayPreferencesActions base)? display,
    SyncStatusFeed Function(SyncStatusFeed base)? sync,
    ReminderSettingsActions Function(ReminderSettingsActions base)? reminders,
    CloudSyncActions Function(CloudSyncActions base)? cloudSync,
    HomeCourseworkFeed Function(HomeCourseworkFeed base)? home,
    CourseCatalogActions Function(CourseCatalogActions base)? courses,
    ManualNotebookActions Function(ManualNotebookActions base)? notebook,
  }) => TestJournalScope(
    base: controllers,
    controllers: controllers,
    session: session?.call(controllers.session),
    display: display?.call(controllers.display),
    sync: sync?.call(controllers.sync),
    reminders: reminders?.call(controllers.reminders),
    cloudSync: cloudSync?.call(controllers.cloudSync),
    home: home?.call(controllers.home),
    courses: courses?.call(controllers.courses),
    notebook: notebook?.call(controllers.notebook),
    onDispose: controllers.dispose,
  );

  final JournalControllers? controllers;
  final ScopePulse pulse = ScopePulse();

  SessionAuthActions _session;
  DisplayPreferencesActions _display;
  SyncStatusFeed _sync;
  ReminderSettingsActions _reminders;
  CloudSyncActions _cloudSync;
  HomeCourseworkFeed _home;
  CourseCatalogActions _courses;
  ManualNotebookActions _notebook;

  final VoidCallback? _onDispose;

  void bindOverrides({
    SessionAuthActions? session,
    DisplayPreferencesActions? display,
    SyncStatusFeed? sync,
    ReminderSettingsActions? reminders,
    CloudSyncActions? cloudSync,
    HomeCourseworkFeed? home,
    CourseCatalogActions? courses,
    ManualNotebookActions? notebook,
  }) {
    if (session != null) _session = session;
    if (display != null) _display = display;
    if (sync != null) _sync = sync;
    if (reminders != null) _reminders = reminders;
    if (cloudSync != null) _cloudSync = cloudSync;
    if (home != null) _home = home;
    if (courses != null) _courses = courses;
    if (notebook != null) _notebook = notebook;
  }

  @override
  SessionAuthActions get session => _session;
  @override
  DisplayPreferencesActions get display => _display;
  @override
  SyncStatusFeed get sync => _sync;
  @override
  ReminderSettingsActions get reminders => _reminders;
  @override
  CloudSyncActions get cloudSync => _cloudSync;
  @override
  HomeCourseworkFeed get home => _home;
  @override
  CourseCatalogActions get courses => _courses;
  @override
  ManualNotebookActions get notebook => _notebook;

  AccountSessionRepository get accountSessionRepository =>
      controllers!.accountSessionRepository;
  LocalAssignmentRepository get repository =>
      controllers!.accountSessionRepository as LocalAssignmentRepository;
  SessionController get sessionController => controllers!.sessionController;
  SyncController get syncController => controllers!.syncController;
  ReminderController get reminderController => controllers!.reminderController;
  PersonalController get personalController => controllers!.personalController;
  CloudSyncController get cloudSyncController =>
      controllers!.cloudSyncController;

  Future<void> restoreSession() => controllers!.restoreSession();
  Future<void> refreshAssignments() => controllers!.refreshAssignments();
  void cancelSynchronization() => controllers!.cancelSynchronization();

  void replaceAssignmentsForTest(List<Assignment> assignments) {
    controllers!.replaceAssignmentsForTest(assignments);
    pulse.pulse();
  }

  void replaceHiddenAssignmentsForTest(List<Assignment> assignments) {
    controllers!.replaceHiddenAssignmentsForTest(assignments);
    pulse.pulse();
  }

  void replaceCoursesForTest(List<CourseRef> next) {
    controllers!.replaceCoursesForTest(next);
    pulse.pulse();
  }

  void replaceChangesForTest(List<AssignmentChange> next) {
    controllers!.replaceChangesForTest(next);
    pulse.pulse();
  }

  void replaceSyncReportForTest(SyncReport report) {
    controllers!.replaceSyncReportForTest(report);
    pulse.pulse();
  }

  void replaceLastSyncAtForTest(DateTime? at) {
    controllers!.replaceLastSyncAtForTest(at);
    pulse.pulse();
  }

  void replaceHomeFiltersForTest(HomeFilters filters) {
    controllers!.replaceHomeFiltersForTest(filters);
    pulse.pulse();
  }

  void replaceNotebookForTest(StudyNotebook next) {
    controllers!.replaceNotebookForTest(next);
    pulse.pulse();
  }

  void replacePersonalForTest(PersonalWorkspace next) {
    controllers!.replacePersonalForTest(next);
    pulse.pulse();
  }

  void replaceCourseworkStateForTest(LocalCourseworkState state) {
    controllers!.replaceCourseworkStateForTest(state);
    pulse.pulse();
  }

  void replaceCourseTermPreferencesForTest(CourseTermPreferences prefs) {
    controllers!.replaceCourseTermPreferencesForTest(prefs);
    pulse.pulse();
  }

  void replacePinnedAssignmentsForTest(PinnedAssignments pins) {
    controllers!.replacePinnedAssignmentsForTest(pins);
    pulse.pulse();
  }

  void replaceUnfollowedCoursesForTest(Set<String> keys) {
    controllers!.replaceUnfollowedCoursesForTest(keys);
    pulse.pulse();
  }

  void replaceCourseNoticesForTest(CourseNoticeCollection notices) {
    controllers!.replaceCourseNoticesForTest(notices);
    pulse.pulse();
  }

  void replaceCourseChaptersForTest(CourseChapterCatalog chapters) {
    controllers!.replaceCourseChaptersForTest(chapters);
    pulse.pulse();
  }

  void replaceDisplayForTest(DisplayPreferences next) {
    controllers!.replaceDisplayForTest(next);
    pulse.pulse();
  }

  void publishForTest() {
    controllers?.publishForTest();
    pulse.pulse();
  }

  void notifyListeners() => publishForTest();

  void dispose() {
    pulse.dispose();
    _onDispose?.call();
  }
}

class DelegatingSessionAuthActions implements SessionAuthActions {
  DelegatingSessionAuthActions(this.base, {this.pulse});
  final SessionAuthActions base;
  final Listenable? pulse;

  late final ValueListenable<SessionContext> _contextListenable =
      PulseValueListenable<SessionContext>(base.contextListenable, pulse);
  late final ValueListenable<bool> _isBusyListenable =
      PulseValueListenable<bool>(base.isBusyListenable, pulse, () => isLoading);
  late final Listenable _authListenable = pulse == null
      ? base.authListenable
      : Listenable.merge(<Listenable>[base.authListenable, pulse!]);

  @override
  ValueListenable<SessionContext> get contextListenable => _contextListenable;
  @override
  ValueListenable<bool> get isBusyListenable => _isBusyListenable;
  @override
  Listenable get authListenable => _authListenable;
  @override
  SessionContext get context => base.context;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get agreementAccepted => base.agreementAccepted;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  int get nativeSessionEpoch => base.nativeSessionEpoch;
  @override
  String get profileDisplayName => base.profileDisplayName;
  @override
  String? get profileAvatarUrl => base.profileAvatarUrl;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      base.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy => base.hasUnverifiedCheckpointCopy;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      base.cloudCheckpointRecoveryFingerprint;
  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) => base.loginChaoxing(
    account: account,
    password: password,
    agreementAccepted: agreementAccepted,
  );
  @override
  Future<void> logout() => base.logout();
  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      base.createBackupSnapshot(account);
  @override
  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      base.validateBackupOwner(snapshot, account);
  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) =>
      base.restoreLocalBackup(snapshot);
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() =>
      base.readCheckpointRecoveryCopies();
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) => base.exportCheckpointRecoveryCopy(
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
  ) => base.clearCloudCheckpointRecoveryBackup(expectedEpoch, fingerprint);
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => base.dismissUnverifiedRecoveryCopy(
    expectedEpoch: expectedEpoch,
    bundleFingerprint: bundleFingerprint,
    slot: slot,
  );
}

class DelegatingDisplayPreferencesActions implements DisplayPreferencesActions {
  DelegatingDisplayPreferencesActions(this.base, {this.pulse});
  final DisplayPreferencesActions base;
  final Listenable? pulse;

  late final ValueListenable<DisplayPreferences> _displayListenable =
      PulseValueListenable<DisplayPreferences>(
        base.displayListenable,
        pulse,
        () => display,
      );

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _displayListenable;
  @override
  DisplayPreferences get display => base.display;
  @override
  Future<String?> loadIgnoredUpdateVersion() => base.loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) =>
      base.saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) =>
      base.saveDisplay(next);
}

class DelegatingSyncStatusFeed implements SyncStatusFeed {
  DelegatingSyncStatusFeed(this.base, {this.pulse});
  final SyncStatusFeed base;
  final Listenable? pulse;

  late final ValueListenable<SyncStatusSnapshot> _listenable =
      PulseValueListenable<SyncStatusSnapshot>(
        base.listenable,
        pulse,
        () => snapshot,
      );

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _listenable;
  @override
  SyncStatusSnapshot get snapshot {
    final s = base.snapshot.syncState;
    return SyncStatusSnapshot(
      syncState: SyncStateSnapshot(
        isSyncing: isLoading,
        isAutoSyncRunning: s.isAutoSyncRunning,
        isChapterSyncing: isChapterSyncing,
        chapterSyncProgressText: chapterSyncProgressText,
        syncReport: syncReport,
        syncSummary: syncSummary,
        lastSyncAt: lastSyncAt,
        effectiveLastSyncAt: lastSyncAt,
        lastSyncAttemptAt: s.lastSyncAttemptAt,
        serverBackoffUntil: s.serverBackoffUntil,
        pendingVersionUpgradeRefresh: s.pendingVersionUpgradeRefresh,
        hadCacheBeforeLastSync: hadCacheBeforeLastSync,
        homeSyncProgress: s.homeSyncProgress,
        homePreviewAssignments: s.homePreviewAssignments,
        homePendingDeadlineIds: s.homePendingDeadlineIds,
        changes: changes,
        lastQuickRefreshDiscovery: lastQuickRefreshDiscovery,
        returnCheck: ReturnCheckState(
          message: returnCheckMessage,
          pendingConfirmation: pendingReturnConfirmation,
        ),
        error: s.error,
      ),
      accountEpoch: accountEpoch,
      accountHash: accountHash,
      isAuthenticated: isAuthenticated,
      isLoading: isLoading,
      hasNonQuietServiceWarning: hasNonQuietServiceWarning,
      hasWidgetWarningOnly: hasWidgetWarningOnly,
      serviceWarnings: serviceWarnings,
      recoveryWarning: recoveryWarning,
      operationError: operationError,
      error: error,
    );
  }

  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  SyncReport get syncReport => base.syncReport;
  @override
  String get syncSummary => base.syncSummary;
  @override
  DateTime? get lastSyncAt => base.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync => base.hadCacheBeforeLastSync;
  @override
  bool get isChapterSyncing => base.isChapterSyncing;
  @override
  String? get chapterSyncProgressText => base.chapterSyncProgressText;
  @override
  List<AssignmentChange> get changes => base.changes;
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery =>
      base.lastQuickRefreshDiscovery;
  @override
  String? get returnCheckMessage => base.returnCheckMessage;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation =>
      base.pendingReturnConfirmation;
  @override
  bool get hasNonQuietServiceWarning => base.hasNonQuietServiceWarning;
  @override
  bool get hasWidgetWarningOnly => base.hasWidgetWarningOnly;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  SyncDiagnostics get syncDiagnostics => base.syncDiagnostics;
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => base.syncRequestTimings;
  @override
  Map<String, String> get knownCourseNamesByKey => base.knownCourseNamesByKey;
  @override
  String exportSanitizedSyncDiagnostics() =>
      base.exportSanitizedSyncDiagnostics();
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() =>
      base.consumeReturnCheckConfirmation();
  @override
  void beginAssignmentVisit(String id) => base.beginAssignmentVisit(id);
  @override
  void cancelAssignmentVisit(String id) => base.cancelAssignmentVisit(id);
  @override
  void markAssignmentVisitLeftApp() => base.markAssignmentVisitLeftApp();
  @override
  void dismissReturnCheck() => base.dismissReturnCheck();
  @override
  Future<void> checkReturnedAssignment() => base.checkReturnedAssignment();
  @override
  Future<bool> runDueAutoSync({DateTime? now}) => base.runDueAutoSync(now: now);
  @override
  void cancelSynchronization() => base.cancelSynchronization();
  @override
  Future<void> syncAssignments() => base.syncAssignments();
  @override
  Future<void> syncDeepCheck() => base.syncDeepCheck();
  @override
  Future<void> syncAllTerms() => base.syncAllTerms();
  @override
  Future<void> refreshSingleCourse(String courseKey) =>
      base.refreshSingleCourse(courseKey);
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) =>
      base.syncTargetedCourses(courseKeys);
  @override
  Future<void> retryLastSyncAfterVerification() =>
      base.retryLastSyncAfterVerification();
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) =>
      base.verifySessionInBrowser(courseInspection: courseInspection);
  @override
  Future<bool> syncCourseChapters({String? courseKey}) =>
      base.syncCourseChapters(courseKey: courseKey);
  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      base.findAnyAssignment(assignmentId);
}

class DelegatingReminderSettingsActions implements ReminderSettingsActions {
  DelegatingReminderSettingsActions(this.base, {this.pulse});
  final ReminderSettingsActions base;
  final Listenable? pulse;

  late final ValueListenable<ReminderScopeSnapshot> _listenable =
      PulseValueListenable<ReminderScopeSnapshot>(base.listenable, pulse);
  late final ValueListenable<ReminderSettingsView> _settingsListenable =
      PulseValueListenable<ReminderSettingsView>(
        base.settingsListenable,
        pulse,
      );
  late final ValueListenable<ReminderHealthView> _healthListenable =
      PulseValueListenable<ReminderHealthView>(base.healthListenable, pulse);

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable => _listenable;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _settingsListenable;
  @override
  ValueListenable<ReminderHealthView> get healthListenable => _healthListenable;
  @override
  ReminderScopeSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get accountHash => base.accountHash;
  @override
  int get nativeSessionEpoch => base.nativeSessionEpoch;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  int get reminderHistoryGeneration => base.reminderHistoryGeneration;
  @override
  List<int> get reminderOffsetsMinutes => base.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId => base.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel => base.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel => base.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => base.notificationDetails;
  @override
  bool get notificationPrivacyPending => base.notificationPrivacyPending;
  @override
  int get campusPrivacyCleanupRevision => base.campusPrivacyCleanupRevision;
  @override
  bool get backgroundCheckEnabled => base.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes => base.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes => base.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled => base.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled => base.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => base.backgroundWarning;
  @override
  DateTime? get nextBackgroundCheckAt => base.nextBackgroundCheckAt;
  @override
  DateTime? get lastSyncAt => base.lastSyncAt;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      base.courseworkGroupFor(assignmentId);
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) =>
      base.saveReminderRule(offsetsMinutes);
  @override
  Future<void> saveNotificationDetails(bool value) =>
      base.saveNotificationDetails(value);
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) =>
      base.saveBackgroundCheckEnabled(enabled);
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) =>
      base.saveBackgroundCheckIntervalMinutes(minutes);
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) =>
      base.saveNotificationListenerEnabled(enabled);
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) =>
      base.saveNewAssignmentReminderEnabled(enabled);
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) =>
      base.saveAllowUrgentDeadlineNightBreakthrough(enabled);
  @override
  Future<bool> saveDeadlineChannelId(String channelId) =>
      base.saveDeadlineChannelId(channelId);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) => base.sendTestDeadlineNotification(delayMillis: delayMillis);
  @override
  Future<bool> showTestManualNotification({Duration delay = Duration.zero}) =>
      base.showTestManualNotification(delay: delay);
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() =>
      base.previewNotificationChime();
  @override
  Future<ReminderHealth> inspectNotificationHealth() =>
      base.inspectNotificationHealth();
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() =>
      base.inspectBackgroundReminderHealth();
  @override
  Future<bool> requestNotificationsPermission() =>
      base.requestNotificationsPermission();
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) => base.loadReminderHistory(
    snapshotMaxId: snapshotMaxId,
    beforeId: beforeId,
    category: category,
    subjectRefs: subjectRefs,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) => base.explainReminder(kind: kind, id: id);
  @override
  Future<void> retryReminderRecovery() => base.retryReminderRecovery();
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class DelegatingCloudSyncActions implements CloudSyncActions {
  DelegatingCloudSyncActions(this.base, {this.pulse});
  final CloudSyncActions base;
  final Listenable? pulse;

  late final ValueListenable<CloudSyncViewSnapshot> _listenable =
      PulseValueListenable<CloudSyncViewSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<CloudSyncViewSnapshot> get listenable => _listenable;
  @override
  CloudSyncViewSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  ManualCloudSyncState get cloudSyncState => base.cloudSyncState;
  @override
  bool get hasUnsyncedCloudChanges => base.hasUnsyncedCloudChanges;
  @override
  bool get hasUnconfirmedCloudSettings => base.hasUnconfirmedCloudSettings;
  @override
  int get courseworkCloudSyncDropped => base.courseworkCloudSyncDropped;
  @override
  int get courseworkCloudSyncUnabsorbed => base.courseworkCloudSyncUnabsorbed;
  @override
  bool get hasCloudCheckpointRecoveryBackup =>
      base.hasCloudCheckpointRecoveryBackup;
  @override
  bool get hasUnverifiedCheckpointCopy => base.hasUnverifiedCheckpointCopy;
  @override
  bool get journalRestoreFailed => base.journalRestoreFailed;
  @override
  String? get cloudCheckpointRecoveryFingerprint =>
      base.cloudCheckpointRecoveryFingerprint;
  @override
  void setCloudForegroundActive(bool active) =>
      base.setCloudForegroundActive(active);
  @override
  Future<CloudSyncStatus?> refreshCloudFromHome() =>
      base.refreshCloudFromHome();
  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() =>
      base.enableCloudSyncWithNewKey();
  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) =>
      base.enableCloudSyncWithRecoveryCode(code);
  @override
  Future<CloudSyncResult> resumeCloudSync() => base.resumeCloudSync();
  @override
  Future<CloudSyncResult> syncManualEntriesNow() => base.syncManualEntriesNow();
  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) =>
      base.disableCloudSync(forgetKey: forgetKey);
  @override
  Future<String?> exportCloudSyncRecoveryCode() =>
      base.exportCloudSyncRecoveryCode();
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() =>
      base.readCheckpointRecoveryCopies();
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) => base.exportCheckpointRecoveryCopy(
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
  ) => base.clearCloudCheckpointRecoveryBackup(expectedEpoch, fingerprint);
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) => base.dismissUnverifiedRecoveryCopy(
    expectedEpoch: expectedEpoch,
    bundleFingerprint: bundleFingerprint,
    slot: slot,
  );
}

class DelegatingHomeCourseworkFeed implements HomeCourseworkFeed {
  DelegatingHomeCourseworkFeed(this.base, {this.pulse});
  final HomeCourseworkFeed base;
  final Listenable? pulse;

  late final ValueListenable<HomeCourseworkSnapshot> _listenable =
      PulseValueListenable<HomeCourseworkSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable => _listenable;
  @override
  HomeCourseworkSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  String? get pinSaveError => base.pinSaveError;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  List<String> get manualSaveWarnings => base.manualSaveWarnings;
  @override
  List<Assignment> get assignments => base.assignments;
  @override
  List<Assignment> get visibleAssignments {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return AssignmentQuery.currentDisplay(
        ca,
        DateTime.now(),
        coursework: isAuthenticated
            ? courseworkState
            : const LocalCourseworkState.empty(),
      );
    }
    return base.visibleAssignments;
  }

  @override
  List<Assignment> get hiddenAssignments => base.hiddenAssignments;
  @override
  List<Assignment> get courseAssignments {
    if (!identical(courses, base.courses)) {
      final visible = assignments;
      final hidden = hiddenAssignments;
      final hiddenIds = hidden.map((assignment) => assignment.id).toSet();
      final groups = AssignmentGrouping.group(
        AssignmentQuery.scope(<Assignment>[
              ...visible,
              ...hidden,
            ], const <String>{})
            .where(
              (assignment) =>
                  assignment.courseKey == null ||
                  isCourseActive(assignment.courseKey!),
            )
            .toList(),
        hiddenIds: hiddenIds,
      );
      return List<Assignment>.unmodifiable(<Assignment>[
        for (final group in groups)
          if (!group.hidden) ...group.sources,
      ]);
    }
    return base.courseAssignments;
  }

  @override
  List<Assignment> get statsAssignments => base.statsAssignments;
  @override
  List<Assignment> get homeDisplayAssignments {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments)) {
      return AssignmentQuery.currentDisplay(
        cat,
        DateTime.now(),
        index: homeDisplayIndex,
        coursework: isAuthenticated
            ? courseworkState
            : const LocalCourseworkState.empty(),
      );
    }
    return base.homeDisplayAssignments;
  }

  @override
  List<Assignment> get homeCatalogAssignments {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return List<Assignment>.unmodifiable(
        AssignmentQuery.scope(ca, const <String>{}),
      );
    }
    return base.homeCatalogAssignments;
  }

  @override
  AssignmentDisplayIndex get homeDisplayIndex {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments)) {
      return AssignmentDisplayIndex.from(cat);
    }
    return base.homeDisplayIndex;
  }

  @override
  AssignmentSyncProgress? get homeSyncProgress => base.homeSyncProgress;
  @override
  List<CourseworkGroup> get localRecordGroups => base.localRecordGroups;
  @override
  List<CourseworkGroup> get courseworkGroups {
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return List<CourseworkGroup>.unmodifiable(AssignmentGrouping.group(ca));
    }
    return base.courseworkGroups;
  }

  @override
  List<CourseworkGroup> get hiddenCourseworkGroups =>
      base.hiddenCourseworkGroups;
  @override
  List<CourseworkGroup> get localCourseTaskGroups => base.localCourseTaskGroups;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  CourseTermCatalog get termCatalog {
    final c = courses;
    if (!identical(c, base.courses)) {
      final visible = assignments;
      final hidden = hiddenAssignments;
      return CourseTermCatalog.build(
        courses: c,
        assignments: <Assignment>[...visible, ...hidden],
        notices: const <CourseNotice>[],
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: courseworkState,
        unfollowedCourseKeys: const <String>{},
        hiddenAssignmentIds: <String>{for (final a in hidden) a.id},
        changes: const <AssignmentChange>[],
      );
    }
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      return CourseTermCatalog.build(
        courses: c,
        assignments: ca,
        notices: const <CourseNotice>[],
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: courseworkState,
        unfollowedCourseKeys: const <String>{},
        hiddenAssignmentIds: const <String>{},
        changes: const <AssignmentChange>[],
      );
    }
    return base.termCatalog;
  }

  @override
  CourseTermPreferences get courseTermPreferences => base.courseTermPreferences;
  @override
  HomeFilters get homeFilters => base.homeFilters;
  @override
  PinnedAssignments get pinnedAssignments => base.pinnedAssignments;
  @override
  List<String> get pinnedKeys => base.pinnedKeys;
  @override
  bool get hasManualPinOrder => base.hasManualPinOrder;
  @override
  LocalCourseworkState get courseworkState => base.courseworkState;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup {
    final baseLookup = base.dailyPlanAssignmentLookup;
    if (baseLookup.isNotEmpty) return baseLookup;
    final ca = courseAssignments;
    final cat = homeCatalogAssignments;
    if (ca.isEmpty && cat.isEmpty) return baseLookup;
    return Map<String, Assignment>.unmodifiable(<String, Assignment>{
      for (final a in ca) a.id: a,
      for (final a in cat) a.id: a,
    });
  }

  @override
  bool follows(String courseKey) => base.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) {
    if (!identical(courses, base.courses)) {
      return follows(courseKey) && termCatalog.isActiveOrRecalled(courseKey);
    }
    return base.isCourseActive(courseKey);
  }

  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => base.statsAssignmentsForScope(scope, now: now);
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) {
    final cat = homeCatalogAssignments;
    if (!identical(cat, base.homeCatalogAssignments) ||
        !identical(courses, base.courses)) {
      final catalog = termCatalog;
      if (selectedCourseKey == null ||
          !follows(selectedCourseKey) ||
          catalog.isBlocked(selectedCourseKey) ||
          catalog.isActiveOrRecalled(selectedCourseKey)) {
        return cat;
      }
      final activeIds = <String>{for (final a in cat) a.id};
      final extra = <Assignment>[];
      for (final group in localRecordGroups) {
        if (group.hidden) continue;
        if (group.primary.courseKey != selectedCourseKey) continue;
        for (final source in group.sources) {
          if (!activeIds.contains(source.id)) {
            extra.add(source);
          }
        }
      }
      if (extra.isEmpty) return cat;
      return List<Assignment>.unmodifiable(<Assignment>[...cat, ...extra]);
    }
    return base.homeCatalogAssignmentsWithSelectedCourse(selectedCourseKey);
  }

  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) {
    final fromBase = base.courseworkGroupFor(assignmentId);
    if (fromBase != null) return fromBase;
    final ca = courseAssignments;
    if (!identical(ca, base.courseAssignments)) {
      for (final group in AssignmentGrouping.group(ca)) {
        if (group.sources.any((a) => a.id == assignmentId)) return group;
      }
    }
    final single = findAssignment(assignmentId);
    if (single != null) {
      return AssignmentGrouping.group(<Assignment>[single]).firstOrNull;
    }
    return null;
  }

  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      findAssignment(assignmentId) ?? base.findAnyAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      base.assignmentForDailyPlan(assignmentId) ??
      findAssignment(assignmentId) ??
      dailyPlanAssignmentLookup[assignmentId];
  @override
  bool isHomeDeadlinePending(String assignmentId) =>
      base.isHomeDeadlinePending(assignmentId);
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      base.isHomeAssignmentPreviewOnly(assignmentId);
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) =>
      base.courseworkEntryFor(assignment);
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      base.effectiveDeadlineFor(assignment);
  @override
  DateTime? manualDeadlineFor(Assignment assignment) =>
      base.manualDeadlineFor(assignment);
  @override
  bool isLocallyCompleted(Assignment assignment) =>
      base.isLocallyCompleted(assignment);
  @override
  bool isEffectivelyCompleted(Assignment assignment) =>
      base.isEffectivelyCompleted(assignment);
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) =>
      base.latestDeadlineChangeFor(assignment);
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) =>
      base.activeDeadlineAlertFor(assignment);
  @override
  bool isPinned(Assignment assignment) => base.isPinned(assignment);
  @override
  bool canTogglePin(Assignment assignment) => base.canTogglePin(assignment);
  @override
  bool isManualPinned(ManualEntry entry) => base.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) => base.canToggleManualPin(entry);
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) =>
      base.saveHomeFilters(next, expectedEpoch);
  @override
  Future<bool> togglePin(Assignment assignment) => base.togglePin(assignment);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      base.toggleManualPin(entry);
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) =>
      base.reorderPinned(visibleOrderedKeys);
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) =>
      base.setManualDeadline(assignment, at);
  @override
  Future<bool> setLocallyCompleted(Assignment assignment, bool completed) =>
      base.setLocallyCompleted(assignment, completed);
  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) =>
      base.acknowledgeDeadlineAlert(changeId);
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) =>
      base.updateCompletion(assignmentId, completed);
  @override
  Future<bool> hideAssignment(String assignmentId) =>
      base.hideAssignment(assignmentId);
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) => base.setAssignmentsHidden(assignmentIds, hidden);
  @override
  Future<bool> setCourseworkGroupHidden(CourseworkGroup group, bool hidden) =>
      base.setCourseworkGroupHidden(group, hidden);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class DelegatingCourseCatalogActions implements CourseCatalogActions {
  DelegatingCourseCatalogActions(this.base, {this.pulse});
  final CourseCatalogActions base;
  final Listenable? pulse;

  late final ValueListenable<CourseCatalogSnapshot> _listenable =
      PulseValueListenable<CourseCatalogSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable => _listenable;
  @override
  CourseCatalogSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  CourseTermCatalog get termCatalog {
    final c = courses;
    final ca = courseAssignments;
    if (!identical(c, base.courses) || !identical(ca, base.courseAssignments)) {
      final allRecords =
          (!identical(c, base.courses) &&
              identical(ca, base.courseAssignments) &&
              localRecordGroups.isNotEmpty)
          ? <Assignment>[for (final g in localRecordGroups) ...g.sources]
          : ca;
      return CourseTermCatalog.build(
        courses: c,
        assignments: allRecords,
        notices: courseNotices.items,
        preferences: courseTermPreferences,
        now: DateTime.now(),
        coursework: const LocalCourseworkState.empty(),
        unfollowedCourseKeys: const <String>{},
        hiddenAssignmentIds: const <String>{},
        changes: const <AssignmentChange>[],
      );
    }
    return base.termCatalog;
  }

  @override
  CourseTermPreferences get courseTermPreferences => base.courseTermPreferences;
  @override
  CourseNoticeCollection get courseNotices => base.courseNotices;
  @override
  int get unreadCourseNoticeCount => base.unreadCourseNoticeCount;
  @override
  CourseChapterCatalog get courseChapters => base.courseChapters;
  @override
  int get pendingChapterSectionCount => base.pendingChapterSectionCount;
  @override
  List<CourseworkGroup> get localRecordGroups => base.localRecordGroups;
  @override
  List<Assignment> get courseAssignments => base.courseAssignments;
  @override
  bool follows(String courseKey) => base.follows(courseKey);
  @override
  bool isCourseActive(String courseKey) {
    if (!identical(courses, base.courses)) {
      return follows(courseKey) && termCatalog.isActiveOrRecalled(courseKey);
    }
    return base.isCourseActive(courseKey);
  }

  @override
  Future<void> followCourse(String courseKey, bool followed) =>
      base.followCourse(courseKey, followed);
  @override
  Future<bool> setCourseManualTerm(String courseKey, AcademicTerm? term) =>
      base.setCourseManualTerm(courseKey, term);
  @override
  Future<bool> setCourseArchiveMode(String courseKey, CourseArchiveMode mode) =>
      base.setCourseArchiveMode(courseKey, mode);
  @override
  Future<bool> setCourseBlockMode(String courseKey, CourseBlockMode mode) =>
      base.setCourseBlockMode(courseKey, mode);
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) => base.batchUpdateCourseTerms(
    courseKeys: courseKeys,
    manualTerm: manualTerm,
    updateManualTerm: updateManualTerm,
    archiveMode: archiveMode,
    blockMode: blockMode,
  );
  @override
  Future<bool> dismissCourseRecall(String courseKey) =>
      base.dismissCourseRecall(courseKey);
  @override
  Future<bool> archivePastCourses() => base.archivePastCourses();
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) => base.markNoticeLocalRead(
    noticeId,
    read: read,
    expectedEpoch: expectedEpoch,
  );
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) =>
      base.markAllNoticesLocalRead(noticeIds: noticeIds);
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) => base.createReminderFromNotice(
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
  }) => base.createTodoFromChapterNode(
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
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

class DelegatingManualNotebookActions implements ManualNotebookActions {
  DelegatingManualNotebookActions(this.base, {this.pulse});
  final ManualNotebookActions base;
  final Listenable? pulse;

  late final ValueListenable<ManualNotebookSnapshot> _listenable =
      PulseValueListenable<ManualNotebookSnapshot>(base.listenable, pulse);

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable => _listenable;
  @override
  ManualNotebookSnapshot get snapshot => base.snapshot;
  @override
  int get accountEpoch => base.accountEpoch;
  @override
  String? get account => base.account;
  @override
  String? get accountHash => base.accountHash;
  @override
  bool get isAuthenticated => base.isAuthenticated;
  @override
  bool get isLoading => base.isLoading;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      base.allowUrgentDeadlineNightBreakthrough;
  @override
  List<String> get manualSaveWarnings => base.manualSaveWarnings;
  @override
  List<String> get serviceWarnings => base.serviceWarnings;
  @override
  String? get pinSaveError => base.pinSaveError;
  @override
  String? get recoveryWarning => base.recoveryWarning;
  @override
  String? get operationError => base.operationError;
  @override
  String? get error => base.error;
  @override
  StudyNotebook get notebook => base.notebook;
  @override
  PersonalWorkspace get personal => base.personal;
  @override
  List<CourseRef> get courses => base.courses;
  @override
  List<Assignment> get assignments => base.assignments;
  @override
  List<Assignment> get hiddenAssignments => base.hiddenAssignments;
  @override
  PinnedAssignments get pinnedAssignments => base.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups => base.courseworkGroups;
  @override
  PersonalFileService get personalFileService => base.personalFileService;
  @override
  ManualAttachmentService get manualAttachmentService =>
      base.manualAttachmentService;
  @override
  bool follows(String courseKey) => base.follows(courseKey);
  @override
  bool isManualPinned(ManualEntry entry) => base.isManualPinned(entry);
  @override
  bool canToggleManualPin(ManualEntry entry) => base.canToggleManualPin(entry);
  @override
  Future<bool> toggleManualPin(ManualEntry entry) =>
      base.toggleManualPin(entry);
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) =>
      base.courseworkGroupFor(assignmentId);
  @override
  Assignment? findAssignment(String assignmentId) =>
      base.findAssignment(assignmentId);
  @override
  String newManualEntryId() => base.newManualEntryId();
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) => base.saveNotebook(update, expectedEpoch);
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => base.savePersonal(update, expectedEpoch);
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => base.saveFeedback(
    saved,
    successMessage: successMessage,
    failureMessage: failureMessage,
    warnings: warnings,
  );
}

/// Pure in-memory [JournalScopeData] test double that constructs ZERO
/// [JournalControllers] and ZERO [LocalAssignmentRepository] / SharedPreferences
/// adapters (`C3.5` lightweight widget test harness).
class StubJournalScope implements JournalScopeData {
  StubJournalScope({
    DateTime Function()? clock,
    bool isAuthenticated = true,
    int accountEpoch = 1,
    String? account = 'stub-student',
    String? accountHash = 'stub-hash',
    DisplayPreferences initialDisplay = const DisplayPreferences(),
    HomeFilters initialFilters = const HomeFilters(),
    List<Assignment> initialAssignments = const <Assignment>[],
    List<CourseRef> initialCourses = const <CourseRef>[],
    this.onSaveHomeFilters,
    this.onSetLocallyCompleted,
  }) : _clock = clock ?? DateTime.now {
    _sessionContext = ValueNotifier<SessionContext>(
      SessionContext(
        epoch: accountEpoch,
        isAuthenticated: isAuthenticated,
        account: account,
        accountHash: accountHash,
      ),
    );
    _displayNotifier = ValueNotifier<DisplayPreferences>(initialDisplay);
    _assignments = List<Assignment>.unmodifiable(initialAssignments);
    _courses = List<CourseRef>.unmodifiable(
      initialCourses.map((c) => c.frozen()),
    );
    _filters = initialFilters;
    _homeNotifier = ValueNotifier<HomeCourseworkSnapshot>(_buildHomeSnapshot());
    _coursesNotifier = ValueNotifier<CourseCatalogSnapshot>(
      CourseCatalogSnapshot(
        revision: 0,
        accountEpoch: accountEpoch,
        account: account,
        accountHash: accountHash,
        isAuthenticated: isAuthenticated,
        courses: _courses,
      ),
    );
    _notebookNotifier = ValueNotifier<ManualNotebookSnapshot>(
      ManualNotebookSnapshot(
        revision: 0,
        accountEpoch: accountEpoch,
        account: account,
        accountHash: accountHash,
        isAuthenticated: isAuthenticated,
      ),
    );
    _syncNotifier = ValueNotifier<SyncStatusSnapshot>(
      SyncStatusSnapshot(
        accountEpoch: accountEpoch,
        accountHash: accountHash,
        isAuthenticated: isAuthenticated,
      ),
    );
    _reminderNotifier = ValueNotifier<ReminderScopeSnapshot>(
      ReminderScopeSnapshot(
        accountEpoch: accountEpoch,
        accountHash: accountHash,
        isAuthenticated: isAuthenticated,
      ),
    );
    _reminderSettingsNotifier = ValueNotifier<ReminderSettingsView>(
      ReminderSettingsView.empty,
    );
    _reminderHealthNotifier = ValueNotifier<ReminderHealthView>(
      ReminderHealthView.empty,
    );
    _cloudNotifier = ValueNotifier<CloudSyncViewSnapshot>(
      CloudSyncViewSnapshot.empty,
    );
    session = _StubSessionActions(this);
    display = _StubDisplayActions(this);
    sync = _StubSyncFeed(this);
    reminders = _StubReminderActions(this);
    cloudSync = _StubCloudSyncActions(this);
    home = _StubHomeFeed(this);
    courses = _StubCourseCatalogActions(this);
    notebook = _StubNotebookActions(this);
  }

  final DateTime Function() _clock;
  final Future<bool> Function(HomeFilters next, int expectedEpoch)?
  onSaveHomeFilters;
  final Future<bool> Function(Assignment assignment, bool completed)?
  onSetLocallyCompleted;

  late final ValueNotifier<SessionContext> _sessionContext;
  final ValueNotifier<bool> _busyNotifier = ValueNotifier<bool>(false);
  final ChangeNotifier _authNotifier = ChangeNotifier();
  late final ValueNotifier<DisplayPreferences> _displayNotifier;
  late final ValueNotifier<HomeCourseworkSnapshot> _homeNotifier;
  late final ValueNotifier<CourseCatalogSnapshot> _coursesNotifier;
  late final ValueNotifier<ManualNotebookSnapshot> _notebookNotifier;
  late final ValueNotifier<SyncStatusSnapshot> _syncNotifier;
  late final ValueNotifier<ReminderScopeSnapshot> _reminderNotifier;
  late final ValueNotifier<ReminderSettingsView> _reminderSettingsNotifier;
  late final ValueNotifier<ReminderHealthView> _reminderHealthNotifier;
  late final ValueNotifier<CloudSyncViewSnapshot> _cloudNotifier;
  final InMemoryIgnoredUpdateVersionStore _ignoredUpdateStore =
      InMemoryIgnoredUpdateVersionStore();

  int _homeRevision = 0;
  late List<Assignment> _assignments;
  late List<CourseRef> _courses;
  late HomeFilters _filters;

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

  HomeCourseworkSnapshot _buildHomeSnapshot() => HomeCourseworkSnapshot(
    revision: _homeRevision,
    accountEpoch: _sessionContext.value.epoch,
    account: _sessionContext.value.account,
    accountHash: _sessionContext.value.accountHash,
    isAuthenticated: _sessionContext.value.isAuthenticated,
    homeFilters: _filters,
  );

  void setHomeFilters(HomeFilters next) {
    _filters = next;
    _homeRevision++;
    _homeNotifier.value = _buildHomeSnapshot();
  }

  void setAssignments(List<Assignment> next) {
    _assignments = List<Assignment>.unmodifiable(next);
    _homeRevision++;
    _homeNotifier.value = _buildHomeSnapshot();
  }

  void setCourses(List<CourseRef> next) {
    _courses = List<CourseRef>.unmodifiable(next.map((c) => c.frozen()));
    _homeRevision++;
    _homeNotifier.value = _buildHomeSnapshot();
    _coursesNotifier.value = CourseCatalogSnapshot(
      revision: _coursesNotifier.value.revision + 1,
      accountEpoch: _sessionContext.value.epoch,
      account: _sessionContext.value.account,
      accountHash: _sessionContext.value.accountHash,
      isAuthenticated: _sessionContext.value.isAuthenticated,
      courses: _courses,
    );
  }

  void dispose() {
    _sessionContext.dispose();
    _busyNotifier.dispose();
    _authNotifier.dispose();
    _displayNotifier.dispose();
    _homeNotifier.dispose();
    _coursesNotifier.dispose();
    _notebookNotifier.dispose();
    _syncNotifier.dispose();
    _reminderNotifier.dispose();
    _reminderSettingsNotifier.dispose();
    _reminderHealthNotifier.dispose();
    _cloudNotifier.dispose();
  }
}

class _StubSessionActions implements SessionAuthActions {
  const _StubSessionActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<SessionContext> get contextListenable =>
      _root._sessionContext;
  @override
  ValueListenable<bool> get isBusyListenable => _root._busyNotifier;
  @override
  Listenable get authListenable => _root._authNotifier;
  @override
  SessionContext get context => _root._sessionContext.value;
  @override
  int get accountEpoch => context.epoch;
  @override
  bool get isAuthenticated => context.isAuthenticated;
  @override
  bool get isLoading => _root._busyNotifier.value;
  @override
  bool get agreementAccepted => context.agreementAccepted;
  @override
  String? get account => context.account;
  @override
  String? get accountHash => context.accountHash;
  @override
  int get nativeSessionEpoch => context.nativeSessionEpoch;
  @override
  String get profileDisplayName => context.displayName ?? '';
  @override
  String? get profileAvatarUrl => context.avatarUrl;
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => context.errorMessage;
  @override
  bool get hasCloudCheckpointRecoveryBackup => false;
  @override
  bool get hasUnverifiedCheckpointCopy => false;
  @override
  String? get cloudCheckpointRecoveryFingerprint => null;
  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) async {}
  @override
  Future<void> logout() async {}
  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      Future<BackupSnapshot>.error(UnimplementedError());
  @override
  Future<void> validateBackupOwner(
    BackupSnapshot snapshot,
    String account,
  ) async {}
  @override
  Future<bool> restoreLocalBackup(BackupSnapshot snapshot) async => false;
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() async =>
      null;
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) async => false;
  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) async => false;
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) async => false;
}

class _StubDisplayActions implements DisplayPreferencesActions {
  const _StubDisplayActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<DisplayPreferences> get displayListenable =>
      _root._displayNotifier;
  @override
  DisplayPreferences get display => _root._displayNotifier.value;
  @override
  Future<String?> loadIgnoredUpdateVersion() =>
      _root._ignoredUpdateStore.loadIgnoredUpdateVersion();
  @override
  Future<bool> saveIgnoredUpdateVersion(String version) =>
      _root._ignoredUpdateStore.saveIgnoredUpdateVersion(version);
  @override
  Future<String?> saveDisplay(DisplayPreferences next) async {
    _root._displayNotifier.value = next;
    return null;
  }
}

class _StubSyncFeed implements SyncStatusFeed {
  const _StubSyncFeed(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<SyncStatusSnapshot> get listenable => _root._syncNotifier;
  @override
  SyncStatusSnapshot get snapshot => _root._syncNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => snapshot.isLoading;
  @override
  SyncReport get syncReport => snapshot.syncReport;
  @override
  String get syncSummary => snapshot.syncSummary;
  @override
  DateTime? get lastSyncAt => snapshot.lastSyncAt;
  @override
  bool get hadCacheBeforeLastSync => false;
  @override
  bool get isChapterSyncing => false;
  @override
  String? get chapterSyncProgressText => null;
  @override
  List<AssignmentChange> get changes => const <AssignmentChange>[];
  @override
  QuickRefreshDiscovery? get lastQuickRefreshDiscovery => null;
  @override
  String? get returnCheckMessage => null;
  @override
  ReturnCheckConfirmation? get pendingReturnConfirmation => null;
  @override
  bool get hasNonQuietServiceWarning => false;
  @override
  bool get hasWidgetWarningOnly => false;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  SyncDiagnostics get syncDiagnostics => const SyncDiagnostics();
  @override
  Map<String, ({int count, int elapsedMs, int httpFailures})>
  get syncRequestTimings => const {};
  @override
  Map<String, String> get knownCourseNamesByKey => <String, String>{
    for (final item in _root._assignments)
      if (item.courseKey != null && item.courseName.trim().isNotEmpty)
        item.courseKey!: item.courseName.trim(),
    for (final course in _root._courses)
      if (course.name.trim().isNotEmpty) course.key: course.name.trim(),
  };
  @override
  String exportSanitizedSyncDiagnostics() => '';
  @override
  ReturnCheckConfirmation? consumeReturnCheckConfirmation() => null;
  @override
  void beginAssignmentVisit(String id) {}
  @override
  void cancelAssignmentVisit(String id) {}
  @override
  void markAssignmentVisitLeftApp() {}
  @override
  void dismissReturnCheck() {}
  @override
  Future<void> checkReturnedAssignment() async {}
  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
  @override
  void cancelSynchronization() {}
  @override
  Future<void> syncAssignments() async {}
  @override
  Future<void> syncDeepCheck() async {}
  @override
  Future<void> syncAllTerms() async {}
  @override
  Future<void> refreshSingleCourse(String courseKey) async {}
  @override
  Future<void> syncTargetedCourses(Set<String> courseKeys) async {}
  @override
  Future<void> retryLastSyncAfterVerification() async {}
  @override
  Future<bool> verifySessionInBrowser({bool courseInspection = false}) async =>
      false;
  @override
  Future<bool> syncCourseChapters({String? courseKey}) async => false;
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.home.findAssignment(assignmentId);
  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      _root.home.findAnyAssignment(assignmentId);
}

class _StubReminderActions implements ReminderSettingsActions {
  const _StubReminderActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<ReminderScopeSnapshot> get listenable =>
      _root._reminderNotifier;
  @override
  ValueListenable<ReminderSettingsView> get settingsListenable =>
      _root._reminderSettingsNotifier;
  @override
  ValueListenable<ReminderHealthView> get healthListenable =>
      _root._reminderHealthNotifier;
  @override
  ReminderScopeSnapshot get snapshot => _root._reminderNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  int get nativeSessionEpoch => snapshot.nativeSessionEpoch;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => snapshot.isLoading;
  @override
  int get reminderHistoryGeneration => 0;
  @override
  List<int> get reminderOffsetsMinutes =>
      snapshot.settings.reminderOffsetsMinutes;
  @override
  bool get allowUrgentDeadlineNightBreakthrough =>
      snapshot.settings.allowUrgentDeadlineNightBreakthrough;
  @override
  String get activeDeadlineChannelId =>
      snapshot.settings.activeDeadlineChannelId;
  @override
  bool get isUsingV3DeadlineChannel =>
      snapshot.settings.isUsingV3DeadlineChannel;
  @override
  bool get isUsingV2DeadlineChannel =>
      snapshot.settings.isUsingV2DeadlineChannel;
  @override
  bool get notificationDetails => snapshot.settings.notificationDetails;
  @override
  bool get notificationPrivacyPending => false;
  @override
  int get campusPrivacyCleanupRevision => 0;
  @override
  bool get backgroundCheckEnabled => snapshot.settings.backgroundCheckEnabled;
  @override
  int get backgroundCheckIntervalMinutes =>
      snapshot.settings.backgroundCheckIntervalMinutes;
  @override
  int get autoSyncIntervalMinutes => snapshot.settings.autoSyncIntervalMinutes;
  @override
  bool get notificationListenerEnabled =>
      snapshot.settings.notificationListenerEnabled;
  @override
  bool get newAssignmentReminderEnabled =>
      snapshot.settings.newAssignmentReminderEnabled;
  @override
  String? get backgroundWarning => null;
  @override
  DateTime? get nextBackgroundCheckAt => null;
  @override
  DateTime? get lastSyncAt => null;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  PersonalWorkspace get personal => PersonalWorkspace();
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  StudyNotebook get notebook => StudyNotebook();
  @override
  Future<bool> saveReminderRule(List<int> offsetsMinutes) async => true;
  @override
  Future<void> saveNotificationDetails(bool value) async {}
  @override
  Future<bool> saveBackgroundCheckEnabled(bool enabled) async => true;
  @override
  Future<bool> saveBackgroundCheckIntervalMinutes(int minutes) async => true;
  @override
  Future<bool> saveNotificationListenerEnabled(bool enabled) async => true;
  @override
  Future<bool> saveNewAssignmentReminderEnabled(bool enabled) async => true;
  @override
  Future<bool> saveAllowUrgentDeadlineNightBreakthrough(bool enabled) async =>
      true;
  @override
  Future<bool> saveDeadlineChannelId(String channelId) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  Future<TestDeadlineNotificationOutcome> sendTestDeadlineNotification({
    int delayMillis = 3000,
  }) async => const TestDeadlineNotificationOutcome(
    status: TestDeadlineNotificationStatus.scheduled,
  );
  @override
  Future<bool> showTestManualNotification({
    Duration delay = Duration.zero,
  }) async => true;
  @override
  Future<NotificationChimePreviewResult> previewNotificationChime() async =>
      const NotificationChimePreviewResult(played: true);
  @override
  Future<ReminderHealth> inspectNotificationHealth() async =>
      const ReminderHealth(notifications: true, exact: true);
  @override
  Future<BackgroundReminderHealth?> inspectBackgroundReminderHealth() async =>
      null;
  @override
  Future<bool> requestNotificationsPermission() async => true;
  @override
  Future<ReminderHistoryPage> loadReminderHistory({
    int? snapshotMaxId,
    int? beforeId,
    String? category,
    List<ReminderSubjectRef> subjectRefs = const <ReminderSubjectRef>[],
  }) async => ReminderHistoryPage(
    snapshotMaxId: 0,
    items: const <ReminderHistoryItem>[],
    nextBeforeId: null,
    checkedAt: _root._clock(),
    historyGeneration: 0,
  );
  @override
  Future<ReminderExplanation> explainReminder({
    required String kind,
    required String id,
  }) async => ReminderExplanation(
    checkedAt: _root._clock(),
    subjectKind: kind,
    subjectId: id,
    displayName: '',
    categories: const <ReminderCategoryExplanation>[],
    queryWarnings: const <String>[],
  );
  @override
  Future<void> retryReminderRecovery() async {}
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

class _StubCloudSyncActions implements CloudSyncActions {
  const _StubCloudSyncActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<CloudSyncViewSnapshot> get listenable => _root._cloudNotifier;
  @override
  CloudSyncViewSnapshot get snapshot => _root._cloudNotifier.value;
  @override
  int get accountEpoch => _root._sessionContext.value.epoch;
  @override
  String? get account => _root._sessionContext.value.account;
  @override
  bool get isAuthenticated => _root._sessionContext.value.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  ManualCloudSyncState get cloudSyncState => const ManualCloudSyncState(
    isConfigured: false,
    enabled: false,
    hasRecoveryCode: false,
    isSyncing: false,
    hasStorageError: false,
    pendingCount: 0,
    lastSyncedAt: null,
    lastResult: null,
  );
  @override
  bool get hasUnsyncedCloudChanges => false;
  @override
  bool get hasUnconfirmedCloudSettings => false;
  @override
  int get courseworkCloudSyncDropped => 0;
  @override
  int get courseworkCloudSyncUnabsorbed => 0;
  @override
  bool get hasCloudCheckpointRecoveryBackup => false;
  @override
  bool get hasUnverifiedCheckpointCopy => false;
  @override
  bool get journalRestoreFailed => false;
  @override
  String? get cloudCheckpointRecoveryFingerprint => null;
  @override
  void setCloudForegroundActive(bool active) {}
  @override
  Future<CloudSyncStatus?> refreshCloudFromHome() async => null;
  @override
  Future<CloudSyncResult> enableCloudSyncWithNewKey() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> enableCloudSyncWithRecoveryCode(String code) async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> resumeCloudSync() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> syncManualEntriesNow() async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<CloudSyncResult> disableCloudSync({bool forgetKey = false}) async =>
      const CloudSyncResult(CloudSyncStatus.disabled, pendingCount: 0);
  @override
  Future<String?> exportCloudSyncRecoveryCode() async => null;
  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies() async =>
      null;
  @override
  Future<bool> exportCheckpointRecoveryCopy({
    required int epoch,
    required String bundleFingerprint,
    required CheckpointRecoverySource source,
    required int slot,
    required String password,
  }) async => false;
  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    int expectedEpoch,
    String fingerprint,
  ) async => false;
  @override
  Future<bool> dismissUnverifiedRecoveryCopy({
    required int expectedEpoch,
    required String bundleFingerprint,
    required int slot,
  }) async => false;
}

class _StubHomeFeed implements HomeCourseworkFeed {
  const _StubHomeFeed(this._root);
  final StubJournalScope _root;

  CourseTermCatalog get _catalog => CourseTermCatalog.build(
    courses: _root._courses,
    assignments: _root._assignments,
    notices: const <CourseNotice>[],
    preferences: const CourseTermPreferences.empty(),
    now: _root._clock(),
  );

  AssignmentDisplayIndex get _index =>
      AssignmentDisplayIndex.from(_root._assignments);

  @override
  ValueListenable<HomeCourseworkSnapshot> get listenable => _root._homeNotifier;
  @override
  HomeCourseworkSnapshot get snapshot => _root._homeNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get account => snapshot.account;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  bool get allowUrgentDeadlineNightBreakthrough => false;
  @override
  String? get pinSaveError => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  String? get recoveryWarning => null;
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  List<String> get manualSaveWarnings => const <String>[];
  @override
  List<Assignment> get assignments => _root._assignments;
  @override
  List<Assignment> get visibleAssignments => _root._assignments;
  @override
  List<Assignment> get hiddenAssignments => const <Assignment>[];
  @override
  List<Assignment> get courseAssignments => _root._assignments;
  @override
  List<Assignment> get statsAssignments => _root._assignments;
  @override
  List<Assignment> get homeDisplayAssignments => AssignmentQuery.currentDisplay(
    _root._assignments,
    _root._clock(),
    index: _index,
    coursework: const LocalCourseworkState.empty(),
  );
  @override
  List<Assignment> get homeCatalogAssignments => _root._assignments;
  @override
  AssignmentDisplayIndex get homeDisplayIndex => _index;
  @override
  AssignmentSyncProgress? get homeSyncProgress => null;
  List<CourseworkGroup> get _groups => List<CourseworkGroup>.unmodifiable(
    AssignmentGrouping.group(_root._assignments),
  );

  @override
  List<CourseworkGroup> get localRecordGroups => _groups;
  @override
  List<CourseworkGroup> get courseworkGroups => _groups;
  @override
  List<CourseworkGroup> get hiddenCourseworkGroups => const <CourseworkGroup>[];
  @override
  List<CourseworkGroup> get localCourseTaskGroups => const <CourseworkGroup>[];
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  CourseTermCatalog get termCatalog => _catalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      const CourseTermPreferences.empty();
  @override
  HomeFilters get homeFilters => _root._filters;
  @override
  PinnedAssignments get pinnedAssignments => const PinnedAssignments.empty();
  @override
  List<String> get pinnedKeys => const <String>[];
  @override
  bool get hasManualPinOrder => false;
  @override
  LocalCourseworkState get courseworkState =>
      const LocalCourseworkState.empty();
  @override
  PersonalWorkspace get personal => PersonalWorkspace();
  @override
  StudyNotebook get notebook => StudyNotebook();
  @override
  Map<String, Assignment> get dailyPlanAssignmentLookup => <String, Assignment>{
    for (final item in _root._assignments) item.id: item,
  };
  @override
  bool follows(String courseKey) => true;
  @override
  bool isCourseActive(String courseKey) =>
      _catalog.isActiveOrRecalled(courseKey);
  @override
  List<Assignment> statsAssignmentsForScope(
    CourseTermScope scope, {
    DateTime? now,
  }) => _root._assignments;
  @override
  List<Assignment> homeCatalogAssignmentsWithSelectedCourse(
    String? selectedCourseKey,
  ) => _root._assignments;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  Assignment? findAssignment(String assignmentId) {
    for (final item in _root._assignments) {
      if (item.id == assignmentId) return item;
    }
    return null;
  }

  @override
  Assignment? findAnyAssignment(String assignmentId) =>
      findAssignment(assignmentId);
  @override
  Assignment? assignmentForDailyPlan(String assignmentId) =>
      findAssignment(assignmentId);
  @override
  bool isHomeDeadlinePending(String assignmentId) => false;
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) => false;
  @override
  LocalCourseworkEntry? courseworkEntryFor(Assignment assignment) => null;
  @override
  CourseworkDeadline? effectiveDeadlineFor(Assignment assignment) =>
      assignment.deadlineAt == null
      ? null
      : CourseworkDeadline(
          at: assignment.deadlineAt!,
          source: CourseworkDeadlineSource.official,
        );
  @override
  DateTime? manualDeadlineFor(Assignment assignment) => null;
  @override
  bool isLocallyCompleted(Assignment assignment) => false;
  @override
  bool isEffectivelyCompleted(Assignment assignment) => assignment.isCompleted;
  @override
  AssignmentChange? latestDeadlineChangeFor(Assignment assignment) => null;
  @override
  AssignmentChange? activeDeadlineAlertFor(Assignment assignment) => null;
  @override
  bool isPinned(Assignment assignment) => false;
  @override
  bool canTogglePin(Assignment assignment) => true;
  @override
  bool isManualPinned(ManualEntry entry) => false;
  @override
  bool canToggleManualPin(ManualEntry entry) => true;
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    if (_root.onSaveHomeFilters != null) {
      return _root.onSaveHomeFilters!(next, expectedEpoch);
    }
    _root.setHomeFilters(next);
    return true;
  }

  @override
  Future<bool> togglePin(Assignment assignment) async => true;
  @override
  Future<bool> toggleManualPin(ManualEntry entry) async => true;
  @override
  Future<bool> reorderPinned(List<String> visibleOrderedKeys) async => true;
  @override
  Future<bool> setManualDeadline(Assignment assignment, DateTime? at) async =>
      true;
  @override
  Future<bool> setLocallyCompleted(
    Assignment assignment,
    bool completed,
  ) async {
    if (_root.onSetLocallyCompleted != null) {
      return _root.onSetLocallyCompleted!(assignment, completed);
    }
    return true;
  }

  @override
  Future<bool> acknowledgeDeadlineAlert(String changeId) async => true;
  @override
  Future<void> updateCompletion(String assignmentId, bool completed) async {}
  @override
  Future<bool> hideAssignment(String assignmentId) async => true;
  @override
  Future<bool> setAssignmentsHidden(
    Iterable<String> assignmentIds,
    bool hidden,
  ) async => true;
  @override
  Future<bool> setCourseworkGroupHidden(
    CourseworkGroup group,
    bool hidden,
  ) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

class _StubCourseCatalogActions implements CourseCatalogActions {
  const _StubCourseCatalogActions(this._root);
  final StubJournalScope _root;

  @override
  ValueListenable<CourseCatalogSnapshot> get listenable =>
      _root._coursesNotifier;
  @override
  CourseCatalogSnapshot get snapshot => _root._coursesNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get account => snapshot.account;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  CourseTermCatalog get termCatalog => _root.home.termCatalog;
  @override
  CourseTermPreferences get courseTermPreferences =>
      const CourseTermPreferences.empty();
  @override
  CourseNoticeCollection get courseNotices => CourseNoticeCollection();
  @override
  int get unreadCourseNoticeCount => 0;
  @override
  CourseChapterCatalog get courseChapters => CourseChapterCatalog();
  @override
  int get pendingChapterSectionCount => 0;
  @override
  List<CourseworkGroup> get localRecordGroups => const <CourseworkGroup>[];
  @override
  List<Assignment> get courseAssignments => _root._assignments;
  @override
  bool follows(String courseKey) => true;
  @override
  bool isCourseActive(String courseKey) => _root.home.isCourseActive(courseKey);
  @override
  Future<void> followCourse(String courseKey, bool followed) async {}
  @override
  Future<bool> setCourseManualTerm(
    String courseKey,
    AcademicTerm? term,
  ) async => true;
  @override
  Future<bool> setCourseArchiveMode(
    String courseKey,
    CourseArchiveMode mode,
  ) async => true;
  @override
  Future<bool> setCourseBlockMode(
    String courseKey,
    CourseBlockMode mode,
  ) async => true;
  @override
  Future<bool> batchUpdateCourseTerms({
    required Iterable<String> courseKeys,
    AcademicTerm? manualTerm,
    bool updateManualTerm = false,
    CourseArchiveMode? archiveMode,
    CourseBlockMode? blockMode,
  }) async => true;
  @override
  Future<bool> dismissCourseRecall(String courseKey) async => true;
  @override
  Future<bool> archivePastCourses() async => true;
  @override
  Future<bool> markNoticeLocalRead(
    String noticeId, {
    bool read = true,
    int expectedEpoch = -1,
  }) async => true;
  @override
  Future<bool> markAllNoticesLocalRead({Iterable<String>? noticeIds}) async =>
      true;
  @override
  Future<ManualEntry?> createReminderFromNotice(
    CourseNotice notice, {
    required DateTime remindAt,
    int expectedEpoch = -1,
  }) async => null;
  @override
  Future<ManualEntry?> createTodoFromChapterNode(
    CourseChapterSnapshot snapshot,
    ChapterNode node, {
    DateTime? remindAt,
    int minutes = 30,
    int expectedEpoch = -1,
  }) async => null;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}

class _StubNotebookActions implements ManualNotebookActions {
  const _StubNotebookActions(this._root);
  final StubJournalScope _root;

  static final PersonalFileService _fileService = const PersonalFileService();
  static final ManualAttachmentService _attachmentService =
      ManualAttachmentService();

  @override
  ValueListenable<ManualNotebookSnapshot> get listenable =>
      _root._notebookNotifier;
  @override
  ManualNotebookSnapshot get snapshot => _root._notebookNotifier.value;
  @override
  int get accountEpoch => snapshot.accountEpoch;
  @override
  String? get account => snapshot.account;
  @override
  String? get accountHash => snapshot.accountHash;
  @override
  bool get isAuthenticated => snapshot.isAuthenticated;
  @override
  bool get isLoading => false;
  @override
  bool get allowUrgentDeadlineNightBreakthrough => false;
  @override
  List<String> get manualSaveWarnings => const <String>[];
  @override
  List<String> get serviceWarnings => const <String>[];
  @override
  String? get pinSaveError => null;
  @override
  String? get recoveryWarning => null;
  @override
  String? get operationError => null;
  @override
  String? get error => null;
  @override
  StudyNotebook get notebook => snapshot.notebook;
  @override
  PersonalWorkspace get personal => snapshot.personal;
  @override
  List<CourseRef> get courses => _root._courses;
  @override
  List<Assignment> get assignments => _root._assignments;
  @override
  List<Assignment> get hiddenAssignments => const <Assignment>[];
  @override
  PinnedAssignments get pinnedAssignments => snapshot.pinnedAssignments;
  @override
  List<CourseworkGroup> get courseworkGroups => const <CourseworkGroup>[];
  @override
  PersonalFileService get personalFileService => _fileService;
  @override
  ManualAttachmentService get manualAttachmentService => _attachmentService;
  @override
  bool follows(String courseKey) => true;
  @override
  bool isManualPinned(ManualEntry entry) => false;
  @override
  bool canToggleManualPin(ManualEntry entry) => true;
  @override
  Future<bool> toggleManualPin(ManualEntry entry) async => true;
  @override
  CourseworkGroup? courseworkGroupFor(String assignmentId) => null;
  @override
  Assignment? findAssignment(String assignmentId) =>
      _root.home.findAssignment(assignmentId);
  @override
  String newManualEntryId() => 'stub-manual-1';
  @override
  Future<bool> saveNotebook(
    StudyNotebook Function(StudyNotebook) update,
    int expectedEpoch,
  ) async => true;
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => true;
  @override
  String saveFeedback(
    bool saved, {
    required String successMessage,
    required String failureMessage,
    Iterable<String>? warnings,
  }) => saved ? successMessage : failureMessage;
}
