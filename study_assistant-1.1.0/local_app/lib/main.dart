import 'dart:async';

import 'src/services/app_update_controller.dart';
import 'src/features/assignment_changes_screen.dart';
import 'src/features/backup_screen.dart';
import 'src/features/cloud_sync_screen.dart';
import 'src/features/course_study_hub_screen.dart';
import 'src/features/daily_plan_screen.dart';
import 'src/features/display_settings_screen.dart';
import 'src/features/manual_agenda_screen.dart';
import 'src/features/manual_entry_detail_screen.dart';
import 'src/features/open_source_screen.dart';
import 'src/features/term_archives_screen.dart';
import 'src/features/personal_work_screen.dart';
import 'src/features/profile_records_screen.dart';
import 'src/features/reminder_history_screen.dart';
import 'src/features/reminder_status_screen.dart';
import 'src/features/widgets/update_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'src/features/help_feedback_screen.dart';
import 'src/features/local_records_screen.dart';
import 'src/features/course_list_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'src/app/app_back_navigation_policy.dart';
import 'src/app/app_deep_links.dart';
import 'src/app/app_shell.dart';
import 'src/app/journal_binding.dart';
import 'src/app/journal_motion.dart';
import 'src/app/transient_feedback.dart';
import 'src/app/unsaved_edit_guard.dart';
import 'src/features/assignment_detail_screen.dart';
import 'src/features/assignment_list_screen.dart';
import 'src/features/calendar_screen.dart';
import 'src/features/campus_screen.dart';
import 'src/features/login_screen.dart';
import 'src/features/profile_screen.dart';
import 'src/features/reminder_settings_screen.dart';
import 'src/features/stats_screen.dart';
import 'src/features/sync_status_screen.dart';
import 'src/features/widgets/update_dialog.dart';
import 'package:journal_core/journal_core.dart';
import 'src/services/app_log_recorder.dart';
import 'src/services/assignment_store.dart';
import 'src/services/background_reminder_gateway.dart';
import 'src/services/campus_store.dart';
import 'src/services/interaction_feedback_service.dart';
import 'src/services/local_notification_service.dart';
import 'src/services/local_record_query.dart';
import 'src/services/reminder_rule_store.dart';
import 'src/services/secure_session_store.dart';
import 'src/services/widget_snapshot_service.dart';

Future<void> main() async {
  JournalBinding.ensureInitialized();
  _installAppLogHandlers(AppLogRecorder.foreground);
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'HY': 'assets/licenses/HY.txt',
      'lpinyin': 'assets/licenses/lpinyin.txt',
      'CSUSTKit': 'assets/licenses/CSUSTKit.txt',
      'CSUSTPlanet': 'assets/licenses/CSUSTPlanet.txt',
      'fast_gbk': 'assets/licenses/fast_gbk.txt',
      'html': 'assets/licenses/html.txt',
      'xuexitong-cli': 'assets/licenses/xuexitong-cli.txt',
      'LXGW WenKai Screen / 霞鹜文楷': 'assets/type/OFL-WenKai.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString(entry.value));
    }
  });
  final sessionStore = SecureSessionStore();
  final notificationService = LocalNotificationService();
  final widgetSnapshotService = WidgetSnapshotService();
  final reminderRuleStore = ReminderRuleStore();

  final assignmentStore = AssignmentStore(
    sessionStore: sessionStore,
    notificationService: notificationService,
    cancelCampusDetails: notificationService.cancelCampusDetails,
    widgetSnapshotService: widgetSnapshotService,
    reminderRuleStore: reminderRuleStore,
    reminderHistoryEnabled: true,
    nativeReminderDeliveryEnabled: true,
  );
  InteractionFeedback.systemClickPrefs = () => assignmentStore.display;
  final campusStore = CampusStore(
    writeNotifications: (events, {required clearVisible}) =>
        notificationService.rescheduleCampus(
          events,
          clearVisible: clearVisible,
          courseworkOffsets: assignmentStore.isAuthenticated
              ? assignmentStore.reminderOffsetsMinutes
              : null,
        ),
  );

  await launchRestoredApp(
    assignmentStore,
    () {
      runApp(
        StudyAssistantApp(
          assignmentStore: assignmentStore,
          notificationService: notificationService,
          campusStore: campusStore,
        ),
      );
    },
    startupTasks: [
      () => initializeDateFormatting('zh_CN'),
      notificationService.initializeSafely,
      campusStore.restore,
    ],
  );
}

void _installAppLogHandlers(AppLogRecorder recorder) {
  assignmentStoreLogWarning = (tag, code, message, stackTrace) {
    unawaited(
      recorder.recordWarning(
        tag: tag,
        code: code,
        message: message,
        stackTrace: stackTrace,
      ),
    );
  };

  final previousFlutterHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    unawaited(
      recorder.recordError(
        tag: 'flutter',
        code: details.exception.runtimeType.toString(),
        message: 'Unhandled Flutter framework error',
        stackTrace: details.stack,
      ),
    );
    previousFlutterHandler?.call(details);
  };

  final dispatcher = PlatformDispatcher.instance;
  final previousPlatformHandler = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    unawaited(
      recorder.recordError(
        tag: 'platform',
        code: error.runtimeType.toString(),
        message: 'Unhandled platform error',
        stackTrace: stack,
      ),
    );
    return previousPlatformHandler?.call(error, stack) ?? false;
  };
}

/// Notification navigation must not observe an empty, unrestored snapshot.
/// Independent startup tasks run in parallel with session restore, and all
/// complete before [launch] mounts the app.
Future<void> launchRestoredApp(
  AssignmentStore store,
  VoidCallback launch, {
  List<Future<void> Function()> startupTasks = const [],
}) async {
  if (startupTasks.isEmpty) {
    await store.restoreSession();
  } else {
    await Future.wait<void>([
      for (final task in startupTasks) task(),
      store.restoreSession(),
    ]);
  }
  launch();
}

@pragma('vm:entry-point')
Future<void> backgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final recorder = AppLogRecorder(background: true);
  _installAppLogHandlers(recorder);
  const channel = MethodChannel(PlatformChannels.backgroundWorker);
  AssignmentStore? activeStore;
  var cancelled = false;

  Future<void> finish(Map<String, Object?> result) async {
    // The native worker can destroy this engine immediately after completion.
    // Bound the wait so local diagnostic IO cannot hold up the result.
    await recorder.flush().timeout(
      const Duration(milliseconds: 250),
      onTimeout: () {},
    );
    if (!cancelled) await channel.invokeMethod<void>('finished', result);
  }

  Future<void> run(Map<Object?, Object?> arguments) async {
    await initializeDateFormatting('zh_CN');
    final notificationService = LocalNotificationService();
    final expectedAccount = arguments['accountHash'] as String?;
    final expectedEpoch = (arguments['sessionEpoch'] as num?)?.toInt();
    final claimToken = arguments['claimToken'] as String?;
    final workerId = arguments['workerId'] as String?;
    final remoteStart =
        expectedAccount != null &&
            expectedEpoch != null &&
            expectedEpoch > 0 &&
            claimToken != null &&
            claimToken.isNotEmpty &&
            workerId != null &&
            workerId.isNotEmpty
        ? NotificationRemoteStartContext(
            accountHash: expectedAccount,
            sessionEpoch: expectedEpoch,
            claimToken: claimToken,
            workerId: workerId,
          )
        : null;
    final store = AssignmentStore(
      sessionStore: SecureSessionStore(),
      notificationService: notificationService,
      widgetSnapshotService: WidgetSnapshotService(),
      reminderRuleStore: ReminderRuleStore(),
      manageBackgroundSchedule: false,
      nativeLeaseOwner: arguments['leaseOwner'] as String?,
      notificationRemoteStart: remoteStart,
      backgroundSignalVersion: (arguments['signalVersion'] as num?)?.toInt(),
      reminderHistoryEnabled: true,
      nativeReminderDeliveryEnabled: true,
      logRecorder: recorder,
    );
    activeStore = store;
    try {
      await store.restoreSession();
      if (cancelled) return;
      if (expectedAccount != null && expectedAccount != store.accountHash) {
        await finish({
          'success': false,
          'skipped': true,
          'nextTargetAt': null,
          'message': '后台任务所属账号已变化，已拒绝旧账号结果',
        });
        return;
      }
      final reason = arguments['reason'] as String?;
      final trigger = switch (reason) {
        'daytime' => BackgroundSyncTrigger.daytime,
        'notification_signal' => BackgroundSyncTrigger.notificationSignal,
        _ => BackgroundSyncTrigger.daytime,
      };
      final result = await store.runBackgroundAutomaticCheck(trigger);
      if (cancelled) return;
      await finish({
        'success': result.success,
        'skipped': result.skipped,
        'nextTargetAt': result.nextTargetAt?.millisecondsSinceEpoch,
        'message': result.message,
        'skipReason': result.skipReason,
        'remoteReadInvoked': result.remoteReadInvoked,
      });
    } catch (error, stack) {
      unawaited(
        recorder.recordError(
          tag: 'background',
          code: 'worker_failed',
          message: 'Background check worker failed',
          stackTrace: stack,
        ),
      );
      if (!cancelled) {
        await finish({
          'success': false,
          'skipped': false,
          'nextTargetAt': null,
          'message': error.toString(),
        });
      }
    } finally {
      activeStore = null;
      store.dispose();
    }
  }

  channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'run':
        final arguments =
            (call.arguments as Map<Object?, Object?>?) ?? const {};
        unawaited(run(arguments));
        return null;
      case 'cancel':
        cancelled = true;
        activeStore?.cancelSynchronization();
        return null;
      default:
        throw MissingPluginException('未知后台任务 ${call.method}');
    }
  });
  await channel.invokeMethod<void>('ready');
}

class StudyAssistantApp extends StatefulWidget {
  const StudyAssistantApp({
    super.key,
    required this.assignmentStore,
    required this.notificationService,
    this.updateController,
    this.clock,
    this.onExitApp,
    this.campusStore,
  });

  final AssignmentStore assignmentStore;
  final LocalNotificationService notificationService;
  final CampusStore? campusStore;
  final AppUpdateController? updateController;
  final DateTime Function()? clock;
  final Future<void> Function()? onExitApp;

  @override
  State<StudyAssistantApp> createState() => _StudyAssistantAppState();
}

class _StudyAssistantAppState extends State<StudyAssistantApp>
    with WidgetsBindingObserver {
  AssignmentStore get assignmentStore => widget.assignmentStore;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _leaveGuard = UnsavedEditGuard();
  final _notificationFeedback = TransientFeedbackController();
  final _overlayResetSignal = OverlayResetNotifier();
  late final AppNavigationObserver _rootNavObserver = AppNavigationObserver(
    _overlayResetSignal.markChanged,
  );
  late final AppNavigationObserver _shellNavObserver = AppNavigationObserver(
    _overlayResetSignal.markChanged,
  );
  late final GoRouter _router;
  late final AppUpdateController _updates;
  bool _pendingUpdatePrompt = false;
  bool _notificationRouterReady = false;
  bool? _campusNoticeDetails;
  bool? _campusNoticeUrgency;
  List<int>? _campusNoticeOffsets;
  int? _campusPrivacyCleanupRevision;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates = widget.updateController ?? AppUpdateController();
    _router = _buildRouter();
    widget.notificationService.setPayloadHandler(_handleNotificationPayload);
    _lastAuthenticated = assignmentStore.isAuthenticated;
    _lastAccountEpoch = assignmentStore.accountEpoch;
    _lastAccountHash = assignmentStore.accountHash;
    _themeMode = assignmentStore.display.themeMode;
    _fontChoice = assignmentStore.display.fontChoice;
    assignmentStore.addListener(_handleStoreChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _notificationRouterReady = true;
      _updateCampusNoticePolicy();
      _checkUpdateOnStartup();
    });
  }

  late JournalThemeMode _themeMode;
  late FontChoice _fontChoice;
  bool _lastAuthenticated = false;
  int _lastAccountEpoch = 0;
  String? _lastAccountHash;

  void _handleStoreChanged() {
    final mode = assignmentStore.display.themeMode;
    if (_themeMode != mode) setState(() => _themeMode = mode);
    final fontChoice = assignmentStore.display.fontChoice;
    if (_fontChoice != fontChoice) setState(() => _fontChoice = fontChoice);
    _handleStoreIdentityChanged();
    _updateCampusNoticePolicy();
  }

  void _updateCampusNoticePolicy() {
    final campus = widget.campusStore;
    if (campus == null) return;
    final details = widget.notificationService.showDetails;
    final urgency = widget.notificationService.allowUrgentNightBreakthrough;
    final offsets = assignmentStore.isAuthenticated
        ? assignmentStore.reminderOffsetsMinutes
        : null;
    final privacyRevision = assignmentStore.campusPrivacyCleanupRevision;
    if (details == _campusNoticeDetails &&
        urgency == _campusNoticeUrgency &&
        listEquals(offsets, _campusNoticeOffsets) &&
        privacyRevision == _campusPrivacyCleanupRevision) {
      return;
    }
    _campusNoticeDetails = details;
    _campusNoticeUrgency = urgency;
    _campusNoticeOffsets = offsets;
    _campusPrivacyCleanupRevision = privacyRevision;
    unawaited(campus.replan(clearVisible: !details));
  }

  /// Account replacement must invalidate the old dialog/approval before a new
  /// page can inherit it. Other store notifications leave the guard alone.
  void _handleStoreIdentityChanged() {
    final authenticated = assignmentStore.isAuthenticated;
    final epoch = assignmentStore.accountEpoch;
    final accountHash = assignmentStore.accountHash;
    if (authenticated == _lastAuthenticated &&
        epoch == _lastAccountEpoch &&
        accountHash == _lastAccountHash) {
      return;
    }
    final wasAuthenticated = _lastAuthenticated;
    _lastAuthenticated = authenticated;
    _lastAccountEpoch = epoch;
    _lastAccountHash = accountHash;
    _leaveGuard.invalidate();
    _notificationFeedback.dismiss();
    // Account-bound secondary/editor pages (including /plan with a cached
    // accountEpoch and query-scoped views) must be evicted on an in-place
    // account replacement so stale state cannot leak or block saves.
    if (authenticated && wasAuthenticated) {
      final uri = AppShell.currentUriOf(_router);
      final isCleanRootTab =
          AppShell.primaryTabPaths.contains(uri.path) && !uri.hasQuery;
      final isStaticRoute =
          uri.path == '/login' ||
          _isCampusRoute(uri.path) ||
          uri.path == '/help' ||
          uri.path == '/open-source';
      if (!isCleanRootTab && !isStaticRoute) {
        _router.go('/assignments');
      }
    }
  }

  Future<void> _checkUpdateOnStartup() async {
    _pendingUpdatePrompt = await _updates.checkOnStartup();
    _showPendingUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _showPendingUpdate();
  }

  void _showPendingUpdate() {
    if (!mounted || !_pendingUpdatePrompt) return;
    if (_updates.hasShownDialog) {
      _pendingUpdatePrompt = false;
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final c = _navigatorKey.currentContext;
    if (c != null && c.mounted && _updates.phase == UpdatePhase.available) {
      _pendingUpdatePrompt = false;
      showUpdateDialog(c, _updates, refreshOnOpen: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    assignmentStore.removeListener(_handleStoreChanged);
    _notificationFeedback.dispose();
    _overlayResetSignal.dispose();
    if (widget.updateController == null) _updates.dispose();
    _router.dispose();
    widget.notificationService.setPayloadHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return UnsavedEditGuardScope(
      guard: _leaveGuard,
      child: AppUpdateScope(
        controller: _updates,
        child: MaterialApp.router(
          title: '学习通课业手记',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: StudyAssistantTheme.forFont(_fontChoice, Brightness.light),
          darkTheme: StudyAssistantTheme.forFont(_fontChoice, Brightness.dark),
          themeAnimationDuration: JournalMotion.themeTransitionDuration(
            context,
          ),
          themeAnimationCurve: JournalMotion.easeOut,
          themeMode: switch (_themeMode) {
            JournalThemeMode.system => ThemeMode.system,
            JournalThemeMode.light => ThemeMode.light,
            JournalThemeMode.dark => ThemeMode.dark,
          },
          routerConfig: _router,
        ),
      ),
    );
  }

  DateTime? _parseDayQuery(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    return candidate;
  }

  Page<void> _buildPrimaryTabPage(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) {
    return NoTransitionPage<void>(key: state.pageKey, child: child);
  }

  GoRouter _buildRouter() {
    final platformUri = Uri.tryParse(
      WidgetsBinding.instance.platformDispatcher.defaultRouteName,
    );
    final ownedInitialLink =
        platformUri != null && AppDeepLinks.isOwnedNotificationUri(platformUri);
    return GoRouter(
      navigatorKey: _navigatorKey,
      observers: [_rootNavObserver],
      refreshListenable: assignmentStore.authListenable,
      // go_router 14.8.1 _effectiveInitialLocation rebuilds an empty-path
      // platform URI as Uri(path: '/', queryParameters: {}). That loses the
      // scheme/host of native digest links and yields '/?' before redirect.
      // Preserve only recognized app links here; ordinary errors stay errors.
      overridePlatformDefaultLocation: ownedInitialLink,
      initialLocation: ownedInitialLink
          ? _notificationTarget(platformUri.toString())
          : assignmentStore.isAuthenticated
          ? '/assignments'
          : '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, state) => LoginScreen(
            store: assignmentStore,
            returnTo: state.uri.queryParameters['from'],
            campusAvailable: widget.campusStore != null,
          ),
        ),
        if (widget.campusStore case final campus?) ...[
          GoRoute(
            path: '/campus',
            builder: (_, __) => CampusScreen(store: campus),
          ),
          for (final entry in CampusScreen.paths.entries)
            GoRoute(
              path: entry.value,
              builder: (_, state) => CampusScreen(
                store: campus,
                source: entry.key,
                focusId: state.uri.queryParameters['event'],
              ),
            ),
        ],
        ShellRoute(
          observers: [_shellNavObserver],
          builder: (_, __, child) => AppShell(
            assignmentStore: assignmentStore,
            leaveGuard: _leaveGuard,
            clock: widget.clock,
            onExitApp: widget.onExitApp,
            overlayResetListenable: _overlayResetSignal,
            child: child,
          ),
          routes: [
            GoRoute(
              path: '/agenda',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/agenda'),
              builder: (_, __) => ManualAgendaScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/terms',
              builder: (_, __) => TermArchivesScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/plan',
              builder: (_, state) => DailyPlanScreen(
                store: assignmentStore,
                focusAssignmentId: state.uri.queryParameters['focus'],
              ),
            ),
            GoRoute(
              path: '/personal/:id',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/personal'),
              builder: (_, s) => PersonalWorkScreen(
                store: assignmentStore,
                assignmentId: s.pathParameters['id']!,
              ),
            ),
            GoRoute(
              path: '/reminder-health',
              redirect: (_, __) => '/reminders',
            ),
            GoRoute(
              path: '/reminder-history',
              builder: (_, __) => ReminderHistoryScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/reminder-status/:kind/:id',
              builder: (_, state) => ReminderStatusScreen(
                store: assignmentStore,
                kind: state.pathParameters['kind']!,
                id: state.pathParameters['id']!,
                hasUnsavedEdits: state.uri.queryParameters['unsaved'] == '1',
              ),
            ),
            GoRoute(
              path: '/changes',
              builder: (_, __) =>
                  AssignmentChangesScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/backup',
              builder: (_, __) => BackupScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/settings/cloud-sync',
              builder: (_, __) => CloudSyncScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/assignments',
              pageBuilder: (context, state) => _buildPrimaryTabPage(
                context,
                state,
                Theme(
                  data: StudyAssistantTheme.forFont(
                    _fontChoice,
                    Theme.of(context).brightness,
                    home: true,
                  ),
                  child: AssignmentListScreen(
                    store: assignmentStore,
                    campusStore: widget.campusStore,
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/assignments/new',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/assignments'),
              builder: (_, state) => ManualEntryEditor(
                store: assignmentStore,
                initialCourse: state.uri.queryParameters['course'],
                initialKind: state.uri.queryParameters['kind'],
                routeScope: '/assignments',
              ),
            ),
            GoRoute(
              path: '/assignments/manual/:id/edit',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/assignments'),
              builder: (_, state) => ManualEntryEditor(
                store: assignmentStore,
                entryId: state.pathParameters['id'],
                routeScope: '/assignments',
              ),
            ),
            GoRoute(
              path: '/assignments/manual/:id',
              builder: (_, state) => ManualEntryDetailScreen(
                store: assignmentStore,
                entryId: state.pathParameters['id']!,
              ),
            ),
            GoRoute(
              path: '/assignments/:id',
              builder: (_, state) => AssignmentDetailScreen(
                store: assignmentStore,
                assignmentId: state.pathParameters['id']!,
              ),
            ),
            GoRoute(
              path: '/calendar',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/calendar'),
              pageBuilder: (context, state) => _buildPrimaryTabPage(
                context,
                state,
                CalendarScreen(
                  store: assignmentStore,
                  campusStore: widget.campusStore,
                ),
              ),
            ),
            GoRoute(
              path: '/calendar/new',
              onExit: (_, __) =>
                  _leaveGuard.confirmLeave(routeScope: '/calendar'),
              builder: (_, state) => ManualEntryEditor(
                store: assignmentStore,
                initialDay: _parseDayQuery(state.uri.queryParameters['day']),
                initialKind: state.uri.queryParameters['kind'],
                routeScope: '/calendar',
              ),
            ),
            GoRoute(
              path: '/stats',
              pageBuilder: (context, state) => _buildPrimaryTabPage(
                context,
                state,
                StatsScreen(store: assignmentStore),
              ),
            ),
            GoRoute(
              path: '/sync',
              builder: (_, state) => SyncStatusScreen(
                store: assignmentStore,
                expandIssues: state.uri.queryParameters['expand'] == 'issues',
              ),
            ),
            GoRoute(
              path: '/reminders',
              builder: (_, __) =>
                  ReminderSettingsScreen(assignmentStore: assignmentStore),
            ),
            GoRoute(
              path: '/help',
              builder: (_, __) => HelpFeedbackScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/records',
              builder: (_, state) => LocalRecordsScreen(
                store: assignmentStore,
                initialFilter: LocalRecordFilterSpec.fromQueryParameters(
                  state.uri.queryParameters,
                ),
              ),
            ),
            GoRoute(
              path: '/courses',
              builder: (_, __) => CourseListScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/profile',
              pageBuilder: (context, state) => _buildPrimaryTabPage(
                context,
                state,
                ProfileScreen(
                  store: assignmentStore,
                  campusStore: widget.campusStore,
                ),
              ),
            ),
            GoRoute(
              path: '/profile/records',
              builder: (_, __) => ProfileRecordsScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/profile/display',
              builder: (_, __) => DisplaySettingsScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/open-source',
              builder: (_, __) => const OpenSourceScreen(),
            ),
            GoRoute(
              path: '/course-hub',
              builder: (_, state) => CourseStudyHubScreen(
                store: assignmentStore,
                initialTab: state.uri.queryParameters['tab'],
                initialCourseKey: state.uri.queryParameters['courseKey'],
              ),
            ),
          ],
        ),
      ],
      redirect: (_, state) {
        // Only owned external links use notification recovery. Internal
        // routing failures keep go_router's normal error page and diagnosis.
        if (AppDeepLinks.isOwnedNotificationUri(state.uri)) {
          return _notificationTarget(state.uri.toString());
        }

        final loggedIn = assignmentStore.isAuthenticated;
        final loggingIn = state.matchedLocation == '/login';
        if (!loggedIn && !loggingIn && !_isCampusRoute(state.matchedLocation)) {
          final target = AppDeepLinks.validatedAssignmentLocation(
            state.uri.toString(),
          );
          return target == null
              ? '/login'
              : Uri(
                  path: '/login',
                  queryParameters: {'from': target},
                ).toString();
        }
        if (loggedIn &&
            loggingIn &&
            state.uri.queryParameters['reauth'] != '1') {
          return loginSuccessLocation(state.uri.queryParameters['from']);
        }
        return null;
      },
    );
  }

  bool _isCampusRoute(String path) =>
      widget.campusStore != null &&
      (path == '/campus' || CampusScreen.paths.containsValue(path));

  void _handleNotificationPayload(String payload) {
    unawaited(_navigateForNotification(payload));
  }

  String _notificationTarget(String payload) {
    final campus = widget.campusStore;
    if (campus != null && AppDeepLinks.isCampusPayload(payload)) {
      return AppDeepLinks.campusNotificationLocation(
        payload,
        contains: (value) =>
            campus.events.any((event) => event.deepLinkId == value),
      )!;
    }
    var missing = false;
    final target = AppDeepLinks.notificationLocation(
      payload,
      containsAssignment: (id) {
        final exists = assignmentStore.findAssignment(id) != null;
        missing = !exists;
        return exists;
      },
      containsManualEntry: (id) =>
          assignmentStore.notebook.entries.any((item) => item.id == id),
    );
    if (missing) {
      debugPrint(
        '[NotificationRoute] assignment_missing_from_current_snapshot',
      );
      final epoch = assignmentStore.accountEpoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || epoch != assignmentStore.accountEpoch) return;
        final context = _navigatorKey.currentContext;
        if (context != null) {
          _notificationFeedback.show(
            context,
            const SnackBar(content: Text('通知对应的课业暂不可用，已返回课业列表')),
          );
        }
      });
    }
    return target;
  }

  Future<void> _navigateForNotification(String payload) async {
    final epoch = assignmentStore.accountEpoch;
    final campus = AppDeepLinks.isCampusPayload(payload)
        ? widget.campusStore
        : null;
    final campusEpoch = campus?.campusBindingEpoch;
    // Only a cached click delivered during initState needs the first frame.
    // Warm clicks must enter the shared guard immediately: delaying them a
    // frame would let older notifications supersede a newer tab selection.
    if (!_notificationRouterReady) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || assignmentStore.accountEpoch != epoch) return;
    final target = _notificationTarget(payload);
    // A notification for the exact current route (including query parameters)
    // must not ask to discard a draft or approve a future exit; a query-scoped
    // recovery view like /assignments?scope=noDeadline must still navigate home.
    if (AppShell.currentUriOf(_router).toString() == target) return;
    // A dirty editor must not be replaced by a notification deep link without
    // the same confirmation used for back navigation. `navigate` also makes
    // concurrent notifications/tabs resolve to one winning destination.
    await _leaveGuard.navigate(
      isCurrent: () =>
          mounted &&
          assignmentStore.accountEpoch == epoch &&
          campus?.campusBindingEpoch == campusEpoch,
      // A same-account sync can remove the record while the discard dialog
      // is open. Resolve again at commit, without delaying guard ordering.
      action: () => _router.go(_notificationTarget(payload)),
    );
  }
}
