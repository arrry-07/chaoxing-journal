import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';

import '../app/app_deep_links.dart';
import '../app/app_shell.dart';
import '../app/study_assistant_app.dart';
import '../domain/scope/journal_scope.dart';
import '../features/assignment_changes_screen.dart';
import '../features/assignment_detail_screen.dart';
import '../features/assignment_list_screen.dart';
import '../features/backup_screen.dart';
import '../features/calendar_screen.dart';
import '../features/campus_screen.dart';
import '../features/cloud_sync_screen.dart';
import '../features/course_list_screen.dart';
import '../features/course_study_hub_screen.dart';
import '../features/daily_plan_screen.dart';
import '../features/debug/component_gallery_screen.dart';
import '../features/display_settings_screen.dart';
import '../features/help_feedback_screen.dart';
import '../features/local_records_screen.dart';
import '../features/login_screen.dart';
import '../features/manual_agenda_screen.dart';
import '../features/manual_entry_detail_screen.dart';
import '../features/open_source_screen.dart';
import '../features/personal_work_screen.dart';
import '../features/profile_records_screen.dart';
import '../features/profile_screen.dart';
import '../features/reminder_history_screen.dart';
import '../features/reminder_settings_screen.dart';
import '../features/reminder_status_screen.dart';
import '../features/stats_screen.dart';
import '../features/sync_status_screen.dart';
import '../features/term_archives_screen.dart';
import '../services/local_notification_service.dart';

bool isCampusRoutePath(String path, {required bool campusEnabled}) =>
    campusEnabled &&
    (path == '/campus' || CampusScreen.paths.containsValue(path));

/// `/debug/gallery` is registered strictly in debug or offline demo builds.
bool isDebugGalleryRouteEnabled({
  bool debugMode = kDebugMode,
  bool demoMode = BuildEnvConfig.demoMode,
}) => debugMode || demoMode;

DateTime? parseDayQuery(String? raw) {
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

GoRouter createAppRouter(StudyAssistantRouterBindings bindings) {
  JournalScopeData scope() => bindings.currentScope;
  final campusController = bindings.campusController;
  final leaveGuard = bindings.leaveGuard;
  final platformUri = Uri.tryParse(
    WidgetsBinding.instance.platformDispatcher.defaultRouteName,
  );
  final ownedInitialLink =
      platformUri != null && AppDeepLinks.isOwnedNotificationUri(platformUri);
  return GoRouter(
    navigatorKey: bindings.navigatorKey,
    observers: [bindings.rootNavObserver],
    refreshListenable:
        bindings.authRefreshListenable ?? scope().session.authListenable,
    // go_router 14.8.1 _effectiveInitialLocation rebuilds an empty-path
    // platform URI as Uri(path: '/', queryParameters: {}). That loses the
    // scheme/host of native digest links and yields '/?' before redirect.
    // Preserve only recognized app links here; ordinary errors stay errors.
    overridePlatformDefaultLocation: ownedInitialLink,
    initialLocation: ownedInitialLink
        ? bindings.notificationTarget(platformUri.toString())
        : scope().session.isAuthenticated
        ? '/assignments'
        : '/login',
    routes: [
      GoRoute(
        path: '/login',
        builder: (_, state) => LoginScreen(
          session: scope().session,
          returnTo: state.uri.queryParameters['from'],
          campusAvailable: campusController != null,
        ),
      ),
      if (isDebugGalleryRouteEnabled())
        GoRoute(
          path: '/debug/gallery',
          builder: (_, __) => const ComponentGalleryScreen(),
        ),
      if (campusController case final campus?) ...[
        GoRoute(
          path: '/campus',
          builder: (_, __) =>
              CampusScreen(controller: campus, clock: bindings.clock),
        ),
        for (final entry in CampusScreen.paths.entries)
          GoRoute(
            path: entry.value,
            builder: (_, state) => CampusScreen(
              controller: campus,
              source: entry.key,
              focusId: state.uri.queryParameters['event'],
              clock: bindings.clock,
            ),
          ),
      ],
      ShellRoute(
        observers: [bindings.shellNavObserver],
        builder: (_, __, child) => AppShell(
          scope: scope(),
          leaveGuard: leaveGuard,
          clock: bindings.clock,
          onExitApp: bindings.onExitApp,
          overlayResetListenable: bindings.overlayResetSignal,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/agenda',
            onExit: (_, __) => leaveGuard.confirmLeave(routeScope: '/agenda'),
            builder: (_, __) => ManualAgendaScreen(
              notebook: scope().notebook,
              display: scope().display,
              clock: bindings.clock,
            ),
          ),
          GoRoute(
            path: '/terms',
            builder: (_, __) => TermArchivesScreen(notebook: scope().notebook),
          ),
          GoRoute(
            path: '/plan',
            builder: (_, state) => DailyPlanScreen(
              home: scope().home,
              display: scope().display,
              focusAssignmentId: state.uri.queryParameters['focus'],
            ),
          ),
          GoRoute(
            path: '/personal/:id',
            onExit: (_, __) => leaveGuard.confirmLeave(routeScope: '/personal'),
            builder: (_, s) => PersonalWorkScreen(
              notebook: scope().notebook,
              display: scope().display,
              assignmentId: s.pathParameters['id']!,
              externalLinkService: bindings.externalLinkService,
            ),
          ),
          GoRoute(path: '/reminder-health', redirect: (_, __) => '/reminders'),
          GoRoute(
            path: '/reminder-history',
            builder: (_, __) =>
                ReminderHistoryScreen(reminders: scope().reminders),
          ),
          GoRoute(
            path: '/reminder-status/:kind/:id',
            builder: (_, state) => ReminderStatusScreen(
              reminders: scope().reminders,
              kind: state.pathParameters['kind']!,
              id: state.pathParameters['id']!,
              hasUnsavedEdits: state.uri.queryParameters['unsaved'] == '1',
              permissionSettingsService:
                  bindings.permissionSettingsService ??
                  const PermissionSettingsService(),
            ),
          ),
          GoRoute(
            path: '/changes',
            builder: (_, __) => AssignmentChangesScreen(sync: scope().sync),
          ),
          GoRoute(
            path: '/backup',
            builder: (_, __) => BackupScreen(
              session: scope().session,
              service: bindings.backupService,
            ),
          ),
          GoRoute(
            path: '/settings/cloud-sync',
            builder: (_, __) => CloudSyncScreen(cloudSync: scope().cloudSync),
          ),
          GoRoute(
            path: '/assignments',
            pageBuilder: (context, state) => _buildPrimaryTabPage(
              context,
              state,
              Theme(
                data: StudyAssistantTheme.forFont(
                  bindings.fontChoice(),
                  Theme.of(context).brightness,
                  home: true,
                ),
                child: AssignmentListScreen(
                  home: scope().home,
                  notebook: scope().notebook,
                  sync: scope().sync,
                  cloudSync: scope().cloudSync,
                  display: scope().display,
                  reminders: scope().reminders,
                  campusController: campusController,
                  clock: bindings.clock,
                  externalLinkService: bindings.externalLinkService,
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/assignments/new',
            onExit: (_, __) =>
                leaveGuard.confirmLeave(routeScope: '/assignments'),
            builder: (_, state) => ManualEntryEditor(
              notebook: scope().notebook,
              reminders: scope().reminders,
              display: scope().display,
              initialCourse: state.uri.queryParameters['course'],
              initialKind: state.uri.queryParameters['kind'],
              routeScope: '/assignments',
            ),
          ),
          GoRoute(
            path: '/assignments/manual/:id/edit',
            onExit: (_, __) =>
                leaveGuard.confirmLeave(routeScope: '/assignments'),
            builder: (_, state) => ManualEntryEditor(
              notebook: scope().notebook,
              reminders: scope().reminders,
              display: scope().display,
              entryId: state.pathParameters['id'],
              routeScope: '/assignments',
            ),
          ),
          GoRoute(
            path: '/assignments/manual/:id',
            builder: (_, state) => ManualEntryDetailScreen(
              notebook: scope().notebook,
              reminders: scope().reminders,
              display: scope().display,
              entryId: state.pathParameters['id']!,
              clock: bindings.clock,
            ),
          ),
          GoRoute(
            path: '/assignments/:id',
            builder: (_, state) => AssignmentDetailScreen(
              home: scope().home,
              sync: scope().sync,
              display: scope().display,
              assignmentId: state.pathParameters['id']!,
              clock: bindings.clock,
              externalLinkService: bindings.externalLinkService,
            ),
          ),
          GoRoute(
            path: '/calendar',
            onExit: (_, __) => leaveGuard.confirmLeave(routeScope: '/calendar'),
            pageBuilder: (context, state) => _buildPrimaryTabPage(
              context,
              state,
              CalendarScreen(
                home: scope().home,
                notebook: scope().notebook,
                sync: scope().sync,
                display: scope().display,
                reminders: scope().reminders,
                campusController: campusController,
                clock: bindings.clock,
              ),
            ),
          ),
          GoRoute(
            path: '/calendar/new',
            onExit: (_, __) => leaveGuard.confirmLeave(routeScope: '/calendar'),
            builder: (_, state) => ManualEntryEditor(
              notebook: scope().notebook,
              reminders: scope().reminders,
              display: scope().display,
              initialDay: parseDayQuery(state.uri.queryParameters['day']),
              initialKind: state.uri.queryParameters['kind'],
              routeScope: '/calendar',
            ),
          ),
          GoRoute(
            path: '/stats',
            pageBuilder: (context, state) => _buildPrimaryTabPage(
              context,
              state,
              StatsScreen(
                home: scope().home,
                courses: scope().courses,
                sync: scope().sync,
                display: scope().display,
                clock: bindings.clock,
              ),
            ),
          ),
          GoRoute(
            path: '/sync',
            builder: (_, state) => SyncStatusScreen(
              sync: scope().sync,
              reminders: scope().reminders,
              display: scope().display,
              expandIssues: state.uri.queryParameters['expand'] == 'issues',
            ),
          ),
          GoRoute(
            path: '/reminders',
            builder: (_, __) => ReminderSettingsScreen(
              reminders: scope().reminders,
              display: scope().display,
              permissionSettingsService:
                  bindings.permissionSettingsService ??
                  const PermissionSettingsService(),
            ),
          ),
          GoRoute(
            path: '/help',
            builder: (_, __) => HelpFeedbackScreen(
              sync: scope().sync,
              links: bindings.externalLinkService,
              submissionService: bindings.feedbackSubmissionService,
              diagnosticsLoader: bindings.feedbackDiagnosticsLoader,
            ),
          ),
          GoRoute(
            path: '/records',
            builder: (_, state) => LocalRecordsScreen(
              home: scope().home,
              display: scope().display,
              initialFilter: LocalRecordFilterSpec.fromQueryParameters(
                state.uri.queryParameters,
              ),
              clock: bindings.clock,
            ),
          ),
          GoRoute(
            path: '/courses',
            builder: (_, __) => CourseListScreen(
              courses: scope().courses,
              display: scope().display,
              clock: bindings.clock,
            ),
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) => _buildPrimaryTabPage(
              context,
              state,
              ProfileScreen(
                session: scope().session,
                display: scope().display,
                sync: scope().sync,
                cloudSync: scope().cloudSync,
                courses: scope().courses,
                notebook: scope().notebook,
                campusController: campusController,
                updateService: bindings.updateService,
                externalLinkService: bindings.externalLinkService,
              ),
            ),
          ),
          GoRoute(
            path: '/profile/records',
            builder: (_, __) =>
                ProfileRecordsScreen(home: scope().home, sync: scope().sync),
          ),
          GoRoute(
            path: '/profile/display',
            builder: (_, __) => DisplaySettingsScreen(display: scope().display),
          ),
          GoRoute(
            path: '/open-source',
            builder: (_, __) => const OpenSourceScreen(),
          ),
          GoRoute(
            path: '/course-hub',
            builder: (_, state) => CourseStudyHubScreen(
              courses: scope().courses,
              sync: scope().sync,
              home: scope().home,
              notebook: scope().notebook,
              display: scope().display,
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
        return bindings.notificationTarget(state.uri.toString());
      }

      final loggedIn = scope().session.isAuthenticated;
      final loggingIn = state.matchedLocation == '/login';
      final onDebugGallery =
          isDebugGalleryRouteEnabled() &&
          state.matchedLocation == '/debug/gallery';
      if (!loggedIn &&
          !loggingIn &&
          !onDebugGallery &&
          !isCampusRoutePath(
            state.matchedLocation,
            campusEnabled: campusController != null,
          )) {
        final target = AppDeepLinks.validatedAssignmentLocation(
          state.uri.toString(),
        );
        return target == null
            ? '/login'
            : Uri(path: '/login', queryParameters: {'from': target}).toString();
      }
      if (loggedIn && loggingIn && state.uri.queryParameters['reauth'] != '1') {
        return loginSuccessLocation(state.uri.queryParameters['from']);
      }
      return null;
    },
  );
}

class StudyAssistantApp extends StatelessWidget {
  const StudyAssistantApp({
    super.key,
    required this.scope,
    required this.notificationService,
    this.updateController,
    this.clock,
    this.onExitApp,
    this.campusController,
    this.permissionSettingsService,
    this.backupService,
    this.updateService,
    this.externalLinkService,
    this.feedbackSubmissionService,
    this.feedbackDiagnosticsLoader,
  });

  final JournalScopeData scope;
  final LocalNotificationService notificationService;
  final CampusController? campusController;
  final AppUpdateController? updateController;
  final DateTime Function()? clock;
  final Future<void> Function()? onExitApp;
  final PermissionSettingsService? permissionSettingsService;
  final BackupService? backupService;
  final AppUpdateService? updateService;
  final ExternalLinkService? externalLinkService;
  final FeedbackSubmissionService? feedbackSubmissionService;
  final Future<AppLogBundle> Function()? feedbackDiagnosticsLoader;

  @override
  Widget build(BuildContext context) {
    return StudyAssistantAppShell(
      scope: scope,
      notificationService: notificationService,
      campusController: campusController,
      updateController: updateController,
      clock: clock,
      onExitApp: onExitApp,
      permissionSettingsService: permissionSettingsService,
      backupService: backupService,
      updateService: updateService,
      externalLinkService: externalLinkService,
      feedbackSubmissionService: feedbackSubmissionService,
      feedbackDiagnosticsLoader: feedbackDiagnosticsLoader,
      routerBuilder: createAppRouter,
      isCampusRoute: (path) =>
          isCampusRoutePath(path, campusEnabled: campusController != null),
    );
  }
}
