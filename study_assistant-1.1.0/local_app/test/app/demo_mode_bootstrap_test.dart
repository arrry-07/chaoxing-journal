import 'package:campus_client/campus_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/demo/demo_data_catalog.dart';
import 'package:study_assistant_mobile/src/demo/demo_fakes.dart';
import 'package:study_assistant_mobile/src/features/assignment_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/help_feedback_screen.dart';
import 'package:study_assistant_mobile/src/features/personal_work_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/reminder_status_screen.dart';
import 'package:study_assistant_mobile/src/services/app_log_recorder.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';
import 'package:study_assistant_mobile/src/services/feedback_submission_service.dart';
import 'package:study_assistant_mobile/src/services/permission_settings_service.dart';

class _RecordingDemoExternalLinkService extends DemoExternalLinkService {
  final List<String> openedUrls = <String>[];
  final List<String> openedBrowserUrls = <String>[];
  final List<String> openedAssignmentUrls = <String>[];

  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return false;
  }

  @override
  Future<bool> openBrowser(String url) async {
    openedBrowserUrls.add(url);
    return false;
  }

  @override
  Future<AssignmentLaunchTarget> openAssignment(String url) async {
    openedAssignmentUrls.add(url);
    return AssignmentLaunchTarget.unavailable;
  }
}

class _RecordingDemoPermissionSettingsService
    extends DemoPermissionSettingsService {
  _RecordingDemoPermissionSettingsService();

  int openNotificationSettingsCalls = 0;

  @override
  Future<SettingsOpenResult> openNotificationSettingsResult() async {
    openNotificationSettingsCalls++;
    return SettingsOpenResult.unavailable;
  }
}

class _RecordingDemoFeedbackSubmissionService
    extends DemoFeedbackSubmissionService {
  int submitCalls = 0;

  @override
  Future<FeedbackSubmissionResult> submit(
    FeedbackDraft draft, {
    CancelToken? cancelToken,
  }) async {
    submitCalls++;
    return super.submit(draft, cancelToken: cancelToken);
  }
}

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

        expect(demo.controllers.session.isAuthenticated, isTrue);
        expect(demo.controllers.home.assignments, isNotEmpty);
        expect(demo.controllers.sync.syncReport.phase, SyncPhase.success);
        expect(demo.controllers.sync.syncReport.issues, isEmpty);
        expect(
          demo.controllers.home.findAssignment(
            DemoDataCatalog.primaryAssignmentId,
          ),
          isNotNull,
        );
        expect(demo.campusController.isBound, isTrue);
        expect(
          demo.campusController.nextClass(DemoDataCatalog.fixedNow)?.$1.title,
          '操作系统原理',
        );

        await tester.pumpWidget(
          StudyAssistantApp(
            scope: demo.scope,
            notificationService: demo.notificationService,
            campusController: demo.campusController,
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

        expect(demo.controllers.session.isAuthenticated, isFalse);

        await tester.pumpWidget(
          StudyAssistantApp(
            scope: demo.scope,
            notificationService: demo.notificationService,
            campusController: demo.campusController,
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

        expect(demo.controllers.cloudSync.cloudSyncState.isConfigured, isTrue);
        expect(demo.controllers.cloudSync.cloudSyncState.enabled, isTrue);
        expect(
          demo.controllers.cloudSync.cloudSyncState.hasRecoveryCode,
          isTrue,
        );
        expect(
          demo.controllers.cloudSync.cloudSyncState.hasStorageError,
          isFalse,
        );
      },
    );

    testWidgets(
      'demo routes inject fakes into ReminderStatusScreen, HelpFeedbackScreen, PersonalWorkScreen, AssignmentDetailScreen, AssignmentListScreen, and ProfileScreen',
      (tester) async {
        final demo = await assembleDemoAppContext(
          DemoScenario.fullMixedTimeline,
          themeModeOverride: JournalThemeMode.light,
        );
        addTearDown(demo.dispose);

        final primary = demo.controllers.home.findAssignment(
          DemoDataCatalog.primaryAssignmentId,
        )!;
        final validWorkUrl =
            'https://mooc1.chaoxing.com/mooc2/work/view'
            '?courseId=${primary.courseId}&classId=${primary.clazzId}'
            '&workId=${primary.workId}';
        final updatedPrimary = primary.copyWith(submitUrl: validWorkUrl);
        expect(AssignmentWebLink.validatedUrl(updatedPrimary), validWorkUrl);
        await demo.controllers.syncController.courseworkRepository.mergeAndSave(
          [updatedPrimary],
        );
        await demo.controllers.restoreSession();
        await demo.controllers.notebook.savePersonal(
          (w) => w.withWork(
            DemoDataCatalog.primaryAssignmentId,
            const PersonalWork(
              links: [PersonalLink('实验指导书', 'https://example.com/lab')],
            ),
          ),
          demo.controllers.session.accountEpoch,
        );

        final spyLinks = _RecordingDemoExternalLinkService();
        final spyPerms = _RecordingDemoPermissionSettingsService();
        final spyFeedback = _RecordingDemoFeedbackSubmissionService();
        addTearDown(spyFeedback.dispose);
        var diagnosticsLoads = 0;

        await tester.pumpWidget(
          StudyAssistantApp(
            scope: demo.scope,
            notificationService: demo.notificationService,
            campusController: demo.campusController,
            updateController: demo.updateController,
            clock: () => demo.scenario.clockNow,
            permissionSettingsService: spyPerms,
            backupService: demo.backupService,
            updateService: demo.updateService,
            externalLinkService: spyLinks,
            feedbackSubmissionService: spyFeedback,
            feedbackDiagnosticsLoader: () async {
              diagnosticsLoads++;
              return const AppLogBundle();
            },
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        // 1. AssignmentListScreen receives injected ExternalLinkService fake.
        final listWidget = tester.widget<AssignmentListScreen>(
          find.byType(AssignmentListScreen),
        );
        expect(listWidget.externalLinkService, same(spyLinks));
        await tester.longPress(find.text('红黑树插入与删除实验报告'));
        await tester.pump(const Duration(milliseconds: 250));
        final openInAppFinder = find.text('去学习通打开');
        if (openInAppFinder.evaluate().isNotEmpty) {
          await tester.tap(openInAppFinder);
          await tester.pump(const Duration(milliseconds: 250));
          expect(spyLinks.openedAssignmentUrls, contains(validWorkUrl));
        } else {
          // Close context menu if label differs, and trigger via State.
          await tester.tapAt(const Offset(4, 4));
          await tester.pump(const Duration(milliseconds: 200));
          final dynamic listState = tester.state(
            find.byType(AssignmentListScreen),
          );
          await listState.openAssignment(DemoDataCatalog.primaryAssignmentId);
          await tester.pump(const Duration(milliseconds: 200));
          expect(spyLinks.openedAssignmentUrls, contains(validWorkUrl));
        }

        final router = GoRouter.of(tester.element(find.byType(AppShell)));

        // 2. AssignmentDetailScreen uses injected ExternalLinkService fake.
        router.go(
          '/assignments/${Uri.encodeComponent(DemoDataCatalog.primaryAssignmentId)}',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final detailWidget = tester.widget<AssignmentDetailScreen>(
          find.byType(AssignmentDetailScreen),
        );
        expect(detailWidget.externalLinkService, same(spyLinks));
        final webBtn = find.byKey(const ValueKey('assignment-detail-open-web'));
        await tester.ensureVisible(webBtn);
        await tester.tap(webBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(spyLinks.openedBrowserUrls, contains(validWorkUrl));

        // 3. PersonalWorkScreen uses injected ExternalLinkService fake.
        router.go(
          '/personal/${Uri.encodeComponent(DemoDataCatalog.primaryAssignmentId)}',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final personalWidget = tester.widget<PersonalWorkScreen>(
          find.byType(PersonalWorkScreen),
        );
        expect(personalWidget.externalLinkService, same(spyLinks));
        final labLinkFinder = find.text('实验指导书');
        await tester.ensureVisible(labLinkFinder);
        await tester.tap(labLinkFinder);
        await tester.pump(const Duration(milliseconds: 200));
        expect(spyLinks.openedBrowserUrls, contains('https://example.com/lab'));

        // 4. ReminderStatusScreen uses injected PermissionSettingsService fake.
        router.go(
          '/reminder-status/assignment/${Uri.encodeComponent(DemoDataCatalog.primaryAssignmentId)}',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final statusWidget = tester.widget<ReminderStatusScreen>(
          find.byType(ReminderStatusScreen),
        );
        expect(statusWidget.permissionSettingsService, same(spyPerms));
        final settingsBtn = find.text('系统通知设置');
        if (settingsBtn.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            settingsBtn,
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(settingsBtn);
        await tester.tap(settingsBtn);
        await tester.pump(const Duration(milliseconds: 200));
        expect(spyPerms.openNotificationSettingsCalls, 1);

        // 5. HelpFeedbackScreen -> FeedbackScreen uses injected fakes & never reads disk logs.
        router.go('/help');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final helpWidget = tester.widget<HelpFeedbackScreen>(
          find.byType(HelpFeedbackScreen),
        );
        expect(helpWidget.links, same(spyLinks));
        expect(helpWidget.submissionService, same(spyFeedback));
        expect(helpWidget.diagnosticsLoader, isNotNull);
        final feedbackBtn = find.text('意见反馈');
        if (feedbackBtn.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            feedbackBtn,
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(feedbackBtn);
        await tester.tap(feedbackBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final feedbackWidget = tester.widget<FeedbackScreen>(
          find.byType(FeedbackScreen),
        );
        expect(feedbackWidget.links, same(spyLinks));
        expect(feedbackWidget.submissionService, same(spyFeedback));
        expect(diagnosticsLoads, 1);
        expect(spyFeedback.isConfigured, isFalse);
        expect(
          await demo.feedbackSubmissionService.submit(
            FeedbackDraft.create(
              FeedbackContent(
                category: FeedbackCategory.bug,
                problem: '演示反馈不会真实外发',
                steps: '演示模式点击测试',
                platform: 'android',
                osVersion: '15',
              ),
              now: DemoDataCatalog.fixedNow,
            ),
          ),
          FeedbackSubmissionResult.unavailable,
        );
        expect((await demo.feedbackDiagnosticsLoader()).text, isEmpty);

        // 6. Confirm ProfileScreen continues receiving injected ExternalLinkService fake.
        router.go('/profile');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        final profileWidget = tester.widget<ProfileScreen>(
          find.byType(ProfileScreen),
        );
        expect(profileWidget.externalLinkService, same(spyLinks));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
