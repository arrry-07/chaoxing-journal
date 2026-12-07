import 'package:campus_client/campus_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/demo/demo_data_catalog.dart';
import 'package:study_assistant_mobile/src/demo/demo_fakes.dart';
import 'package:study_assistant_mobile/src/services/permission_settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DemoDataCatalog & DEMO_MODE isolation', () {
    test('BuildEnvConfig.demoMode defaults to false', () {
      expect(BuildEnvConfig.demoMode, isFalse);
    });

    test('fixedNow matches 2026-10-15T14:30:00+08:00', () {
      final beijing = BeijingTime.wallClock(DemoDataCatalog.fixedNow);
      expect(beijing.year, 2026);
      expect(beijing.month, 10);
      expect(beijing.day, 15);
      expect(beijing.hour, 14);
      expect(beijing.minute, 30);
    });

    test(
      'all five demo scenarios build valid deterministic payloads',
      () async {
        for (final scenario in DemoScenario.values) {
          final data = await DemoDataCatalog.buildScenario(scenario);
          expect(data.clockNow, DemoDataCatalog.fixedNow);
          final prefs = data.buildInitialPrefs();
          expect(prefs['auto_sync_interval_minutes'], 0);
          if (scenario == DemoScenario.loggedOutOnboarding) {
            expect(data.authenticated, isFalse);
            expect(data.account, isNull);
          } else {
            expect(data.authenticated, isTrue);
            expect(data.account, DemoDataCatalog.demoAccount);
            expect(data.assignments, isNotEmpty);
          }
          if (scenario == DemoScenario.partialSyncWithIssue) {
            expect(data.syncReport?.phase, SyncPhase.partial);
            expect(data.syncReport?.issues, isNotEmpty);
          }
          if (scenario == DemoScenario.cloudSyncEnabledWithRecovery) {
            expect(data.cloudSyncEnabled, isTrue);
            expect(data.cloudSyncMasterKey?.length, 32);
            expect(data.cloudSyncMetadata?.enabled, isTrue);
            expect(data.cloudSyncMetadata?.vaultId, hasLength(64));
          }
        }
      },
    );

    test(
      'demo fakes reject network and stay free of native channel calls',
      () async {
        final campusHttp = DemoCampusHttp(
          clock: () => DemoDataCatalog.fixedNow,
        );
        await expectLater(
          () => campusHttp.request(Uri.https(CampusHttp.authHost, '/')),
          throwsA(
            isA<CampusRequestException>().having(
              (e) => e.code,
              'code',
              CampusRequestFailure.network,
            ),
          ),
        );
        final updates = DemoAppUpdateController();
        addTearDown(updates.dispose);
        expect(await updates.checkOnStartup(), isFalse);

        const perms = DemoPermissionSettingsService();
        expect(await perms.isNotificationListenerEnabled(), isFalse);
        expect(
          await perms.openNotificationSettingsResult(),
          SettingsOpenResult.unavailable,
        );
      },
    );

    testWidgets(
      'assembleDemoAppContext mounts fullMixedTimeline offline without exceptions',
      (tester) async {
        final demo = await assembleDemoAppContext(
          DemoScenario.fullMixedTimeline,
          themeModeOverride: JournalThemeMode.light,
        );
        addTearDown(demo.dispose);

        expect(demo.assignmentStore.isAuthenticated, isTrue);
        expect(demo.assignmentStore.assignments, isNotEmpty);
        expect(demo.assignmentStore.syncReport.phase, SyncPhase.success);
        expect(demo.assignmentStore.syncReport.issues, isEmpty);
        expect(
          demo.assignmentStore.findAssignment(
            DemoDataCatalog.primaryAssignmentId,
          ),
          isNotNull,
        );
        expect(demo.campusStore.isBound, isTrue);
        expect(
          demo.campusStore.nextClass(DemoDataCatalog.fixedNow)?.$1.title,
          '操作系统原理',
        );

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
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text('课业手记'), findsOneWidget);
        expect(find.text('红黑树插入与删除实验报告'), findsOneWidget);
      },
    );

    testWidgets(
      'assembleDemoAppContext mounts loggedOutOnboarding on LoginScreen',
      (tester) async {
        final demo = await assembleDemoAppContext(
          DemoScenario.loggedOutOnboarding,
          themeModeOverride: JournalThemeMode.light,
        );
        addTearDown(demo.dispose);

        expect(demo.assignmentStore.isAuthenticated, isFalse);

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
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text('学习通登录'), findsOneWidget);
      },
    );

    testWidgets(
      'cloudSyncEnabledWithRecovery activates valid recovery key and metadata',
      (tester) async {
        final demo = await assembleDemoAppContext(
          DemoScenario.cloudSyncEnabledWithRecovery,
          themeModeOverride: JournalThemeMode.light,
        );
        addTearDown(demo.dispose);

        expect(demo.assignmentStore.cloudSyncState.isConfigured, isTrue);
        expect(demo.assignmentStore.cloudSyncState.enabled, isTrue);
        expect(demo.assignmentStore.cloudSyncState.hasRecoveryCode, isTrue);
        expect(demo.assignmentStore.cloudSyncState.hasStorageError, isFalse);
      },
    );
  });
}
