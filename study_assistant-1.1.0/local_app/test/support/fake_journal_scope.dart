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
part 'fake_journal_scope_session.dart';
part 'fake_journal_scope_display.dart';
part 'fake_journal_scope_sync.dart';
part 'fake_journal_scope_reminders.dart';
part 'fake_journal_scope_cloud_sync.dart';
part 'fake_journal_scope_home.dart';
part 'fake_journal_scope_course_catalog.dart';
part 'fake_journal_scope_manual_notebook.dart';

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
