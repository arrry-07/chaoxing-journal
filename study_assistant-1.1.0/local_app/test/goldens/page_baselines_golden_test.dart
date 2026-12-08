@Tags(<String>['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/demo/demo_data_catalog.dart';
import 'package:study_assistant_mobile/src/features/assignment_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/backup_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/campus_screen.dart';
import 'package:study_assistant_mobile/src/features/cloud_sync_screen.dart';
import 'package:study_assistant_mobile/src/features/course_study_hub_screen.dart';
import 'package:study_assistant_mobile/src/features/login_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_entry_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/reminder_settings_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:study_assistant_mobile/src/features/sync_status_screen.dart';

import '../support/golden_font_loader.dart';

class _PageBaselineSpec {
  const _PageBaselineSpec({
    required this.name,
    required this.route,
    required this.scenario,
    required this.fileStem,
    required this.expectedScreen,
  });

  final String name;
  final String route;
  final DemoScenario scenario;
  final String fileStem;
  final Type expectedScreen;
}

final List<_PageBaselineSpec> _pageBaselineSpecs = <_PageBaselineSpec>[
  const _PageBaselineSpec(
    name: 'tab_assignments',
    route: '/assignments',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'tab_assignments',
    expectedScreen: AssignmentListScreen,
  ),
  const _PageBaselineSpec(
    name: 'tab_calendar',
    route: '/calendar',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'tab_calendar',
    expectedScreen: CalendarScreen,
  ),
  const _PageBaselineSpec(
    name: 'tab_stats',
    route: '/stats',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'tab_stats',
    expectedScreen: StatsScreen,
  ),
  const _PageBaselineSpec(
    name: 'tab_profile',
    route: '/profile',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'tab_profile',
    expectedScreen: ProfileScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_login',
    route: '/login',
    scenario: DemoScenario.loggedOutOnboarding,
    fileStem: 'page_login',
    expectedScreen: LoginScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_campus',
    route: '/campus',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'page_campus',
    expectedScreen: CampusScreen,
  ),
  _PageBaselineSpec(
    name: 'page_assignment_detail',
    route:
        '/assignments/${Uri.encodeComponent(DemoDataCatalog.primaryAssignmentId)}',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'page_assignment_detail',
    expectedScreen: AssignmentDetailScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_manual_detail',
    route: '/assignments/manual/${DemoDataCatalog.primaryManualEntryId}',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'page_manual_detail',
    expectedScreen: ManualEntryDetailScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_course_hub',
    route: '/course-hub',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'page_course_hub',
    expectedScreen: CourseStudyHubScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_sync_status',
    route: '/sync',
    scenario: DemoScenario.partialSyncWithIssue,
    fileStem: 'page_sync_status',
    expectedScreen: SyncStatusScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_reminder_settings',
    route: '/reminders',
    scenario: DemoScenario.fullMixedTimeline,
    fileStem: 'page_reminder_settings',
    expectedScreen: ReminderSettingsScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_cloud_sync',
    route: '/settings/cloud-sync',
    scenario: DemoScenario.cloudSyncEnabledWithRecovery,
    fileStem: 'page_cloud_sync',
    expectedScreen: CloudSyncScreen,
  ),
  const _PageBaselineSpec(
    name: 'page_backup',
    route: '/backup',
    scenario: DemoScenario.cloudSyncEnabledWithRecovery,
    fileStem: 'page_backup',
    expectedScreen: BackupScreen,
  ),
];

/// Canonical 26-page golden baselines (`393x852 @ 2.0x`, `TextScaler.noScaling`).
///
/// Baselines are generated and verified under `TZ=UTC` (the full local gate
/// timezone) so screens that format timestamps via `.toLocal()` or evaluate
/// local quiet-hour windows match deterministically in `verify_local_gate.py`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    ensureGoldenUtcTimezone();
    await loadGoldenFonts();
  });

  group('Page baselines (26 light/dark goldens)', () {
    for (final spec in _pageBaselineSpecs) {
      for (final mode in const <JournalThemeMode>[
        JournalThemeMode.light,
        JournalThemeMode.dark,
      ]) {
        final suffix = mode == JournalThemeMode.light ? 'light' : 'dark';
        final brightness = mode == JournalThemeMode.light
            ? Brightness.light
            : Brightness.dark;
        testWidgets('${spec.name} ($suffix)', (tester) async {
          configureGoldenViewport(tester, brightness: brightness);

          final demo = await assembleDemoAppContext(
            spec.scenario,
            themeModeOverride: mode,
          );
          try {
            await tester.pumpWidget(
              StudyAssistantApp(
                assignmentStore: demo.assignmentStore,
                notificationService: demo.notificationService,
                campusStore: demo.campusStore,
                updateController: demo.updateController,
                clock: () => demo.scenario.clockNow,
                permissionSettingsService: demo.permissionSettingsService,
                backupService: demo.backupService,
                updateService: demo.updateService,
                externalLinkService: demo.externalLinkService,
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));

            final initialRoute =
                spec.scenario == DemoScenario.loggedOutOnboarding
                ? '/login'
                : '/assignments';
            if (spec.route != initialRoute) {
              final router = GoRouter.of(tester.element(find.byType(AppShell)));
              router.go(spec.route);
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 350));
              await tester.pump(const Duration(milliseconds: 150));
            } else {
              await tester.pump(const Duration(milliseconds: 200));
            }

            expect(tester.takeException(), isNull);
            expect(find.byType(spec.expectedScreen), findsOneWidget);

            await expectLater(
              find.byType(StudyAssistantApp),
              matchesGoldenFile('pages/${spec.fileStem}_$suffix.png'),
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump();
            demo.dispose();
          }
        });
      }
    }
  });
}
