import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Flutter's notification plugin uses this zone clock to validate schedules.
// ignore: depend_on_referenced_packages
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/fakes/fake_background_reminder_gateway.dart';
import '../support/fakes/fake_notification_service.dart';
import '../support/test_assembler.dart';

void main() {
  test(
    'background engine mirrors settings without reconciling schedules',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([[]]),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      expect(gateway.reconcileSettings, isNotEmpty);
      expect(gateway.reconcileSettings.last, isFalse);
    },
  );

  test('notification signal outside the window reports skip reason', () async {
    await TestStorageSeeder.seedThroughRepositories(
      backgroundCheck: const BackgroundCheckSettings(
        enabled: false,
        intervalMinutes: 240,
        notificationListenerEnabled: true,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: true,
      ),
    );
    final gateway = _FakeGateway();
    final client = _ClientQueue([[]]);
    final store = _store(
      gateway: gateway,
      client: client,
      clock: () => DateTime(2026, 11, 17, 0, 30),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    final result = await store.runBackgroundAutomaticCheck(
      BackgroundSyncTrigger.notificationSignal,
    );

    expect(result.success, false);
    expect(result.skipped, true);
    expect(result.skipReason, BackgroundCheckResult.outsideWindowSkipReason);
    expect(result.nextTargetAt, DateTime(2026, 11, 17, 8));
    expect(client.calls, 0);
  });

  test(
    'notification signal cannot read remotely before native authorization',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        backgroundCheck: const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: true,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
      final gateway = _FakeGateway()
        ..remoteAuthorization = NotificationRemoteAuthorization.outsideWindow;
      final client = _ClientQueue([[]]);
      final store = _store(
        gateway: gateway,
        client: client,
        clock: () => DateTime(2026, 11, 18, 10),
        remoteStart: const NotificationRemoteStartContext(
          accountHash: 'unused',
          sessionEpoch: 1,
          claimToken: 'claim',
          workerId: 'work',
        ),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final result = await store.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.notificationSignal,
      );

      expect(gateway.authorizations, 1);
      expect(client.calls, 0);
      expect(result.skipped, isTrue);
      expect(result.skipReason, BackgroundCheckResult.outsideWindowSkipReason);
      expect(result.remoteReadInvoked, isFalse);
    },
  );

  test('granted remote authorization is visible in the sync result', () async {
    await TestStorageSeeder.seedThroughRepositories(
      backgroundCheck: const BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: 240,
        notificationListenerEnabled: true,
        newAssignmentReminderEnabled: true,
        migratedFromLegacy: true,
      ),
    );
    final gateway = _FakeGateway()
      ..remoteAuthorization = NotificationRemoteAuthorization.granted;
    final client = _ClientQueue([[]]);
    final store = _store(
      gateway: gateway,
      client: client,
      clock: () => DateTime(2026, 11, 18, 10),
      remoteStart: const NotificationRemoteStartContext(
        accountHash: 'unused',
        sessionEpoch: 1,
        claimToken: 'claim',
        workerId: 'work',
      ),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    final result = await store.runBackgroundAutomaticCheck(
      BackgroundSyncTrigger.notificationSignal,
    );

    expect(gateway.authorizations, 1);
    expect(client.calls, 1);
    expect(result.remoteReadInvoked, isTrue);
  });

  test(
    'lease wait crossing midnight preserves outside-window reason',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        backgroundCheck: const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: true,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
      var now = DateTime(2026, 11, 17, 23, 59);
      final gateway = _FakeGateway()
        ..onAcquire = () {
          now = DateTime(2026, 11, 18, 0, 1);
        };
      final client = _ClientQueue([[]]);
      final store = _store(gateway: gateway, client: client, clock: () => now);
      addTearDown(store.dispose);
      await store.restoreSession();

      final result = await store.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.notificationSignal,
      );

      expect(result.skipReason, BackgroundCheckResult.outsideWindowSkipReason);
      expect(result.success, false);
      expect(result.skipped, true);
      expect(client.calls, 0);
    },
  );

  test(
    'store baselines new sources silently and retains formal new reminders',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway()
        ..baseline = true
        ..baselinedSources = {'courseWork'};
      final deadline = _fixedNow.add(const Duration(days: 2));
      final task = _assignment('task', deadline).copyWith(
        id: 'cx:activity:1:2:task',
        source: AssignmentSource.classroomActivity,
        activityType: 35,
      );
      final quiz = _assignment('quiz', deadline).copyWith(
        id: 'cx:activity:1:2:quiz',
        source: AssignmentSource.classroomActivity,
        activityType: 42,
      );
      final nextTask = task.copyWith(id: 'cx:activity:1:2:next-task');
      final client = _ClientQueue(
        [
          [_assignment('formal-new', deadline), task, quiz],
          [_assignment('formal-new', deadline), task, nextTask, quiz],
        ],
        sourceResultsBySync: const [
          [
            SyncSourceResult(
              source: 'courseWork',
              phase: SyncSourcePhase.success,
            ),
            SyncSourceResult(
              source: 'classroomActivity:35',
              phase: SyncSourcePhase.success,
            ),
            SyncSourceResult(
              source: 'classroomActivity:42',
              phase: SyncSourcePhase.partial,
            ),
          ],
          [
            SyncSourceResult(
              source: 'classroomActivity:35',
              phase: SyncSourcePhase.partial,
            ),
            SyncSourceResult(
              source: 'classroomActivity:42',
              phase: SyncSourcePhase.success,
            ),
          ],
        ],
      );
      final store = _store(gateway: gateway, client: client);
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      expect(gateway.plans.last.newEvents.map((e) => e.assignmentId), [
        'cx:work:1:2:formal-new',
      ]);
      expect(gateway.baselinedSources, {'courseWork', 'classroomActivity:35'});
      expect(
        gateway.plans.last.deadlineEvents.map((e) => e.assignmentId),
        contains(task.id),
      );
      await store.sync.syncAssignments();
      expect(gateway.plans.last.newEvents.map((e) => e.assignmentId), [
        nextTask.id,
      ]);
      expect(gateway.baselinedSources, {
        'courseWork',
        'classroomActivity:35',
        'classroomActivity:42',
      });
    },
  );

  test(
    'local reminder rebuild cannot establish stale successful source baseline',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final client = _ClientQueue([[]])
        ..sourceResults = const [
          SyncSourceResult(
            source: 'classroomActivity:35',
            phase: SyncSourcePhase.success,
          ),
        ];
      final store = _store(gateway: gateway, client: client);
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.refreshAssignments();
      expect(gateway.plans, isNotEmpty);
      expect(gateway.baselinedSources, isEmpty);
    },
  );

  test(
    'complete sync builds a silent baseline then emits one new event',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final client = _ClientQueue([
        [_assignment('old', _fixedNow.add(const Duration(days: 2)))],
        [
          _assignment('old', _fixedNow.add(const Duration(days: 2))),
          _assignment('new', null),
        ],
        [
          _assignment('old', _fixedNow.add(const Duration(days: 2))),
          _assignment('new', null),
        ],
      ]);
      final store = _store(gateway: gateway, client: client);
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();
      expect(gateway.plans.last.baselineCompleted, isTrue);
      expect(gateway.plans.last.newEvents, isEmpty);

      await store.sync.syncAssignments();
      expect(gateway.plans.last.newEvents, hasLength(1));
      expect(
        gateway.plans.last.newEvents.single.assignmentId,
        'cx:work:1:2:new',
      );

      await store.sync.syncAssignments();
      expect(
        gateway.plans.last.newEvents,
        isEmpty,
        reason: 'known assignments must not be re-alerted',
      );
    },
  );

  test(
    'hiding a pending assignment removes its deadline plan immediately',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final assignment = _assignment(
        'deadline',
        _fixedNow.add(const Duration(days: 2)),
      );
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([
          [assignment],
          [assignment],
        ]),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();
      await store.sync.syncAssignments();
      expect(gateway.plans.last.deadlineEvents, isNotEmpty);

      await store.home.hideAssignment(assignment.id);
      expect(gateway.plans.last.deadlineEvents, isEmpty);
      expect(gateway.plans.last.newEvents, isEmpty);
    },
  );

  test(
    'stale native session rejects a late group hide without a write',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final assignment = _assignment(
        'stale-hide',
        _fixedNow.add(const Duration(days: 2)),
      );
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([
          [assignment],
        ]),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      gateway.sessionCurrent = false;

      final saved = await store.home.setAssignmentsHidden([
        assignment.id,
      ], true);

      expect(saved, isFalse);
      expect(store.home.hiddenAssignments, isEmpty);
      expect(
        store.home.assignments.map((item) => item.id),
        contains(assignment.id),
      );
    },
  );

  for (final fullSuccess in [true, false]) {
    test(
      fullSuccess
          ? 'waitedSuccessReleasesSyncLease'
          : 'waitedFailureReleasesSyncLease',
      () async {
        TestStorageSeeder.empty();
        final gateway = _FakeGateway()..waitedResult = fullSuccess;
        final client = _ClientQueue([<Assignment>[]]);
        final store = _store(gateway: gateway, client: client);
        addTearDown(store.dispose);
        await store.restoreSession();
        await store.syncController.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.foregroundDue,
        );
        expect(client.calls, 0);
        expect(gateway.syncReleases, gateway.syncAcquisitions);
        expect(gateway.syncReleases, hasLength(1));
        await store.syncController.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.foregroundDue,
        );
        expect(gateway.syncReleases, hasLength(2));
        expect(gateway.syncAcquisitions, hasLength(2));
        expect(
          gateway.syncAcquisitions.toSet(),
          hasLength(2),
          reason: '每次同步必须使用唯一的原生 requestId',
        );
      },
    );
  }

  test('foreground lease waiter preserves the completed peer report', () async {
    final now = DateTime(2026, 11, 20, 12, 13);
    final previous = now.subtract(const Duration(days: 2));
    await TestStorageSeeder.seedThroughRepositories(
      syncReport: SyncReport(
        phase: SyncPhase.success,
        attemptedAt: previous,
        lastCurrentSuccessAt: previous,
        lastFullSuccessAt: previous,
        lastDataSuccessAt: previous,
      ),
    );
    final assignment = _assignment('peer', null);
    final writer = _store(
      gateway: _FakeGateway(),
      client: _ClientQueue([
        [assignment],
      ]),
      manageBackgroundSchedule: false,
      clock: () => now,
    );
    final gateway = _FakeGateway()..waitedResult = true;
    final client = _ClientQueue([[]]);
    final reader = _store(gateway: gateway, client: client, clock: () => now);
    addTearDown(reader.dispose);
    addTearDown(writer.dispose);
    await writer.restoreSession();
    await reader.restoreSession();

    final prefs = await SharedPreferences.getInstance();
    Future<SyncReport> persistedReport() async {
      await prefs.reload();
      return SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>,
      );
    }

    late SyncReport committed;
    gateway.onAcquire = () async {
      await writer.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      committed = await persistedReport();
      expect(committed.phase, SyncPhase.success);
      expect(committed.attemptedAt, now);
    };
    await reader.sync.runDueAutoSync(now: now);

    expect(client.calls, 0);
    expect(reader.home.findAssignment(assignment.id), isNotNull);
    final afterWait = await persistedReport();
    expect(
      afterWait.phase,
      committed.phase,
      reason: afterWait.issues.map((issue) => issue.message).join(', '),
    );
    expect(
      reader.sync.syncReport.phase,
      committed.phase,
      reason: reader.sync.syncReport.issues
          .map((issue) => issue.message)
          .join(', '),
    );
    expect(reader.sync.syncReport.toJson(), committed.toJson());
    expect(afterWait.toJson(), committed.toJson());
  });

  test(
    'foreground lease waiter ignores a journal switched to another account',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway()..waitedResult = true;
      final client = _ClientQueue([[]]);
      final reader = _store(gateway: gateway, client: client);
      addTearDown(reader.dispose);
      await reader.restoreSession();

      final beforeWait = reader.sync.syncReport.toJson();
      final otherRepository = LocalAssignmentRepository();
      final otherAssignment = _assignment('other-account', null);
      final prefs = await SharedPreferences.getInstance();
      const otherReport = '{"phase":"success","succeededCourses":7}';
      gateway.onAcquire = () async {
        await otherRepository.activateAccount('other-student');
        await otherRepository.mergeAndSave([otherAssignment]);
        await prefs.setString('sync_report_v1', otherReport);
      };

      await reader.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.foregroundDue,
      );

      expect(client.calls, 0);
      expect(reader.home.findAssignment(otherAssignment.id), isNull);
      expect(reader.sync.syncReport.toJson(), beforeWait);
      await prefs.reload();
      expect(prefs.getString('sync_report_v1'), otherReport);
      expect(gateway.syncReleases, gateway.syncAcquisitions);
      expect(gateway.syncReleases, hasLength(1));
    },
  );

  for (final (description, validStaleReport, corruptReport) in [
    ('missing', false, null),
    ('corrupt JSON', false, '{broken-json'),
    ('wrong preference type', false, 42),
    ('older than the journal', true, null),
  ]) {
    test(
      'foreground lease waiter recovers a peer report that is $description',
      () async {
        TestStorageSeeder.empty();
        final gateway = _FakeGateway()..waitedResult = true;
        final client = _ClientQueue([[]]);
        final repository = LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
          clock: () => _fixedNow,
        );
        final reader = _store(
          gateway: gateway,
          client: client,
          repository: repository,
        );
        addTearDown(reader.dispose);
        await reader.restoreSession();

        final assignment = _assignment('peer-journal', null);
        final prefs = await SharedPreferences.getInstance();
        final previous = _fixedNow.subtract(const Duration(days: 1));
        gateway.onAcquire = () async {
          await repository.mergeAndSave([assignment]);
          if (validStaleReport) {
            await prefs.setString(
              'sync_report_v1',
              jsonEncode(
                SyncReport(
                  phase: SyncPhase.success,
                  attemptedAt: previous,
                  lastDataSuccessAt: previous,
                  lastFullSuccessAt: previous,
                  succeededCourses: 3,
                ).toJson(),
              ),
            );
          } else if (corruptReport is String) {
            await prefs.setString('sync_report_v1', corruptReport);
          } else if (corruptReport is int) {
            await prefs.setInt('sync_report_v1', corruptReport);
          }
        };

        await reader.syncController.syncAssignmentsForTrigger(
          BackgroundSyncTrigger.foregroundDue,
        );

        final durable = await repository.lastSyncAt();
        expect(durable, isNotNull);
        expect(client.calls, 0);
        expect(reader.home.findAssignment(assignment.id), isNotNull);
        final report = reader.sync.syncReport;
        expect(report.phase, SyncPhase.partial);
        expect(report.lastDataSuccessAt, durable);
        expect(report.lastFullSuccessAt, durable);
        expect(
          report.issues,
          contains(
            isA<SyncIssue>()
                .having((issue) => issue.kind, 'kind', SyncIssueKind.storage)
                .having((issue) => issue.stage, 'stage', 'persistence'),
          ),
        );
        if (validStaleReport) {
          expect(report.attemptedAt, previous);
          expect(report.succeededCourses, 3);
        }
        await prefs.reload();
        expect(jsonDecode(prefs.getString('sync_report_v1')!), report.toJson());
        expect(gateway.syncReleases, gateway.syncAcquisitions);
        expect(gateway.syncReleases, hasLength(1));
      },
    );
  }

  test(
    'manual refresh keeps its own read after waiting for another engine',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway()..waitedResult = true;
      final client = _ClientQueue([<Assignment>[]]);
      final store = _store(gateway: gateway, client: client);
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();

      expect(client.calls, 1);
      expect(gateway.syncReleases, gateway.syncAcquisitions);
    },
  );

  test('reloadFailureStillReleasesLease', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway()..waitedResult = true;
    final repository = _FailingReloadRepository(gateway);
    final store = _store(
      gateway: gateway,
      client: _ClientQueue([[]]),
      repository: repository,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    repository.failReload = true;
    await store.syncController.syncAssignmentsForTrigger(
      BackgroundSyncTrigger.foregroundDue,
    );
    expect(store.session.error, contains('synthetic reload failure'));
    expect(gateway.syncReleases, gateway.syncAcquisitions);
  });

  test('unacquiredSyncLeaseIsNotReleased', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway()..syncAcquired = false;
    final store = _store(gateway: gateway, client: _ClientQueue([[]]));
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.sync.syncAssignments();
    expect(gateway.syncReleases, isEmpty);
  });

  test('nativeSettingsFailureDoesNotReportAppliedOrApplyPlan', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final store = _store(gateway: gateway, client: _ClientQueue([[]]));
    addTearDown(store.dispose);
    await store.restoreSession();
    gateway.plans.clear();
    gateway.failSettings = true;
    expect(await store.reminders.saveBackgroundCheckEnabled(false), isFalse);
    expect(store.session.error, contains('已保存'));
    await store.reminders.saveReminderRule([60]);
    expect(gateway.plans, isEmpty);
    expect(store.reminders.backgroundWarning, contains('未确认'));
    gateway.failSettings = false;
    await store.refreshAssignments();
    expect(gateway.plans, isNotEmpty);
  });

  test('daytimeScheduleFailureIsVisible', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final store = _store(gateway: gateway, client: _ClientQueue([[]]));
    addTearDown(store.dispose);
    await store.restoreSession();
    gateway.failDaytime = true;
    expect(await store.reminders.saveBackgroundCheckEnabled(false), isFalse);
    expect(store.reminders.backgroundWarning, contains('未确认'));
  });

  test('nativePrivacyFailureKeepsCleanupPending', () async {
    await TestStorageSeeder.seedThroughRepositories(
      showNotificationDetails: true,
    );
    final gateway = _FakeGateway();
    final store = _store(gateway: gateway, client: _ClientQueue([[]]));
    addTearDown(store.dispose);
    await store.restoreSession();
    gateway.failPrivacy = true;
    await store.reminders.saveNotificationDetails(false);
    final prefs = await SharedPreferences.getInstance();
    expect(store.reminders.notificationPrivacyPending, isTrue);
    expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
    expect(store.reminders.notificationDetails, isTrue);
    gateway.failPrivacy = false;
    await store.reminders.saveNotificationDetails(false);
    expect(store.reminders.notificationPrivacyPending, isFalse);
  });

  for (final requested in [false, true]) {
    test(
      'privacy switch to $requested reports a native identity check rejection',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          showNotificationDetails: !requested,
          notificationPrivacyVerifiedHidden: requested,
        );
        final gateway = _FakeGateway();
        var campusCleanups = 0;
        final store = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          cancelCampusDetails: () async {
            campusCleanups++;
          },
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        gateway.sessionCurrent = false;

        await store.reminders.saveNotificationDetails(requested);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('notification_details_v1'), !requested);
        expect(store.reminders.notificationDetails, !requested);
        expect(store.reminders.error, isNotNull);
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          requested ? isTrue : isNull,
        );
        expect(campusCleanups, 0);
        expect(gateway.cancelDeliveryCalls, 0);
      },
    );
  }

  test(
    'privacy save reports a rejected session check after writing hidden',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      gateway.onSessionCheck = () =>
          prefs.getBool('notification_details_v1') == true;

      await store.reminders.saveNotificationDetails(false);

      expect(prefs.getBool('notification_details_v1'), isFalse);
      expect(store.reminders.notificationDetails, isFalse);
      expect(store.reminders.error, isNotNull);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
    },
  );

  test(
    'unavailable native bridge leaves authenticated privacy cleanup pending',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: false,
      );
      final gateway = _FakeGateway()..available = false;
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();

      final prefs = await SharedPreferences.getInstance();
      expect(store.session.isAuthenticated, isTrue);
      expect(store.reminders.notificationPrivacyPending, isTrue);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(gateway.cancelDeliveryCalls, 0);
    },
  );

  for (final nextAccount in ['student', 'student-b']) {
    test(
      'old cleanup does not cancel or verify after restoring $nextAccount',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          showNotificationDetails: true,
        );
        final gateway = _FakeGateway();
        final memory = _MemorySessionStore();
        final campusStarted = Completer<void>();
        final finishCampus = Completer<void>();
        final store = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          session: memory,
          cancelCampusDetails: () async {
            campusStarted.complete();
            await finishCampus.future;
          },
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('notification_details_v1', false);
        final cleaning = store.reminderController.restorePrivacyStage();
        await campusStarted.future;
        await prefs.setBool('notification_details_v1', true);
        await prefs.remove('notification_privacy_cleanup_pending_v1');
        gateway.restoredEpoch++;
        memory.account = nextAccount;
        await store.restoreSession();
        final cancellations = gateway.cancelDeliveryCalls;
        final campusRevision = store.reminders.campusPrivacyCleanupRevision;
        finishCampus.complete();
        await cleaning;

        expect(gateway.cancelDeliveryCalls, cancellations);
        expect(store.reminders.campusPrivacyCleanupRevision, campusRevision);
        expect(store.reminders.notificationDetails, isTrue);
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          isNull,
        );
      },
    );
  }

  test(
    'clearing old delivery keeps targets added during a native cancellation',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final cancelStarted = Completer<void>();
      final finishCancel = Completer<void>();
      gateway.onCancelDelivery = (hash) async {
        if (hash != 'old-native-hash') return;
        cancelStarted.complete();
        await finishCancel.future;
      };
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();
      final otherWriter = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(otherWriter.dispose);
      await otherWriter.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notification_details_v1', false);
      await prefs.setStringList('native_account_cleanup_pending_v1', [
        'old-native-hash',
      ]);
      final restoring = store.reminderController.restorePrivacyStage();
      await cancelStarted.future;
      await otherWriter.reminderController.recordFailedNativeLogoutCleanup(
        'new-native-hash',
      );
      finishCancel.complete();
      await restoring;

      expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
        'new-native-hash',
      ]);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(store.reminders.notificationPrivacyPending, isTrue);
    },
  );

  test(
    'an old cleanup target matching the new active account stays pending',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final memory = _MemorySessionStore();
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([[]]),
        session: memory,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final active = store.session.accountHash!;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notification_details_v1', false);
      await prefs.setStringList('native_account_cleanup_pending_v1', [active]);

      await store.reminderController.restorePrivacyStage();

      expect(gateway.clearedAccounts, isNot(contains(active)));
      expect(gateway.cancelDeliveryCalls, 1);
      expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
        active,
      ]);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(store.reminders.notificationPrivacyPending, isTrue);

      memory.account = 'student-b';
      await store.restoreSession();
      expect(gateway.clearedAccounts, contains(active));
      expect(prefs.getStringList('native_account_cleanup_pending_v1'), isNull);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isTrue);
      expect(store.reminders.notificationPrivacyPending, isFalse);
    },
  );

  for (final rejectReceipt in [false, true]) {
    test(
      'old targets stay pending when ${rejectReceipt ? 'the list write' : 'the second target'} fails',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          showNotificationDetails: true,
        );
        final gateway = _FakeGateway();
        final store = _store(gateway: gateway, client: _ClientQueue([[]]));
        addTearDown(store.dispose);
        await store.restoreSession();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('notification_details_v1', false);
        await prefs.setStringList('native_account_cleanup_pending_v1', [
          'first-old-account',
          'second-old-account',
        ]);
        if (rejectReceipt) {
          SharedPreferencesStorePlatform
              .instance = _RejectNativeCleanupTargetRemoval({
            for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
          });
        } else {
          gateway.onCancelDelivery = (hash) async {
            if (hash == 'second-old-account') {
              throw StateError('second target failed');
            }
          };
        }
        await store.reminderController.restorePrivacyStage();

        expect(gateway.clearedAccounts, [
          'first-old-account',
          'second-old-account',
        ]);
        expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
          if (rejectReceipt) 'first-old-account',
          'second-old-account',
        ]);
        expect(
          prefs.getBool('notification_privacy_cleanup_pending_v1'),
          isTrue,
        );
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          isNull,
        );
        expect(store.reminders.notificationPrivacyPending, isTrue);
      },
    );
  }

  test(
    'a same-hash old target leaves the current detailed delivery alone',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();
      final active = store.session.accountHash!;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('native_account_cleanup_pending_v1', [active]);

      await store.reminderController.restorePrivacyStage();

      expect(gateway.clearedAccounts, isEmpty);
      expect(gateway.cancelDeliveryCalls, 0);
      expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
        active,
      ]);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(store.reminders.notificationPrivacyPending, isTrue);
    },
  );

  test(
    'a stale native reply cannot verify or clear the new session pending marker',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notification_details_v1', false);
      final nativeStarted = Completer<void>();
      final nativeReply = Completer<void>();
      gateway.onCancelDelivery = (_) async {
        nativeStarted.complete();
        await nativeReply.future;
      };
      final cleanup = store.reminderController.restorePrivacyStage();
      await nativeStarted.future;

      gateway.restoredEpoch++;
      await prefs.setBool('notification_details_v1', true);
      await prefs.remove('notification_privacy_cleanup_pending_v1');
      await store.restoreSession();
      await prefs.setBool('notification_privacy_cleanup_pending_v1', true);
      nativeReply.complete();
      await cleanup;

      expect(gateway.cancelDeliveryCalls, 1);
      expect(store.reminders.notificationDetails, isTrue);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
    },
  );

  test(
    'missing details triggers one full authenticated cleanup across three cold starts',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final prefs = await SharedPreferences.getInstance();
      var campusCleanups = 0;
      for (var boot = 0; boot < 3; boot++) {
        final store = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          cancelCampusDetails: () async {
            campusCleanups++;
          },
        );
        try {
          await store.restoreSession();
          expect(store.session.isAuthenticated, isTrue);
          expect(store.reminders.notificationPrivacyPending, isFalse);
          expect(gateway.cancelDeliveryCalls, 1);
          expect(campusCleanups, 1);
          expect(prefs.containsKey('notification_details_v1'), isFalse);
          expect(
            prefs.getBool('notification_privacy_verified_hidden_v1'),
            isTrue,
          );
        } finally {
          store.dispose();
        }
      }
    },
  );

  for (final failure in ['first request', 'until cold start', 'lost reply']) {
    test('logout native cleanup recovers after $failure', () async {
      final details = failure == 'lost reply';
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: details,
      );
      final session = _MemorySessionStore();
      final gateway = _FakeGateway();
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([[]]),
        session: session,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final oldHash = store.session.accountHash!;
      final oldEpoch = store.session.nativeSessionEpoch;
      gateway.initialClearFailures = failure == 'first request' ? 1 : 0;
      gateway.failClear = failure == 'until cold start';
      gateway.loseNextClearReply = failure == 'lost reply';
      gateway.privacyRequests.clear();

      await store.session.logout();

      final prefs = await SharedPreferences.getInstance();
      expect(store.session.isAuthenticated, isFalse);
      expect(session.account, isNull);
      expect(gateway.directClearRequests, [(oldHash, oldEpoch)]);
      expect(gateway.privacyRequests, [(oldHash, null, 0, true)]);
      if (failure == 'until cold start') {
        expect(gateway.activeAccountHash, oldHash);
        expect(gateway.activeEpoch, oldEpoch);
        expect(store.reminders.notificationPrivacyPending, isTrue);
        expect(store.session.error, contains('账号已退出'));
        expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
          oldHash,
        ]);
        store.dispose();
        gateway.failClear = false;
        final restarted = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          session: session,
        );
        addTearDown(restarted.dispose);
        await restarted.restoreSession();
        expect(restarted.reminders.notificationPrivacyPending, isFalse);
        expect(gateway.privacyRequests, [
          (oldHash, null, 0, true),
          (oldHash, null, 0, true),
        ]);
      } else {
        expect(store.reminders.notificationPrivacyPending, isFalse);
      }
      expect(gateway.activeAccountHash, isNull);
      expect(gateway.clearedAccounts, [
        if (failure == 'lost reply') oldHash,
        oldHash,
      ]);
      expect(prefs.getStringList('native_account_cleanup_pending_v1'), isNull);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isNull);
      expect(
        prefs.getBool('notification_privacy_verified_hidden_v1'),
        details ? isNot(true) : isTrue,
      );
    });
  }

  for (final foreground in [true, false]) {
    test(
      'anonymous ${foreground ? 'foreground' : 'background'} ignores targets from the second read',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          showNotificationDetails: false,
        );
        final gateway = _FakeGateway();
        final session = _MemorySessionStore()..account = null;
        final store = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          session: session,
          manageBackgroundSchedule: foreground,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        const targetKey = 'native_account_cleanup_pending_v1';
        const late = 'late-native-account';
        const kept = 'known-native-account';
        const withdrawn = 'withdrawn-native-account';
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(targetKey, [kept, withdrawn]);
        await prefs.setBool('notification_privacy_cleanup_pending_v1', true);
        await prefs.remove('notification_privacy_verified_hidden_v1');
        final original = SharedPreferencesStorePlatform.instance;
        final backend = _ReplaceCleanupTargetsAfterRead(
          await original.getAll(),
          [kept, late],
        );
        SharedPreferencesStorePlatform.instance = backend;
        addTearDown(() => SharedPreferencesStorePlatform.instance = original);
        await gateway.ensureActiveAccount(late);
        final warnings = <String>[];

        await store.reminderController.restorePrivacyStage(
          onPrivacyCleanupWarning: warnings.add,
        );
        await store.reminderController.afterAssignmentsChanged();

        expect(backend.swapped, isTrue);
        expect(gateway.privacyRequests, [(kept, null, 0, true)]);
        expect(gateway.clearedAccounts, [kept]);
        expect(gateway.activeAccountHash, late);
        await prefs.reload();
        expect(prefs.getStringList(targetKey), [late]);
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          isNull,
        );
        expect(store.reminders.notificationPrivacyPending, isTrue);
        if (foreground) expect(warnings, isNotEmpty);

        store.dispose();
        final restarted = _store(
          gateway: gateway,
          client: _ClientQueue([[]]),
          session: session,
        );
        addTearDown(restarted.dispose);
        await restarted.restoreSession();
        expect(gateway.privacyRequests.last, (late, null, 0, true));
        expect(gateway.activeAccountHash, isNull);
        expect(prefs.getStringList(targetKey), isNull);
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          isTrue,
        );
        expect(restarted.reminders.notificationPrivacyPending, isFalse);
      },
    );
  }

  for (final switchToB in [false, true]) {
    test(
      'same-hash adoption leaves pending until ${switchToB ? 'verified B cleans A' : 'A exits again'}',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          showNotificationDetails: false,
        );
        final session = _MemorySessionStore();
        final gateway = _FakeGateway();
        final notifications = FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        );
        final store = _store(
          gateway: gateway,
          client: _LoginClient(),
          session: session,
          notifications: notifications,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        final oldHash = store.session.accountHash!;
        final oldEpoch = store.session.nativeSessionEpoch;
        gateway.failClear = true;
        await store.session.logout();
        expect(gateway.activeAccountHash, oldHash);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
          oldHash,
        ]);
        gateway.failClear = false;

        await store.session.loginChaoxing(
          account: 'student',
          password: 'synthetic',
          agreementAccepted: true,
        );
        expect(
          store.session.isAuthenticated,
          isTrue,
          reason: store.session.error,
        );
        expect(store.session.nativeSessionEpoch, oldEpoch);
        final calls = gateway.privacyRequests.length;
        gateway.plans.clear();
        notifications.rescheduledManualBatches.clear();
        notifications.summaryRescheduleCount = 0;
        await store.reminderController.afterAssignmentsChanged();
        expect(
          gateway.privacyRequests.skip(calls).where((request) => request.$4),
          isEmpty,
        );
        expect(prefs.getStringList('native_account_cleanup_pending_v1'), [
          oldHash,
        ]);
        expect(store.reminders.notificationPrivacyPending, isTrue);
        expect(gateway.plans, isEmpty);
        expect(notifications.summaryRescheduleCount, 0);
        expect(notifications.rescheduledManualBatches, isEmpty);

        if (!switchToB) {
          await store.session.logout();
          expect(gateway.activeAccountHash, isNull);
          expect(
            prefs.getStringList('native_account_cleanup_pending_v1'),
            isNull,
          );
        }
        await store.session.loginChaoxing(
          account: switchToB ? 'student-b' : 'student',
          password: 'synthetic',
          agreementAccepted: true,
        );
        expect(
          store.session.isAuthenticated,
          isTrue,
          reason: store.session.error,
        );
        if (switchToB) {
          expect(
            gateway.privacyRequests,
            contains((
              oldHash,
              store.session.accountHash,
              store.session.nativeSessionEpoch,
              true,
            )),
          );
        }
        expect(
          prefs.getStringList('native_account_cleanup_pending_v1'),
          isNull,
        );
        expect(
          prefs.getBool('notification_privacy_verified_hidden_v1'),
          isTrue,
        );
        expect(store.reminders.notificationPrivacyPending, isFalse);
        await store.reminderController.afterAssignmentsChanged();
        expect(gateway.plans, isNotEmpty);
        expect(notifications.summaryRescheduleCount, greaterThan(0));
        expect(notifications.rescheduledManualBatches, isNotEmpty);
      },
    );
  }

  test(
    'disposing before the old-target reply keeps its pending receipt',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final store = _store(gateway: gateway, client: _ClientQueue([[]]));
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      const old = 'synthetic-retired-account';
      await prefs.setBool('notification_details_v1', false);
      await prefs.setStringList('native_account_cleanup_pending_v1', [old]);
      final started = Completer<void>();
      final release = Completer<void>();
      gateway.onCancelDelivery = (target) async {
        if (target != old) return;
        started.complete();
        await release.future;
      };
      final cleanup = store.reminderController.restorePrivacyStage();
      await started.future;
      store.dispose();
      release.complete();
      await cleanup;
      expect(gateway.clearedAccounts, [old]);
      expect(prefs.getStringList('native_account_cleanup_pending_v1'), [old]);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
    },
  );

  test('nativeSwitchFailureNeverCommitsNewIdentity', () async {
    await TestStorageSeeder.seedThroughRepositories(
      showNotificationDetails: true,
    );
    final gateway = _FakeGateway();
    final session = _MemorySessionStore();
    final client = _LoginClient();
    final store = _store(gateway: gateway, client: client, session: session);
    addTearDown(store.dispose);
    await store.restoreSession();
    final epochBeforeFailedSwitch = store.session.nativeSessionEpoch;
    gateway.failSwitch = true;
    await store.session.loginChaoxing(
      account: 'new-student',
      password: 'dummy',
      agreementAccepted: true,
    );
    expect(store.session.account, isNot('new-student'));
    expect(session.account, isNot('new-student'));
    expect(client.clearCalls, greaterThan(0));
    expect(
      store.session.nativeSessionEpoch,
      epochBeforeFailedSwitch,
      reason: 'failed switch cannot claim old native session restored',
    );
    expect(store.session.error, contains('synthetic switch failure'));
  });

  test('legacyV1MarkerDoesNotSkipV2Cleanup', () async {
    TestStorageSeeder.seedRaw({'legacy_assignment_schedule_cleanup_v1': true});
    final notifications = _NoopNotificationService();
    final store = _store(
      gateway: _FakeGateway(),
      client: _ClientQueue([[]]),
      notifications: notifications,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    expect(notifications.legacyCleanupCalls, 1);
    expect(prefs.getBool('legacy_assignment_schedule_cleanup_v2'), isTrue);
  });

  test('failedLegacyMigrationKeepsV2PendingAndRetries', () async {
    TestStorageSeeder.seedRaw({'legacy_assignment_schedule_cleanup_v1': true});
    final notifications = _NoopNotificationService()..failLegacyCleanup = true;
    final store = _store(
      gateway: _FakeGateway(),
      client: _ClientQueue([[]]),
      notifications: notifications,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('legacy_assignment_schedule_cleanup_v2'), isNot(true));
    notifications.failLegacyCleanup = false;
    await store.refreshAssignments();
    expect(prefs.getBool('legacy_assignment_schedule_cleanup_v2'), isTrue);
  });

  test('cancelled sync never advances full success', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final client = _BlockingClient();
    final store = _store(gateway: gateway, client: client);
    addTearDown(store.dispose);
    await store.restoreSession();
    final plansBefore = gateway.plans.length;

    final sync = store.sync.syncAssignments();
    await client.started.future;
    store.cancelSynchronization();
    await sync;

    expect(store.sync.syncReport.phase, SyncPhase.cancelled);
    expect(store.sync.syncReport.lastFullSuccessAt, isNull);
    expect(store.session.error, contains('取消'));
    expect(gateway.plans.length, plansBefore);
  });

  test('failed legacy migration blocks native plan until retry', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final notifications = _NoopNotificationService()..failLegacyCleanup = true;
    final store = _store(
      gateway: gateway,
      client: _ClientQueue([<Assignment>[]]),
      notifications: notifications,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    expect(gateway.plans, isEmpty);
    expect(store.session.error, contains('迁移'));

    notifications.failLegacyCleanup = false;
    await store.refreshAssignments();
    expect(gateway.plans, isNotEmpty);
  });

  test('legacy assignment cleanup runs once per install', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final notifications = _NoopNotificationService();
    final store = _store(
      gateway: gateway,
      client: _ClientQueue([
        [_assignment('legacy', _fixedNow.add(const Duration(days: 2)))],
      ]),
      notifications: notifications,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('legacy_assignment_schedule_cleanup_v2');
    notifications.legacyCleanupCalls = 0;

    await store.reminders.saveReminderRule([60]);
    await store.reminders.saveReminderRule([120]);

    // The native revision is authoritative: removing only the Flutter mirror
    // must not run the one-time migration again.
    expect(notifications.legacyCleanupCalls, 0);
    expect(notifications.legacyMigrationComplete, isTrue);
  });

  test('same account relogin rotates native session epoch', () async {
    TestStorageSeeder.empty();
    final gateway = _FakeGateway();
    final store = _store(
      gateway: gateway,
      client: _LoginClient(),
      session: _MemorySessionStore()..account = 'student',
    );
    addTearDown(store.dispose);

    await store.restoreSession();
    await store.session.loginChaoxing(
      account: 'student',
      password: 'secret',
      agreementAccepted: true,
    );

    expect(gateway.rotatedAccounts, [AccountIdentity.hash('student')]);
    expect(gateway.switchedPairs, isEmpty);
  });

  test(
    'background observation skips quiet daytime coalesce and records outsideWindow as deferred with stable key',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        backgroundCheck: const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: true,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
      final gateway = _FakeGateway();
      // The repository records lastSync with the real clock. Keep the injected
      // daytime clock on the current local date so a UTC date rollover cannot
      // turn a same-day coalesce into a new-day due check.
      var currentNow = todayAt(9);
      final quietStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
          clock: () => currentNow,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: false,
        clock: () => currentNow,
      );
      addTearDown(quietStore.dispose);
      await quietStore.restoreSession();

      await quietStore.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      gateway.recordedObservations.clear();
      currentNow = todayAt(9, 30);
      final quietResult = await quietStore.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      expect(quietResult.skipped, isTrue);
      expect(quietResult.success, isTrue);
      expect(gateway.recordedObservations, isEmpty);

      final nightStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: false,
        clock: () => todayAt(2),
      );
      addTearDown(nightStore.dispose);
      await nightStore.restoreSession();

      final nightResult = await nightStore.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.notificationSignal,
      );
      expect(
        nightResult.skipReason,
        BackgroundCheckResult.outsideWindowSkipReason,
      );
      expect(gateway.recordedObservations, hasLength(1));
      final obs = gateway.recordedObservations.single;
      expect(obs.stage, 'deferred');
      expect(obs.reasonCode, BackgroundCheckResult.outsideWindowSkipReason);
      expect(obs.logicalKey, 'background:notificationSignal:0');
    },
  );

  test(
    'manual reschedule failure records cancelFailed and completion records completed',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final notifications = _NoopNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: true,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final due = _fixedNow.add(const Duration(days: 2));
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-fail',
              title: '测失败',
              kind: 'todo',
              at: due,
              remind: true,
              done: false,
            ),
            ManualEntry(
              id: 'm-done',
              title: '测完成',
              kind: 'todo',
              at: due,
              remind: true,
              done: false,
            ),
          ],
        ),
        store.session.accountEpoch,
      );

      gateway.recordedOutcomes.clear();
      notifications.failManualReschedule = true;
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-done',
              title: '测完成',
              kind: 'todo',
              at: due,
              remind: true,
              done: true,
            ),
          ],
        ),
        store.session.accountEpoch,
      );
      final failOutcomes = gateway.recordedOutcomes
          .where((o) => o.subjectId == 'm-fail' || o.subjectId == 'm-done')
          .toList();
      expect(failOutcomes, hasLength(2));
      expect(
        failOutcomes.every(
          (o) =>
              o.stage == 'cancelFailed' &&
              o.reasonCode == 'scheduleBatchFailed' &&
              o.evidenceState == 'recoveryPending',
        ),
        isTrue,
      );

      gateway.recordedOutcomes.clear();
      notifications.failManualReschedule = false;
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-done-2',
              title: '测完成2',
              kind: 'todo',
              at: due,
              remind: true,
              done: false,
            ),
          ],
        ),
        store.session.accountEpoch,
      );
      gateway.recordedOutcomes.clear();
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-done-2',
              title: '测完成2',
              kind: 'todo',
              at: due,
              remind: true,
              done: true,
            ),
          ],
        ),
        store.session.accountEpoch,
      );
      final completedOutcome = gateway.recordedOutcomes.singleWhere(
        (o) => o.subjectId == 'm-done-2' && o.stage == 'cancelled',
      );
      expect(completedOutcome.reasonCode, 'completed');
    },
  );

  test(
    'explainReminder surfaces health query failure as queryFailed and batches >50 refs',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final notifications = _NoopNotificationService()
        ..failInspectHealth = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final refs = List.generate(
        75,
        (i) => ReminderSubjectRef('assignment', 'cx:work:1:2:$i'),
      );
      await store.reminderController.inspectReminderSubjects(refs);
      expect(gateway.inspectedBatches, [50, 25]);

      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-q',
              title: '测查询',
              kind: 'todo',
              at: DateTime(2030, 11, 6, 18, 0),
              remind: true,
              done: false,
            ),
          ],
        ),
        store.session.accountEpoch,
      );
      final manualExplanation = await store.reminders.explainReminder(
        kind: 'manual',
        id: 'm-q',
      );
      expect(manualExplanation.queryWarnings, isNotEmpty);
      expect(
        manualExplanation.categories.single.status,
        ReminderExplanationStatus.queryFailed,
      );
    },
  );

  test(
    'B1: native privacy cleanup runs once until details are re-enabled',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: false,
      );
      final gateway1 = _FakeGateway();
      final store1 = _store(gateway: gateway1, client: _ClientQueue([[]]));
      addTearDown(store1.dispose);
      await store1.restoreSession();
      expect(gateway1.cancelDeliveryCalls, 1);

      // Second cold start must not repeat native delivery cancellation.
      final gateway2 = _FakeGateway();
      final store2 = _store(gateway: gateway2, client: _ClientQueue([[]]));
      addTearDown(store2.dispose);
      await store2.restoreSession();
      expect(gateway2.cancelDeliveryCalls, 0);

      // Headless background worker must not set or repeat startup privacy cleanup.
      final gateway3 = _FakeGateway();
      final headless = _store(
        gateway: gateway3,
        client: _ClientQueue([[]]),
        manageBackgroundSchedule: false,
      );
      addTearDown(headless.dispose);
      await headless.restoreSession();
      expect(gateway3.cancelDeliveryCalls, 0);
    },
  );

  test(
    'H2: logout retains reminder history cleanup failure warning in store error',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway()..failFinishLogout = true;
      final notifications = _NoopNotificationService()..showDetails = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: true,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.session.logout();

      expect(store.session.isAuthenticated, isFalse);
      expect(store.session.error, contains('退出时提醒记录清理未确认'));
    },
  );

  test(
    'H3: cross-account login rollback preserves old history and same-account rollback re-enables session',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final session = _MemorySessionStore()
        ..account = 'acct-old'
        ..password = 'saved-pw';
      final notifications = _NoopNotificationService()..showDetails = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _LoginClient(),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: true,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // Cross-account switch fails while saving credentials -> rolls back.
      session.failSave = true;
      await store.session.loginChaoxing(
        account: 'acct-new',
        password: 'pw',
        agreementAccepted: true,
      );
      expect(
        store.session.error,
        contains('synthetic credential save failure'),
      );
      expect(store.session.account, 'acct-old');
      expect(gateway.beginLogoutCalls, 0);

      // Same-account reauth fails while saving credentials -> rotated epoch re-synced.
      final epochBeforeReauthentication = gateway.activeEpoch;
      gateway.lastEnabledEpoch = 0;
      session.failSave = true;
      await store.session.loginChaoxing(
        account: 'acct-old',
        password: 'pw',
        agreementAccepted: true,
      );
      expect(
        store.session.error,
        contains('synthetic credential save failure'),
      );
      expect(gateway.lastEnabledEpoch, epochBeforeReauthentication + 1);
    },
  );

  test(
    'H6: skipped manual reschedule under privacy pending records cancelFailed not cancelled',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final gateway = _FakeGateway();
      final notifications = _NoopNotificationService()..showDetails = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ClientQueue([[]]),
        backgroundReminderGateway: gateway,
        repository: LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        ),
        nativeReminderDeliveryEnabled: true,
        reminderHistoryEnabled: true,
        manageBackgroundSchedule: true,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final due = _fixedNow.add(const Duration(days: 2));
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(
          terms: nb.terms,
          entries: [
            ManualEntry(
              id: 'm-skip',
              title: '隐私阻断个人安排',
              kind: 'todo',
              at: due,
              remind: true,
              done: false,
            ),
          ],
        ),
        store.session.accountEpoch,
      );

      // Make _afterAssignmentsChanged hit _privacyCleanupPending by leaving cleanup pending.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notification_details_v1', false);
      await prefs.remove('notification_privacy_verified_hidden_v1');
      notifications.failCancelPrivate = true;
      await store.restoreSession();
      expect(store.reminders.notificationPrivacyPending, isTrue);

      gateway.recordedOutcomes.clear();
      await store.notebook.saveNotebook(
        (nb) => StudyNotebook(),
        store.session.accountEpoch,
      );
      final outcome = gateway.recordedOutcomes.singleWhere(
        (item) => item.subjectId == 'm-skip',
      );
      expect(outcome.stage, 'cancelFailed');
      expect(outcome.evidenceState, 'recoveryPending');
    },
  );

  test(
    'M6: rescheduleSummary emits cancelled outcomes for replaced or disabled future summary keys',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      final pending = <Map<String, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'getNotificationAppLaunchDetails':
                return {'notificationLaunchedApp': false};
              case 'getNotificationChannels':
                return <Map<String, Object?>>[];
              case 'pendingNotificationRequests':
                return pending.toList();
              case 'getActiveNotifications':
                return <Map<String, Object?>>[];
              case 'zonedSchedule':
                final args = call.arguments as Map;
                pending.add({
                  'id': args['id'],
                  'title': args['title'],
                  'body': args['body'],
                  'payload': args['payload'],
                });
                return true;
              case 'cancel':
                final id = (call.arguments as Map)['id'];
                pending.removeWhere((n) => n['id'] == id);
                return true;
              default:
                return true;
            }
          });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      TestStorageSeeder.empty();
      final service = LocalNotificationService(clock: () => _fixedNow);

      await withClock(Clock.fixed(_fixedNow), () async {
        await service.rescheduleSummary(
          const [],
          PersonalWorkspace(
            summaryEnabled: true,
            summaryHour: 9,
            summaryMinute: 0,
          ),
          null,
        );
        final firstKeys = service.lastScheduleOutcomes
            .where((o) => o.stage == 'scheduled')
            .map((o) => o.logicalKey)
            .toSet();
        expect(firstKeys, hasLength(7));

        await service.rescheduleSummary(
          const [],
          PersonalWorkspace(
            summaryEnabled: true,
            summaryHour: 21,
            summaryMinute: 0,
          ),
          null,
        );
        final replacedCancelled = service.lastScheduleOutcomes
            .where((o) => o.stage == 'cancelled')
            .toList();
        expect(replacedCancelled, hasLength(7));
        expect(
          replacedCancelled.every(
            (o) =>
                o.reasonCode == 'scheduleReplaced' &&
                o.evidenceState == 'removed' &&
                firstKeys.contains(o.logicalKey),
          ),
          isTrue,
        );

        final secondKeys = service.lastScheduleOutcomes
            .where((o) => o.stage == 'scheduled')
            .map((o) => o.logicalKey)
            .toSet();
        await service.rescheduleSummary(
          const [],
          PersonalWorkspace(
            summaryEnabled: false,
            summaryHour: 21,
            summaryMinute: 0,
          ),
          null,
        );
        final disabledCancelled = service.lastScheduleOutcomes
            .where((o) => o.stage == 'cancelled')
            .toList();
        expect(disabledCancelled, hasLength(7));
        expect(
          disabledCancelled.every(
            (o) =>
                o.reasonCode == 'reminderDisabled' &&
                o.evidenceState == 'removed' &&
                secondKeys.contains(o.logicalKey),
          ),
          isTrue,
        );
      });
    },
  );

  test(
    'Phase 2B background worker reads manual deadline and handles same/different/failed transitions cleanly',
    () async {
      final now = DateTime(2026, 11, 20, 10);
      final daytimeClock = DateTime(2026, 11, 21, 10);
      await TestStorageSeeder.seedThroughRepositories(
        backgroundCheck: const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 240,
          notificationListenerEnabled: false,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
      );
      final repo = LocalAssignmentRepository(
        backgroundReminderGateway: _FakeGateway(),
      );
      await repo.activateAccount('student');

      final workSame = Assignment(
        id: 'cx:work:1:2:same',
        courseName: '计算机网络',
        title: '同分官方接管作业',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final workDiff = Assignment(
        id: 'cx:work:1:2:diff',
        courseName: '计算机网络',
        title: '异分官方接管作业',
        deadlineAt: null,
        deadlineTrusted: false,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final manualSameAt = now.add(
        const Duration(days: 2, hours: 13, minutes: 59),
      );
      final manualDiffAt = now.add(
        const Duration(days: 3, hours: 13, minutes: 59),
      );
      final officialDiffAt = now.add(
        const Duration(days: 5, hours: 13, minutes: 59),
      );

      final gateway = _FakeGateway();
      final client = _ClientQueue([
        // Sync 1: still untrusted -> manual values survive.
        [
          workSame.copyWith(lastSyncedAt: now.add(const Duration(minutes: 1))),
          workDiff.copyWith(lastSyncedAt: now.add(const Duration(minutes: 1))),
        ],
        // Sync 2: trusted official arrives and takes over both deadlines locally.
        [
          workSame.copyWith(
            deadlineAt: manualSameAt.add(const Duration(seconds: 40)),
            deadlineTrusted: true,
            lastSyncedAt: now.add(const Duration(minutes: 2)),
          ),
          workDiff.copyWith(
            deadlineAt: officialDiffAt,
            deadlineTrusted: true,
            lastSyncedAt: now.add(const Duration(minutes: 2)),
          ),
        ],
        // Sync 3: detail request transiently fails -> stale manual values must NEVER resurrect.
        [
          workSame.copyWith(
            deadlineReadFailed: true,
            deadlineTrusted: true,
            deadlineAt: manualSameAt.add(const Duration(seconds: 40)),
            lastSyncedAt: now.add(const Duration(minutes: 3)),
          ),
          workDiff.copyWith(
            deadlineReadFailed: true,
            deadlineTrusted: true,
            deadlineAt: officialDiffAt,
            lastSyncedAt: now.add(const Duration(minutes: 3)),
          ),
        ],
      ]);

      final store = _store(
        gateway: gateway,
        client: client,
        notifications: _NoopNotificationService()
          ..legacyMigrationComplete = true,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([workSame, workDiff], completeSync: true);
      await store.refreshAssignments();

      expect(
        await store.home.setManualDeadline(workSame, manualSameAt),
        isTrue,
      );
      expect(
        await store.home.setManualDeadline(workDiff, manualDiffAt),
        isTrue,
      );

      // Separate background-mode store reads persisted LocalCourseworkState and schedules alarms!
      final bgGateway = _FakeGateway()
        ..baseline = true
        ..baselinedSources = {'courseWork'}
        ..known = {workSame.id, workDiff.id};
      final bgStore = _store(
        gateway: bgGateway,
        client: client,
        manageBackgroundSchedule: false,
        notifications: _NoopNotificationService()
          ..legacyMigrationComplete = true,
        clock: () => daytimeClock,
      );
      addTearDown(bgStore.dispose);
      await bgStore.restoreSession();
      final bgResult = await bgStore.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      expect(bgResult.success, isTrue);
      expect(
        bgGateway.plans.last.deadlineEvents.map((e) => e.assignmentId).toSet(),
        {workSame.id, workDiff.id},
      );

      // Foreground Sync 2: both manual values remain available for sync.
      await store.sync.syncAssignments();
      final syncedSame = store.home.findAssignment(workSame.id)!;
      final syncedDiff = store.home.findAssignment(workDiff.id)!;
      expect(
        store.home.manualDeadlineFor(syncedSame)?.toUtc(),
        manualSameAt.toUtc(),
      );
      expect(
        store.home.courseworkEntryFor(syncedSame)!.officialTakenOver,
        isTrue,
      );
      expect(
        store.home.courseworkEntryFor(syncedDiff)!.officialTakenOver,
        isTrue,
      );
      expect(
        store.home.effectiveDeadlineFor(syncedDiff),
        CourseworkDeadline(
          at: officialDiffAt,
          source: CourseworkDeadlineSource.official,
        ),
      );

      // Foreground Sync 3: detail temporarily fails -> stale manual values stay inactive.
      await store.sync.syncAssignments();
      final failedSame = store.home.findAssignment(workSame.id)!;
      final failedDiff = store.home.findAssignment(workDiff.id)!;
      expect(
        store.home.manualDeadlineFor(failedSame)?.toUtc(),
        manualSameAt.toUtc(),
      );
      expect(store.home.effectiveDeadlineFor(failedSame), isNull);
      expect(store.home.effectiveDeadlineFor(failedDiff), isNull);
      expect(
        store.home.courseworkEntryFor(failedDiff)!.officialTakenOver,
        isTrue,
      );

      // Account switch isolates personal manual deadlines completely.
      final otherSession = _MemorySessionStore()..account = 'student-b';
      final otherStore = _store(
        gateway: _FakeGateway(),
        client: _ClientQueue([[]]),
        session: otherSession,
        clock: () => daytimeClock,
      );
      addTearDown(otherStore.dispose);
      await otherStore.restoreSession();
      expect(otherStore.home.courseworkState.isEmpty, isTrue);
    },
  );

  test(
    'Phase 4A night breakthrough persists per-account, updates native settings, and rebuilds plan',
    () async {
      TestStorageSeeder.empty();
      final gateway = _FakeGateway();
      final session = _MemorySessionStore()..account = 'account-a';
      final daytime = DateTime(2026, 11, 20, 20, 0);
      final midnightDue = DateTime(2026, 11, 21, 0, 30);
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([
          [_assignment('night', midnightDue)],
        ]),
        session: session,
        clock: () => daytime,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      expect(store.reminders.allowUrgentDeadlineNightBreakthrough, isFalse);

      // Toggle ON: marks mutation pending, writes scoped pref, syncs updateSettings, rebuilds plan.
      gateway.plans.clear();
      gateway.updatedNightBreakthroughs.clear();
      expect(
        await store.reminders.saveAllowUrgentDeadlineNightBreakthrough(true),
        isTrue,
      );
      expect(store.reminders.allowUrgentDeadlineNightBreakthrough, isTrue);
      expect(gateway.updatedNightBreakthroughs.last, isTrue);
      final onEvents = gateway.plans.last.deadlineEvents;
      expect(
        onEvents.any(
          (e) =>
              e.deadlineAt!.difference(e.notifyAt) <=
              const Duration(minutes: 60),
        ),
        isTrue,
      );

      // Separate store for account-b has isolated default false.
      final otherSession = _MemorySessionStore()..account = 'account-b';
      final otherStore = _store(
        gateway: _FakeGateway(),
        client: _ClientQueue([[]]),
        session: otherSession,
        clock: () => daytime,
      );
      addTearDown(otherStore.dispose);
      await otherStore.restoreSession();
      expect(
        otherStore.reminders.allowUrgentDeadlineNightBreakthrough,
        isFalse,
      );

      // Restoring account-a still loads persisted breakthrough true.
      final aSession = _MemorySessionStore()..account = 'account-a';
      final restoredA = _store(
        gateway: gateway,
        client: _ClientQueue([[]]),
        session: aSession,
        clock: () => daytime,
      );
      addTearDown(restoredA.dispose);
      await restoredA.restoreSession();
      expect(restoredA.reminders.allowUrgentDeadlineNightBreakthrough, isTrue);

      // Fail native settings -> plan activation is aborted & warning surfaced.
      gateway.plans.clear();
      gateway.failSettings = true;
      expect(
        await restoredA.reminders.saveAllowUrgentDeadlineNightBreakthrough(
          false,
        ),
        isTrue,
      );
      expect(restoredA.reminders.allowUrgentDeadlineNightBreakthrough, isFalse);
      expect(gateway.plans, isEmpty);
      expect(restoredA.session.error, isNotNull);

      // Logout resets runtime flag cleanly.
      gateway.failSettings = false;
      await restoredA.session.logout();
      expect(restoredA.reminders.allowUrgentDeadlineNightBreakthrough, isFalse);
    },
  );

  test(
    'native migration false and applyPlan warning log deadline_schedule_failed to bg recorder',
    () async {
      TestStorageSeeder.empty();
      final dir = await Directory.systemTemp.createTemp('native_bg_log_test');
      addTearDown(() => dir.delete(recursive: true));
      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _SupportPathProvider(dir.path);
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      final bgRecorder = AppLogRecorder(background: true);
      final gateway = _FakeGateway();
      final notifications = _NoopNotificationService()
        ..keepLegacyIncomplete = true;
      final store = _store(
        gateway: gateway,
        client: _ClientQueue([[]]),
        notifications: notifications,
        manageBackgroundSchedule: false,
        logRecorder: bgRecorder,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // 1. Legacy migration incomplete -> returns false and records warning.
      await store.refreshAssignments();
      // 2. Native plan returns warning -> records warning.
      notifications.keepLegacyIncomplete = false;
      gateway.applyPlanWarning = '精确闹钟受限';
      await store.refreshAssignments();
      await bgRecorder.flush();

      final bgLog = File('${dir.path}/app_logs/bg.jsonl');
      final fgLog = File('${dir.path}/app_logs/fg.jsonl');
      expect(await bgLog.exists(), isTrue);
      expect(await fgLog.exists(), isFalse);
      final entries = const LineSplitter()
          .convert(await bgLog.readAsString())
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(
        entries.map((e) => e['message']).toSet(),
        containsAll({
          'Legacy assignment migration verification remained incomplete',
          'Native reminder plan returned warning',
        }),
      );
      expect(
        entries.every(
          (e) =>
              e['code'] == 'deadline_schedule_failed' &&
              e['level'] == 'warn' &&
              e['engine'] == 'bg',
        ),
        isTrue,
      );
    },
  );
}

final _fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();

DateTime todayAt(int hour, [int minute = 0]) {
  return DateTime(2026, 11, 20, hour, minute);
}

JournalControllers _store({
  required _FakeGateway gateway,
  required ChaoxingLocalClient client,
  LocalNotificationService? notifications,
  Future<void> Function()? cancelCampusDetails,
  LocalAssignmentRepository? repository,
  SecureSessionStore? session,
  bool manageBackgroundSchedule = true,
  DateTime Function()? clock,
  NotificationRemoteStartContext? remoteStart,
  AppLogRecorder? logRecorder,
}) => JournalTestHarness.createControllers(
  sessionStore: session ?? _MemorySessionStore(),
  notificationService: notifications ?? _NoopNotificationService(),
  cancelCampusDetails: cancelCampusDetails ?? () async {},
  widgetSnapshotService: FakeWidgetSnapshotService(),
  chaoxingClient: client,
  backgroundReminderGateway: gateway,
  repository:
      repository ??
      LocalAssignmentRepository(
        backgroundReminderGateway: gateway,
        clock: clock ?? (() => _fixedNow),
      ),
  nativeReminderDeliveryEnabled: true,
  notificationRemoteStart: remoteStart,
  manageBackgroundSchedule: manageBackgroundSchedule,
  logRecorder: logRecorder,
  clock: clock ?? (() => _fixedNow),
);

Assignment _assignment(String suffix, DateTime? deadline) => Assignment(
  id: 'cx:work:1:2:$suffix',
  courseName: '合成课程',
  title: '作业 $suffix',
  deadlineAt: deadline,
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: _fixedNow,
  deadlineTrusted: true,
);

class _ClientQueue extends ChaoxingLocalClient {
  _ClientQueue(this.results, {this.sourceResultsBySync});

  final List<List<Assignment>> results;
  final List<List<SyncSourceResult>>? sourceResultsBySync;
  int calls = 0;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<List<Assignment>> fetchAssignments() async {
    final result = results[calls.clamp(0, results.length - 1)];
    final sources = sourceResultsBySync;
    sourceResults = sources == null
        ? const [
            SyncSourceResult(
              source: 'courseWork',
              phase: SyncSourcePhase.success,
            ),
          ]
        : sources[calls.clamp(0, sources.length - 1)];
    calls++;
    succeededCourses = 1;
    failedCourses = 0;
    issues = [];
    lastSyncWarning = null;
    return result;
  }
}

class _BlockingClient extends ChaoxingLocalClient {
  final started = Completer<void>();
  final result = Completer<List<Assignment>>();

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<List<Assignment>> fetchAssignments() {
    if (!started.isCompleted) started.complete();
    return result.future;
  }

  @override
  void cancelActiveRequests({bool reportCancelled = true}) {
    if (!result.isCompleted) {
      result.completeError(
        const SyncReadException(
          SyncIssue(SyncIssueKind.cancelled, '本次同步已取消', stage: 'request'),
        ),
      );
    }
  }
}

class _MemorySessionStore extends SecureSessionStore {
  String? account = 'student';
  String? password;
  bool failSave = false;

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<String?> readChaoxingDisplayName() async => null;

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    if (failSave) {
      failSave = false;
      throw StateError('synthetic credential save failure');
    }
    this.account = account;
  }

  @override
  Future<void> clearWebSession() async {}

  @override
  Future<void> clear() async {
    account = null;
  }
}

class _LoginClient extends _ClientQueue {
  _LoginClient() : super([[]]);

  int clearCalls = 0;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true, displayName: '合成账号');

  @override
  void clearSession() {
    clearCalls++;
    super.clearSession();
  }
}

class _FailingReloadRepository extends LocalAssignmentRepository {
  _FailingReloadRepository(_FakeGateway gateway)
    : super(backgroundReminderGateway: gateway);

  bool failReload = false;

  @override
  Future<List<Assignment>> loadJournal() async {
    if (failReload) throw StateError('synthetic reload failure');
    return super.loadJournal();
  }
}

class _NoopNotificationService extends LocalNotificationService {
  int legacyCleanupCalls = 0;
  bool failLegacyCleanup = false;
  bool failCancelPrivate = false;
  bool legacyMigrationComplete = false;
  bool keepLegacyIncomplete = false;
  bool failManualReschedule = false;
  bool failInspectHealth = false;
  bool failReadEvidence = false;

  @override
  Future<ReminderHealth> inspectHealth() async {
    if (failInspectHealth) throw StateError('synthetic health failure');
    return const ReminderHealth(
      notifications: true,
      assignmentChannel: ReminderChannelHealth(ReminderChannelStatus.enabled),
      manualChannel: ReminderChannelHealth(ReminderChannelStatus.enabled),
      summaryChannel: ReminderChannelHealth(ReminderChannelStatus.enabled),
      scheduleRecoveryPending: false,
    );
  }

  @override
  Future<PluginScheduleEvidenceSnapshot> readScheduleEvidence() async {
    if (failReadEvidence) throw StateError('synthetic evidence failure');
    return PluginScheduleEvidenceSnapshot(
      items: const [],
      error: null,
      checkedAt: _fixedNow,
    );
  }

  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async =>
      legacyMigrationComplete;

  @override
  Future<void> cancelPrivateSchedules() async {
    if (failCancelPrivate) throw StateError('synthetic cancel private failure');
  }

  @override
  Future<void> removeLegacyAssignmentSchedules() async {
    legacyCleanupCalls++;
    if (failLegacyCleanup) {
      throw StateError('synthetic legacy migration failure');
    }
    if (!keepLegacyIncomplete) {
      legacyMigrationComplete = true;
    }
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> entries) async {
    if (failManualReschedule) {
      throw StateError('synthetic manual reschedule failure');
    }
  }

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}
}

class _ReplaceCleanupTargetsAfterRead extends InMemorySharedPreferencesStore {
  _ReplaceCleanupTargetsAfterRead(super.data, this.targets) : super.withData();

  final List<String> targets;
  bool swapped = false;

  @override
  Future<Map<String, Object>> getAll() async {
    final saved = await super.getAll();
    if (!swapped) {
      swapped = true;
      await setValue(
        'StringList',
        'flutter.native_account_cleanup_pending_v1',
        targets,
      );
    }
    return saved;
  }
}

class _RejectNativeCleanupTargetRemoval extends InMemorySharedPreferencesStore {
  _RejectNativeCleanupTargetRemoval(super.data) : super.withData();

  @override
  Future<bool> remove(String key) async =>
      key == 'flutter.native_account_cleanup_pending_v1'
      ? false
      : super.remove(key);
}

class _FakeGateway extends FakeBackgroundReminderGateway {
  final plans = <AssignmentReminderPlan>[];
  final syncAcquisitions = <String>[];
  final syncReleases = <String>[];
  final clearedAccounts = <String>[];
  final directClearRequests = <(String, int)>[];
  final privacyRequests = <(String, String?, int, bool)>[];
  final rotatedAccounts = <String>[];
  final switchedPairs = <(String?, String)>[];
  final recordedObservations = <ReminderObservation>[];
  final recordedOutcomes = <ReminderScheduleOutcome>[];
  final inspectedBatches = <int>[];
  bool baseline = false;
  Set<String> baselinedSources = {};
  Set<String> known = {};
  Set<String> sentNew = {};
  DateTime? lastAttempt;
  DateTime? lastFull;
  bool? waitedResult;
  bool syncAcquired = true;
  bool failSettings = false;
  bool failDaytime = false;
  bool failPrivacy = false;
  int get restoredEpoch => activeEpoch;
  set restoredEpoch(int value) => activeEpoch = value;
  Future<void> Function(String)? onCancelDelivery;
  bool failClear = false;
  int initialClearFailures = 0;
  bool loseNextClearReply = false;
  bool failSwitch = false;
  bool failFinishLogout = false;
  int cancelDeliveryCalls = 0;
  int beginLogoutCalls = 0;
  int lastEnabledEpoch = 0;
  int authorizations = 0;
  NotificationRemoteAuthorization remoteAuthorization =
      NotificationRemoteAuthorization.granted;
  bool sessionCurrent = true;
  bool Function()? onSessionCheck;
  String? applyPlanWarning;
  final reconcileSettings = <bool>[];
  final updatedNightBreakthroughs = <bool>[];
  FutureOr<void> Function()? onAcquire;

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      (onSessionCheck?.call() ?? sessionCurrent) &&
      await super.isSessionCurrent(accountHash, sessionEpoch);

  @override
  Future<NotificationRemoteAuthorization> authorizeNotificationRemoteStart(
    NotificationRemoteStartContext context,
  ) async {
    authorizations++;
    return remoteAuthorization;
  }

  @override
  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) async {
    if (failSwitch) throw StateError('synthetic switch failure');
    switchedPairs.add((previousAccountHash, accountHash));
    return super.switchAccount(
      previousAccountHash: previousAccountHash,
      accountHash: accountHash,
    );
  }

  @override
  Future<int> rotateSessionEpoch(String accountHash) async {
    rotatedAccounts.add(accountHash);
    return super.rotateSessionEpoch(accountHash);
  }

  @override
  Future<ReminderHistoryControl> getReminderHistoryControl({
    String? accountHash,
    int? sessionEpoch,
  }) async => const ReminderHistoryControl(
    historyGeneration: 1,
    recordingEnabled: true,
    ownerMatches: true,
    purgePending: false,
    purgeToken: null,
  );

  @override
  Future<int> enableReminderHistorySession({
    required String accountHash,
    required int sessionEpoch,
    required int expectedHistoryGeneration,
  }) async {
    lastEnabledEpoch = sessionEpoch;
    return 1;
  }

  @override
  Future<ReminderHistoryLogoutStart> beginReminderHistoryLogout({
    required int expectedHistoryGeneration,
    required String requestId,
    required String accountHash,
    required int sessionEpoch,
  }) async {
    beginLogoutCalls++;
    return const ReminderHistoryLogoutStart(
      historyGeneration: 2,
      purgeToken: 'purge-token-1',
    );
  }

  @override
  Future<ReminderHistoryLogoutFinish> finishReminderHistoryLogout(
    String purgeToken,
  ) async {
    if (failFinishLogout) {
      throw const ReminderHistoryException('history_unavailable', '退出清理超时');
    }
    return const ReminderHistoryLogoutFinish(
      cleared: true,
      historyGeneration: 2,
    );
  }

  @override
  Future<ReminderObservationContext> acquireReminderObservationContext({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderObservationContext(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    historyGeneration: 1,
    operationSequence:
        recordedObservations.length + recordedOutcomes.length + 1,
  );

  @override
  Future<String> appendReminderObservation({
    required ReminderObservationContext context,
    required ReminderObservation observation,
  }) async {
    recordedObservations.add(observation);
    return 'inserted';
  }

  @override
  Future<ReminderScheduleOutcomeResult> recordReminderScheduleOutcome({
    required ReminderObservationContext context,
    required List<ReminderScheduleOutcome> outcomes,
  }) async {
    recordedOutcomes.addAll(outcomes);
    return const ReminderScheduleOutcomeResult(
      evidenceUpdated: 1,
      evidenceIgnored: 0,
      inserted: 1,
      duplicate: 0,
      expired: 0,
      warning: null,
    );
  }

  @override
  Future<ReminderSubjectEvidence> inspectReminderSubjects({
    required ReminderObservationContext context,
    required List<ReminderSubjectRef> subjectRefs,
  }) async {
    inspectedBatches.add(subjectRefs.length);
    return ReminderSubjectEvidence(
      checkedAt: _fixedNow,
      nativeEvents: const [],
      pluginEvidence: const [],
      queryWarnings: const [],
      historyGeneration: 1,
    );
  }

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {
    if (failSettings) throw StateError('synthetic settings failure');
    reconcileSettings.add(reconcileSchedules);
    updatedNightBreakthroughs.add(allowUrgentNightBreakthrough);
    mutationVersion++;
  }

  @override
  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {
    if (failDaytime) throw StateError('synthetic daytime failure');
  }

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async {
    syncAcquisitions.add(requestId);
    await onAcquire?.call();
    if (!syncAcquired) {
      return const SyncLeaseResult(
        acquired: false,
        waited: true,
        lastAttemptAt: null,
        lastFullSuccessAt: null,
      );
    }
    final waited = waitedResult;
    final timestamp = requestedAt.add(const Duration(milliseconds: 1));
    return SyncLeaseResult(
      acquired: true,
      waited: waited != null,
      lastAttemptAt: waited == null ? null : timestamp,
      lastFullSuccessAt: waited == true ? timestamp : null,
    );
  }

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {
    syncReleases.add(requestId);
  }

  @override
  Future<bool> acquireWriteLease(String owner) async => true;

  @override
  Future<void> releaseWriteLease(String owner) async {}

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    mutationVersion++;
  }

  @override
  Future<int> clearActiveAccount(
    String accountHash, {
    required int expectedSessionEpoch,
  }) async {
    directClearRequests.add((accountHash, expectedSessionEpoch));
    if (initialClearFailures > 0) {
      initialClearFailures--;
      throw StateError('synthetic first clear not delivered');
    }
    return super.clearActiveAccount(
      accountHash,
      expectedSessionEpoch: expectedSessionEpoch,
    );
  }

  @override
  Future<int> clearNativeAccount(String accountHash) async {
    if (failClear) throw StateError('synthetic clear failure');
    final epoch = await super.clearNativeAccount(accountHash);
    clearedAccounts.add(accountHash);
    if (loseNextClearReply) {
      loseNextClearReply = false;
      throw StateError('synthetic clear reply lost');
    }
    return epoch;
  }

  @override
  Future<void> cancelAssignmentDeliveryKeepEvents(
    String accountHash, {
    required String? activeHash,
    required int activeEpoch,
    required bool clearOldAccount,
  }) async {
    privacyRequests.add((
      accountHash,
      activeHash,
      activeEpoch,
      clearOldAccount,
    ));
    await super.cancelAssignmentDeliveryKeepEvents(
      accountHash,
      activeHash: activeHash,
      activeEpoch: activeEpoch,
      clearOldAccount: clearOldAccount,
    );
  }

  @override
  Future<void> cancelPrivacyDelivery(String accountHash) async {
    if (failPrivacy) throw StateError('synthetic privacy failure');
    await onCancelDelivery?.call(accountHash);
    cancelDeliveryCalls++;
    await super.cancelPrivacyDelivery(accountHash);
  }

  @override
  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderPlanState(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    baselineCompleted: baseline,
    baselinedSources: {...baselinedSources},
    knownAssignmentIds: {...known},
    sentNewAssignmentIds: {...sentNew},
    lastAttemptAt: lastAttempt,
    lastFullSuccessAt: lastFull,
    pendingUpdate: true,
    mutationVersion: mutationVersion,
  );

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    expect(expectedMutationVersion, mutationVersion);
    plans.add(plan);
    baseline = plan.baselineCompleted;
    baselinedSources = {...plan.baselinedSources};
    known = {...plan.knownAssignmentIds};
    sentNew.addAll(plan.newEvents.map((event) => event.assignmentId));
    if (syncCompleted) {
      lastAttempt = completedAt;
      if (failure == null) lastFull = completedAt;
    }
    return ReminderPlanApplyResult(
      scheduledDeadlineCount: plan.deadlineEvents.length,
      pendingNewCount: plan.newEvents.length,
      warning: applyPlanWarning,
    );
  }

  @override
  Future<void> recordAttempt({
    required String accountHash,
    required int sessionEpoch,
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {}

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async => const BackgroundReminderHealth(
    backgroundEnabled: true,
    intervalMinutes: 240,
    newAssignmentReminderEnabled: true,
    notificationListenerEnabled: false,
    notificationListenerGranted: false,
    nextCheckAt: null,
    pendingNewCount: 0,
    pendingDeadlineCount: 0,
    baselineCompleted: true,
    pendingSignalCount: 0,
    migrationPending: false,
    lastFailure: null,
  );

  @override
  Future<void> cancelAssignmentReminders(String accountHash) async {}
}

class _SupportPathProvider extends PathProviderPlatform {
  _SupportPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}
