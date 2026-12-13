import 'dart:async';
import 'dart:convert';

import 'package:journal_core/journal_core.dart';
import 'package:dio/dio.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Failure injection into the persistence boundary used by SharedPreferences.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  for (final status in [429, 9010]) {
    for (final authFirst in [true, false]) {
      test('R3-1 concurrent $status beats 401 authFirst=$authFirst', () async {
        TestStorageSeeder.empty();
        final now = DateTime(2026, 11, 11, 10);
        final gates = [
          for (var index = 0; index < 3; index++) Completer<void>(),
        ];
        final started = Completer<void>();
        final calls = <String>[];
        final dio = _formalSyncDio(
          [for (var index = 1; index <= 5; index++) _formalCourse('$index')],
          (request) async {
            final course = request.uri.queryParameters['courseId']!;
            calls.add(course);
            if (calls.length == 4) started.complete();
            if (course != '1' && calls.length <= 4) {
              await gates[int.parse(course) - 2].future;
              if (course == '2') {
                return (401, '', const <String, List<String>>{});
              }
              if (course == '3') {
                return (
                  status == 429 ? 429 : 200,
                  status == 429 ? '请重新登录' : {'code': 9010},
                  const <String, List<String>>{},
                );
              }
            }
            return (
              200,
              _formalWorkList(request, dated: true),
              const <String, List<String>>{},
            );
          },
          [],
        );
        final client = _ReauthCountingAutoClient(
          dio: dio,
          clock: () => now,
          onLogin: () {},
        );
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student',
            password: 'pw',
          ),
          notificationService: _RecordingNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
          chaoxingClient: client,
          clock: () => now,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        final run = store.runBackgroundAutomaticCheck(
          BackgroundSyncTrigger.daytime,
        );
        await started.future.timeout(const Duration(seconds: 3));
        gates[authFirst ? 0 : 1].complete();
        await pumpEventQueue();
        gates[authFirst ? 1 : 0].complete();
        gates[2].complete();
        await run;
        expect(client.loginCalls, 0);
        expect(calls, ['1', '2', '3', '4']);
        expect(
          store.sync.syncReport.issues.map((issue) => issue.kind),
          contains(
            status == 429
                ? SyncIssueKind.rateLimited
                : SyncIssueKind.verificationRequired,
          ),
        );
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString('background_server_backoff_until_v1'),
          now.add(const Duration(hours: 4)).toUtc().toIso8601String(),
        );
      });
    }
  }

  test('cold session authenticates before requesting courses', () async {
    TestStorageSeeder.empty();
    final client = _ColdClient();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student', password: 'dummy'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.sync.syncAssignments();
    expect(client.events, ['login', 'fetch']);
    expect(store.session.error, isNull);

    final prefs = await SharedPreferences.getInstance();
    final report =
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>;
    final timing = report['timingSummary'];
    expect(timing, isA<Map<String, dynamic>>());
    expect(timing['stagesMs'], containsPair('reauth', isNonNegative));
    expect(timing['stagesMs'], containsPair('mergeAndSave', isNonNegative));
    expect(timing['stagesMs'], containsPair('reloadJournal', isNonNegative));
    expect(
      timing['milestonesMs'],
      containsPair('syncSettledMs', isNonNegative),
    );
  });
  test('network failure does not trigger credential login', () async {
    TestStorageSeeder.empty();
    final client = _OfflineClient();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student', password: 'dummy'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.sync.syncAssignments();
    expect(client.logins, 0);
    expect(store.session.error, isNotNull);
  });
  test('partial sync attempt cools down repeated foreground refresh', () async {
    TestStorageSeeder.empty();
    final client = _PartialClient();
    final now = DateTime(2026, 11, 11, 10);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: client,
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.sync.runDueAutoSync(now: now);
    expect(store.sync.lastSyncAt, isNull);
    expect(client.calls, 1);
    expect(
      await store.sync.runDueAutoSync(now: now.add(const Duration(minutes: 1))),
      isFalse,
    );
    expect(client.calls, 1);
    await store.sync.runDueAutoSync(now: now.add(const Duration(minutes: 241)));
    expect(client.calls, 2);
  });
  test(
    'auto sync updates changed deadlines and reschedules reminders',
    () async {
      TestStorageSeeder.empty();
      final initialDeadline = DateTime(2026, 5, 7, 8);
      final updatedDeadline = DateTime(2026, 5, 8, 20);
      var clockNow = DateTime(2026, 5, 7, 10);
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: initialDeadline)],
        [_assignment(deadlineAt: updatedDeadline)],
      ]);
      final notificationService = _RecordingNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => clockNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();
      expect(
        store.home.findAssignment('cx:work:1:2:work-1')?.deadlineAt,
        initialDeadline,
      );
      expect(
        notificationService.lastAssignments.single.deadlineAt,
        initialDeadline,
      );

      await store.reminders.saveBackgroundCheckIntervalMinutes(360);
      final lastSync = store.sync.lastSyncAt!;
      clockNow = DateTime(lastSync.year, lastSync.month, lastSync.day + 1, 10);
      final ran = await store.sync.runDueAutoSync(now: clockNow);

      expect(ran, isTrue);
      expect(
        store.home.findAssignment('cx:work:1:2:work-1')?.deadlineAt,
        updatedDeadline,
      );
      expect(
        notificationService.lastAssignments.single.deadlineAt,
        updatedDeadline,
      );
      expect(client.fetchCount, 2);
    },
  );

  test('one-hour interval is saved and used by due checks', () async {
    TestStorageSeeder.empty();
    var now = DateTime(2026, 11, 11, 10);
    final client = _PartialClient();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: client,
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.reminders.saveBackgroundCheckIntervalMinutes(60);
    await store.sync.runDueAutoSync(now: now);

    expect(store.reminders.autoSyncIntervalMinutes, 60);
    now = now.add(const Duration(minutes: 59));
    expect(await store.sync.runDueAutoSync(now: now), isFalse);
    expect(client.calls, 1);
    now = now.add(const Duration(minutes: 1));
    await store.sync.runDueAutoSync(now: now);
    expect(client.calls, 2);

    final restored = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(restored.dispose);
    await restored.restoreSession();

    expect(restored.reminders.autoSyncIntervalMinutes, 60);
  });

  for (final (status, retryAfter, hours) in [
    (429, '1', 4),
    (429, '18000', 5),
    (200, '1', 4),
  ]) {
    test(
      'automatic restriction $status/$retryAfter stops later requests and survives manual success',
      () async {
        await TestStorageSeeder.seedThroughRepositories(
          autoSyncIntervalMinutes: 60,
        );
        var now = DateTime(2026, 11, 11, 10);
        final requests = <String>[];
        final waits = <Duration>[];
        var restricted = true;
        final dio = _formalSyncDio([_formalCourse('1'), _formalCourse('2')], (
          request,
        ) async {
          if (request.uri.path == '/mooc-ans/work/api/task') {
            return (
              200,
              _formalWorkList(request),
              const <String, List<String>>{},
            );
          }
          if (request.uri.path == '/work/task' && restricted) {
            restricted = false;
            return (
              status,
              status == 429
                  ? 'too many requests'
                  : {'status': false, 'code': 9010},
              {
                'retry-after': [retryAfter],
              },
            );
          }
          return (200, '截止时间：2026-11-15 20:00', const <String, List<String>>{});
        }, requests);
        final store = _formalSyncStore(dio, () => now, waits: waits);
        addTearDown(store.dispose);
        await store.restoreSession();
        final prefs = await SharedPreferences.getInstance();

        final restriction = await store.runBackgroundAutomaticCheck(
          BackgroundSyncTrigger.daytime,
        );
        final expected = now.add(Duration(hours: hours));
        expect(requests.last, '/work/task:1');
        expect(
          requests.where((path) => path.startsWith('/work/task')),
          hasLength(1),
        );
        expect(requests.any((path) => path.endsWith(':2')), isFalse);
        expect(waits, isEmpty);
        expect(restriction.nextTargetAt, expected);
        expect(
          store.sync.syncReport.issues.map((issue) => issue.kind),
          contains(
            status == 429
                ? SyncIssueKind.rateLimited
                : SyncIssueKind.verificationRequired,
          ),
        );
        const backoffKey = 'background_server_backoff_until_v1';
        expect(prefs.getString(backoffKey), expected.toUtc().toIso8601String());

        now = now.add(const Duration(hours: 1));
        requests.clear();
        await store.sync.syncAssignments();
        expect(store.sync.syncReport.phase, SyncPhase.success);
        expect(
          requests.where((path) => path.startsWith('/work/task')),
          hasLength(2),
        );
        expect(prefs.getString(backoffKey), expected.toUtc().toIso8601String());
        requests.clear();
        now = expected.subtract(const Duration(minutes: 1));
        final blocked = await store.runBackgroundAutomaticCheck(
          BackgroundSyncTrigger.daytime,
        );
        expect(blocked.skipped, isTrue);
        expect(blocked.nextTargetAt, expected);
        expect(requests, isEmpty);
      },
    );
  }

  test(
    'quick refresh rechecks list status and reuses only unchanged detail',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime(2026, 11, 11, 10);
      final requests = <String>[];
      var submitted = false;
      final dio = _formalSyncDio([_formalCourse('1'), _formalCourse('2')], (
        request,
      ) async {
        final course = request.uri.queryParameters['courseId'];
        if (request.uri.path == '/mooc-ans/work/api/task') {
          final list = _formalWorkList(request, dated: true);
          final rows = list['data']! as List<Map<String, Object>>;
          if (submitted && course == '1') rows.single['stuStatus'] = 4;
          return (200, list, const <String, List<String>>{});
        }
        return (200, '截止时间：2026-11-15 20:00', const <String, List<String>>{});
      }, requests);
      final store = _formalSyncStore(dio, () => now);
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      requests.clear();
      submitted = true;

      await store.sync.syncAssignments();

      expect(requests.where((p) => p.startsWith('/mycourse/')), isEmpty);
      expect(
        requests.where((p) => p.startsWith('/mooc-ans/work/api/task')),
        unorderedEquals([
          '/mooc-ans/work/api/task:1',
          '/mooc-ans/work/api/task:2',
        ]),
      );
      expect(requests.where((p) => p.startsWith('/work/task')), [
        '/work/task:1',
      ]);
      expect(store.sync.syncReport.reusedWorkDetails, 1);
      expect(
        store.home.assignments
            .firstWhere((r) => r.courseKey == '1:10')
            .isCompleted,
        isTrue,
      );

      final other = store.home.assignments.firstWhere(
        (r) => r.courseKey == '2:10',
      );
      requests.clear();
      now = now.add(const Duration(minutes: 31));
      await store.sync.refreshSingleCourse('1:10');
      expect(requests.where((p) => p.startsWith('/mycourse/')), hasLength(1));
      expect(requests.where((p) => p.startsWith('/mooc-ans/work/api/task')), [
        '/mooc-ans/work/api/task:1',
      ]);
      expect(store.home.findAssignment(other.id)?.toJson(), other.toJson());
      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.targeted);
    },
  );

  for (final (status, body, expectedIssue) in [
    (429, {'status': false}, SyncIssueKind.rateLimited),
    (200, {'status': false, 'code': 9010}, SyncIssueKind.verificationRequired),
    (200, <String, Object>{}, SyncIssueKind.cancelled),
  ]) {
    test(
      'quick refresh stops at three in-flight courses on $expectedIssue',
      () async {
        TestStorageSeeder.empty();
        final now = DateTime(2026, 11, 11, 10);
        final requests = <String>[];
        final threeStarted = Completer<void>();
        final rejectFirst = Completer<void>();
        final releasePeers = Completer<void>();
        var started = 0;
        var restrict = false;
        final dio = _formalSyncDio(
          List.generate(5, (i) => _formalCourse('${i + 1}')),
          (request) async {
            if (request.uri.path == '/work/task') {
              return (
                200,
                '截止时间：2026-11-15 20:00',
                const <String, List<String>>{},
              );
            }
            if (restrict) {
              if (++started == 3) threeStarted.complete();
              if (request.uri.queryParameters['courseId'] == '1') {
                await rejectFirst.future;
                return (status, body, const <String, List<String>>{});
              }
              await releasePeers.future;
            }
            return (
              200,
              _formalWorkList(request, dated: true),
              const <String, List<String>>{},
            );
          },
          requests,
        );
        final store = _formalSyncStore(dio, () => now);
        addTearDown(store.dispose);
        await store.restoreSession();
        await store.sync.syncAssignments();
        final before = {
          for (final row in store.home.assignments) row.id: row.toJson(),
        };
        expect(before, hasLength(5));
        requests.clear();
        restrict = true;
        final refresh = store.sync.syncAssignments();
        await threeStarted.future.timeout(const Duration(seconds: 2));
        if (expectedIssue == SyncIssueKind.cancelled) {
          store.cancelSynchronization();
        }
        rejectFirst.complete();
        await pumpEventQueue();
        releasePeers.complete();
        await refresh;
        expect(started, 3);
        expect(
          store.sync.syncReport.phase,
          expectedIssue == SyncIssueKind.cancelled
              ? SyncPhase.cancelled
              : SyncPhase.failed,
        );
        expect(
          store.sync.syncReport.issues.map((i) => i.kind),
          contains(expectedIssue),
        );
        expect({
          for (final row in store.home.assignments) row.id: row.toJson(),
        }, before);
      },
    );
  }

  test(
    'classroom restriction discards already-observed quick work changes',
    () async {
      TestStorageSeeder.empty();
      final now = DateTime(2026, 11, 11, 10);
      var restricted = false;
      final requests = <String>[];
      final dio = _formalSyncDio([_formalCourse('1')], (request) async {
        if (request.uri.path == '/mooc-ans/work/api/task') {
          final list = _formalWorkList(request, dated: true);
          final rows = list['data']! as List<Map<String, Object>>;
          if (restricted) rows.single['stuStatus'] = 5;
          return (200, list, const <String, List<String>>{});
        }
        return (200, '截止时间：2026-11-15 20:00', const <String, List<String>>{});
      }, requests);
      dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) {
            if (o.uri.path == '/v2/apis/active/student/activelist') {
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: restricted ? 429 : 200,
                  data: {
                    'result': 1,
                    'data': {'activeList': []},
                  },
                ),
              );
            } else {
              h.next(o);
            }
          },
        ),
      );
      final store = _formalSyncStore(
        dio,
        () => now,
        enableClassroomTasks: true,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      final before = store.home.assignments.single;
      expect(before.status, 'pending');
      requests.clear();
      restricted = true;

      await store.sync.syncAssignments();

      expect(requests, contains('/mooc-ans/work/api/task:1'));
      expect(requests, contains('/work/task:1'));
      expect(store.sync.syncReport.phase, SyncPhase.failed);
      expect(
        store.sync.syncReport.issues.map((i) => i.kind),
        contains(SyncIssueKind.rateLimited),
      );
      expect(store.home.assignments.single.toJson(), before.toJson());
      final journal =
          await (store.accountSessionRepository as LocalAssignmentRepository)
              .loadJournal();
      expect(journal.single.toJson(), before.toJson());
    },
  );

  test('manual refresh uses detail evidence despite a dated V3 list', () async {
    TestStorageSeeder.empty();
    final now = DateTime(2026, 11, 11, 10);
    final requests = <String>[];
    final dio = _formalSyncDio([_formalCourse('1')], (request) async {
      if (request.uri.path == '/mooc-ans/work/api/task') {
        return (
          200,
          _formalWorkList(request, dated: true),
          const <String, List<String>>{},
        );
      }
      return (
        200,
        '截止时间：2026-11-15 20:00 '
            '<!-- <p class="status">已完成</p> -->'
            '<span class="work status current">待批阅</span>',
        const <String, List<String>>{},
      );
    }, requests);
    final store = _formalSyncStore(dio, () => now);
    addTearDown(store.dispose);
    await store.restoreSession();

    await store.sync.syncDeepCheck();

    expect(requests.where((path) => path.startsWith('/work/task')), [
      '/work/task:1',
    ]);
    final row = store.home.assignments.single;
    expect(row.deadlineAt?.toUtc(), DateTime.utc(2026, 11, 15, 12));
    expect(row.deadlineTrusted, isTrue);
    expect(row.deadlineReadFailed, isFalse);
    expect(row.status, 'reviewing');
  });

  test(
    'manual refresh queues behind an automatic list read and revalidates the V3 deadline and status',
    () async {
      TestStorageSeeder.empty();
      final now = DateTime(2026, 11, 11, 10);
      final listStarted = Completer<void>();
      final releaseList = Completer<void>();
      final requests = <String>[];
      var listReads = 0;
      final dio = _formalSyncDio([_formalCourse('1')], (request) async {
        if (request.uri.path == '/mooc-ans/work/api/task') {
          if (++listReads == 1) {
            listStarted.complete();
            await releaseList.future;
          }
          return (
            200,
            _formalWorkList(request, dated: true),
            const <String, List<String>>{},
          );
        }
        return (
          200,
          '截止时间：2026-11-15 20:00 <p class="status">待批阅</p>',
          const <String, List<String>>{},
        );
      }, requests);
      final store = _formalSyncStore(dio, () => now);
      addTearDown(store.dispose);
      await store.restoreSession();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([_assignment(deadlineAt: now)]);
      await store.refreshAssignments();

      final automatic = store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      await listStarted.future;
      final manual = store.sync.syncDeepCheck();
      final coalescedManual = store.sync.syncDeepCheck();
      expect(listReads, 1);
      releaseList.complete();
      await Future.wait([automatic, manual, coalescedManual]);

      expect(listReads, 2);
      expect(requests.where((path) => path.startsWith('/work/task')), [
        '/work/task:1',
      ]);
      final row = store.home.assignments.firstWhere(
        (row) => row.id == 'cx:work:1:10:a',
      );
      expect(row.deadlineAt?.toUtc(), DateTime.utc(2026, 11, 15, 12));
      expect(row.status, 'reviewing');
    },
  );

  test(
    'manual refresh detail deadline survives subsequent background poll within and after 6h TTL',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime(2026, 11, 11, 10);
      final requests = <String>[];
      var detailDeadline = '2026-11-15 20:00';
      final dio = _formalSyncDio([_formalCourse('1')], (request) async {
        if (request.uri.path == '/mooc-ans/work/api/task') {
          return (
            200,
            _formalWorkList(request, dated: true),
            const <String, List<String>>{},
          );
        }
        return (
          200,
          '截止时间：$detailDeadline <p class="status">待提交</p>',
          const <String, List<String>>{},
        );
      }, requests);
      final store = _formalSyncStore(dio, () => now);
      addTearDown(store.dispose);
      await store.restoreSession();

      // 1. Manual refresh fetches detail page and saves T2 (2026-11-15 20:00+08:00).
      await store.sync.syncDeepCheck();
      expect(requests.where((p) => p == '/work/task:1'), hasLength(1));
      expect(
        store.home.assignments.single.deadlineAt?.toUtc(),
        DateTime.utc(2026, 11, 15, 12),
      );

      // 2. Background poll within 6h TTL reuses detail T2 without re-reading detail.
      requests.clear();
      now = now.add(const Duration(hours: 2));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(requests.where((p) => p == '/work/task:1'), isEmpty);
      expect(
        store.home.assignments.single.deadlineAt?.toUtc(),
        DateTime.utc(2026, 11, 15, 12),
      );

      // 3. Background poll after 6h TTL re-reads detail instead of reverting to list endTime.
      requests.clear();
      detailDeadline = '2026-11-16 20:00';
      now = now.add(const Duration(hours: 5));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(requests.where((p) => p == '/work/task:1'), hasLength(1));
      expect(
        store.home.assignments.single.deadlineAt?.toUtc(),
        DateTime.utc(2026, 11, 16, 12),
      );
    },
  );

  test(
    'manual refresh revalidates completed dated item and expired-TTL 403 retains confirmed detail without renewing cache',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime(2026, 11, 11, 10);
      final requests = <String>[];
      var workStatus = 4; // completed on list initially
      var detailStatus = 200;
      var detailBody = '截止时间：2026-11-15 20:00 <p class="status">待提交</p>';
      final dio = _formalSyncDio([_formalCourse('1')], (request) async {
        if (request.uri.path == '/mooc-ans/work/api/task') {
          final raw = _formalWorkList(request, dated: true);
          final rows = raw['data']! as List<Object?>;
          final row = Map<String, Object?>.from(rows.single! as Map);
          row['stuStatus'] = workStatus;
          return (
            200,
            {
              ...raw,
              'data': [row],
            },
            const <String, List<String>>{},
          );
        }
        return (detailStatus, detailBody, const <String, List<String>>{});
      }, requests);
      final notifications = _RecordingNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ScopedAutoSyncClient(dio: dio, clock: () => now),
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // 1. Manual refresh still revalidates even when list row is completed+dated.
      await store.sync.syncDeepCheck();
      expect(requests.where((p) => p == '/work/task:1'), hasLength(1));
      expect(store.home.assignments.single.status, 'pending');
      expect(
        store.home.assignments.single.deadlineAt?.toUtc(),
        DateTime.utc(2026, 11, 15, 12),
      );
      expect(store.home.assignments.single.deadlineReadFailed, isFalse);

      // Prepare unsubmitted list state whose status remains identical afterward.
      workStatus = 0;
      await store.sync.syncDeepCheck();

      // 2. After 6h TTL expires (list unchanged), detail returns 403: keep
      // confirmed Nov 15 deadline trusted for reminders and avoid renewing cache.
      requests.clear();
      detailStatus = 403;
      detailBody = '没有此页面访问权限';
      now = now.add(const Duration(hours: 7));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(requests.where((p) => p == '/work/task:1'), hasLength(1));
      final retained = store.home.assignments.single;
      expect(retained.deadlineAt?.toUtc(), DateTime.utc(2026, 11, 15, 12));
      expect(retained.deadlineTrusted, isTrue);
      expect(retained.deadlineReadFailed, isFalse);
      expect(notifications.lastAssignments, hasLength(1));
      expect(
        CourseworkDeadline.resolve(
          notifications.lastAssignments.single,
          null,
        )?.at.toUtc(),
        DateTime.utc(2026, 11, 15, 12),
      );

      // 3. Next due poll at +4h (still < 6h watermark TTL, list unchanged) retries
      // detail once recovered instead of skipping for 6 hours.
      requests.clear();
      detailStatus = 200;
      detailBody = '截止时间：2026-11-16 20:00 <p class="status">待提交</p>';
      now = now.add(const Duration(hours: 4));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(requests.where((p) => p == '/work/task:1'), hasLength(1));
      expect(
        store.home.assignments.single.deadlineAt?.toUtc(),
        DateTime.utc(2026, 11, 16, 12),
      );
    },
  );

  for (final (status, body) in [
    (429, <String, Object>{'status': false, 'msg': 'too many requests'}),
    (429, <String, Object>{'status': false, 'msg': '请重新登录'}),
    (200, <String, Object>{'status': false, 'code': '9010', 'mes': '请输入验证码'}),
  ]) {
    test(
      'background login $status persists 4h backoff during session init and reauth',
      () async {
        for (final needsInit in [true, false]) {
          TestStorageSeeder.empty();
          final now = DateTime(2026, 11, 11, 10);
          var stage = 0;
          final dio = Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) async {
                  if (options.uri.path == '/v11/loginregister') {
                    handler.resolve(
                      Response(
                        requestOptions: options,
                        statusCode: status,
                        data: body,
                        headers: Headers.fromMap({
                          if (status == 429) 'retry-after': ['30'],
                        }),
                      ),
                    );
                    return;
                  }
                  if (options.uri.path == '/mycourse/backclazzdata' &&
                      !needsInit &&
                      stage++ == 0) {
                    handler.resolve(
                      Response(
                        requestOptions: options,
                        statusCode: 302,
                        data: '',
                        headers: Headers.fromMap({
                          'location': ['https://passport2.chaoxing.com/login'],
                        }),
                      ),
                    );
                    return;
                  }
                  throw StateError('unexpected ${options.uri.path}');
                },
              ),
            );
          final client = _ColdLoginClient(dio: dio, ready: !needsInit);
          final store = JournalTestHarness.createControllers(
            sessionStore: _MemorySessionStore(
              account: 'student',
              password: 'pw',
            ),
            notificationService: _RecordingNotificationService(),
            widgetSnapshotService: FakeWidgetSnapshotService(),
            chaoxingClient: client,
            clock: () => now,
          );
          addTearDown(store.dispose);
          await store.restoreSession();

          final result = await store.runBackgroundAutomaticCheck(
            BackgroundSyncTrigger.daytime,
          );
          final expected = now.add(const Duration(hours: 4));
          expect(result.success, isFalse);
          expect(result.nextTargetAt, expected);
          expect(
            store.sync.syncReport.issues.map((issue) => issue.kind),
            contains(
              status == 429
                  ? SyncIssueKind.rateLimited
                  : SyncIssueKind.verificationRequired,
            ),
          );
          final prefs = await SharedPreferences.getInstance();
          expect(
            prefs.getString('background_server_backoff_until_v1'),
            expected.toUtc().toIso8601String(),
          );
        }
      },
    );
  }

  test(
    'background 429 persists across restore and allows manual retry',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 60,
      );
      var now = DateTime(2026, 11, 11, 10);
      final client = _RestrictedClient(
        const SyncIssue(
          SyncIssueKind.rateLimited,
          '429',
          retryAfterSeconds: 30,
        ),
      );
      JournalControllers makeStore() => JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
      );
      final store = makeStore();
      addTearDown(store.dispose);
      await store.restoreSession();

      final first = await store.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      expect(first.nextTargetAt, DateTime(2026, 11, 11, 14));
      expect(client.calls, 1);

      now = DateTime(2026, 11, 11, 11);
      final restored = makeStore();
      addTearDown(restored.dispose);
      await restored.restoreSession();
      final blocked = await restored.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      expect(blocked.skipped, isTrue);
      expect(blocked.nextTargetAt, DateTime(2026, 11, 11, 14));
      expect(client.calls, 1);

      await restored.sync.syncAssignments();
      expect(client.calls, 2);
      now = DateTime(2026, 11, 11, 13);
      expect(await restored.sync.runDueAutoSync(now: now), isFalse);
      expect(client.calls, 2);

      now = DateTime(2026, 11, 11, 14);
      await restored.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(client.calls, 3);
    },
  );

  test('thrown 9010 holds daytime polling until the next morning', () async {
    await TestStorageSeeder.seedThroughRepositories(
      autoSyncIntervalMinutes: 60,
    );
    final client = _RestrictedClient(
      const SyncIssue(SyncIssueKind.verificationRequired, '9010'),
      throws: true,
    );
    final now = DateTime(2026, 11, 11, 21);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: client,
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    final result = await store.runBackgroundAutomaticCheck(
      BackgroundSyncTrigger.daytime,
    );
    expect(result.success, isFalse);
    expect(result.nextTargetAt, DateTime(2026, 11, 12, 8));
    final prefs = await SharedPreferences.getInstance();
    expect(
      DateTime.parse(
        prefs.getString('background_server_backoff_until_v1')!,
      ).toLocal(),
      DateTime(2026, 11, 12, 1),
    );
    expect(client.calls, 1);
  });

  test(
    'failed reminder write keeps old offsets and schedules unchanged',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        reminderOffsetsMinutes: const [1440],
      );
      final notificationService = _RecordingNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final callsBefore = notificationService.rescheduleCalls;
      final prefs = await SharedPreferences.getInstance();
      _installFailingStore(prefs, {'flutter.reminder_offsets_minutes'});
      await prefs.reload();

      await store.reminders.saveReminderRule([5]);

      expect(store.reminders.reminderOffsetsMinutes, [1440]);
      expect(notificationService.rescheduleCalls, callsBefore);
      expect(store.session.error, contains('提醒设置未能保存'));
      await prefs.reload();
      expect(prefs.getStringList('reminder_offsets_minutes'), ['1440']);
    },
  );

  test(
    'failed background interval write keeps old value in memory and on disk',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 30,
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      _installFailingStore(prefs, {
        'flutter.background_check_interval_minutes_v1',
      });
      await prefs.reload();

      await store.reminders.saveBackgroundCheckIntervalMinutes(120);

      expect(store.reminders.autoSyncIntervalMinutes, 240);
      expect(store.session.error, contains('后台检查设置未能保存'));
      await prefs.reload();
      expect(prefs.getInt('background_check_interval_minutes_v1'), 240);
    },
  );

  test(
    'sync timestamp mirror failures are visible and canonical report survives',
    () async {
      TestStorageSeeder.empty();
      final fixedNow = DateTime.utc(2026, 11, 20, 4);
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: fixedNow.add(const Duration(days: 2)))],
      ]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      _installFailingStore(prefs, {
        'flutter.sync_attempt_at',
        'flutter.sync_data_at',
      });
      await prefs.reload();
      expect(
        await prefs.setString('sync_attempt_at', 'probe'),
        isFalse,
        reason: 'failure injection must target the legacy attempt timestamp',
      );
      await prefs.reload();

      await store.sync.syncAssignments();

      expect(
        client.fetchCount,
        1,
        reason:
            'a failed legacy mirror must not discard a successful data read',
      );
      expect(store.home.findAssignment('cx:work:1:2:work-1'), isNotNull);
      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.sync.syncReport.lastDataSuccessAt, isNotNull);
      expect(store.sync.syncReport.lastFullSuccessAt, isNotNull);
      expect(
        store.sync.syncReport.issues,
        contains(
          predicate<SyncIssue>(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.stage == 'persistence',
          ),
        ),
      );
      expect(store.sync.syncReport.summary, contains('状态记录需要处理'));
      expect(store.session.error, contains('同步时间记录'));

      await prefs.reload();
      final persisted = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>,
      );
      expect(persisted.phase, SyncPhase.partial);
      expect(persisted.attemptedAt, isNotNull);
      expect(persisted.lastDataSuccessAt, isNotNull);
      expect(prefs.getString('sync_attempt_at'), isNull);
      expect(prefs.getString('sync_data_at'), isNull);

      final restored = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(restored.dispose);
      await restored.restoreSession();
      expect(restored.sync.syncReport.attemptedAt, persisted.attemptedAt);
      expect(
        restored.sync.syncReport.lastDataSuccessAt,
        persisted.lastDataSuccessAt,
      );
      expect(
        await restored.sync.runDueAutoSync(
          now: persisted.attemptedAt!.add(const Duration(minutes: 1)),
        ),
        isFalse,
        reason: 'cooldown falls back to the canonical report timestamp',
      );
    },
  );
  test(
    'manual schedule degradation warning is surfaced by the store',
    () async {
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _ManualScheduleWarningService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _QueuedChaoxingClient([[]]),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.session.error, contains('个人日程'));
      expect(store.session.error, contains('近似时间'));
    },
  );
  test(
    'startup reconciles a running report with a newer durable data timestamp',
    () async {
      final fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();
      final attempted = fixedNow.subtract(const Duration(minutes: 5));
      final dataSaved = fixedNow.subtract(const Duration(minutes: 2));
      await TestStorageSeeder.seedThroughRepositories(
        syncAttemptAt: attempted,
        syncDataAt: dataSaved,
        syncReport: SyncReport(
          phase: SyncPhase.running,
          attemptedAt: attempted,
          succeededCourses: 1,
        ),
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.sync.syncReport.attemptedAt, attempted);
      expect(store.sync.syncReport.lastDataSuccessAt, dataSaved);
      expect(
        store.sync.syncReport.issues,
        contains(
          predicate<SyncIssue>(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.stage == 'persistence',
          ),
        ),
      );
    },
  );

  test(
    'corrupt sync report is recovered as partial when journal has data',
    () async {
      final fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();
      TestStorageSeeder.seedRaw({'sync_report_v1': '{broken-json'});
      final repository = LocalAssignmentRepository(clock: () => fixedNow);
      final savedAt = fixedNow.subtract(const Duration(minutes: 3));
      await repository.mergeAndSave([
        _assignment(deadlineAt: fixedNow.add(const Duration(days: 2))),
      ]);
      final durable = await repository.lastSyncAt();
      expect(durable, isNotNull);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.sync.syncReport.lastDataSuccessAt, durable);
      expect(store.sync.syncReport.lastFullSuccessAt, durable);
      expect(
        store.sync.syncReport.issues,
        contains(
          predicate<SyncIssue>(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.stage == 'persistence',
          ),
        ),
      );
      expect(store.session.error, contains('同步记录恢复未完成'));
      expect(savedAt.isBefore(durable!), isTrue);
    },
  );

  test(
    'corrupt report recovers partial-sync data timestamp and persists repaired report',
    () async {
      final fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();
      final attempted = fixedNow.subtract(const Duration(minutes: 4));
      final dataSaved = fixedNow.subtract(const Duration(minutes: 2));
      TestStorageSeeder.seedRaw({
        'sync_attempt_at': attempted.toUtc().toIso8601String(),
        'sync_data_at': dataSaved.toUtc().toIso8601String(),
        'sync_report_v1': '{broken-json',
      });
      final repository = LocalAssignmentRepository(clock: () => fixedNow);
      await repository.mergeAndSave([
        _assignment(deadlineAt: fixedNow.add(const Duration(days: 2))),
      ], completeSync: false);
      expect(
        await repository.lastSyncAt(),
        isNull,
        reason:
            'a partial course sync must not advance the full-sync timestamp',
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.sync.syncReport.attemptedAt, attempted);
      expect(store.sync.syncReport.lastDataSuccessAt, dataSaved);
      expect(
        store.sync.syncReport.lastFullSuccessAt,
        isNull,
        reason: 'the data mirror must not be promoted to a full sync',
      );
      expect(store.session.error, contains('同步记录恢复未完成'));
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final repaired = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>,
      );
      expect(repaired.phase, SyncPhase.partial);
      expect(repaired.lastDataSuccessAt, dataSaved);
      expect(repaired.lastFullSuccessAt, isNull);
    },
  );

  test(
    'newer durable full-sync timestamp downgrades stale success report and persists repair',
    () async {
      final fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();
      final previous = fixedNow.subtract(const Duration(days: 1));
      await TestStorageSeeder.seedThroughRepositories(
        syncAttemptAt: previous,
        syncDataAt: previous,
        syncReport: SyncReport(
          phase: SyncPhase.success,
          attemptedAt: previous,
          lastDataSuccessAt: previous,
          lastFullSuccessAt: previous,
          succeededCourses: 1,
        ),
      );
      final repository = LocalAssignmentRepository(clock: () => fixedNow);
      await repository.mergeAndSave([
        _assignment(deadlineAt: fixedNow.add(const Duration(days: 2))),
      ]);
      final durable = await repository.lastSyncAt();
      expect(durable, isNotNull);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      expect(
        store.sync.syncReport.phase,
        SyncPhase.partial,
        reason: 'the repository advanced after the last durable success report',
      );
      expect(store.sync.syncReport.lastFullSuccessAt, durable);
      expect(
        store.sync.syncReport.issues,
        contains(
          predicate<SyncIssue>(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.stage == 'persistence',
          ),
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final repaired = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>,
      );
      expect(repaired.phase, SyncPhase.partial);
      expect(repaired.lastFullSuccessAt, durable);
    },
  );

  test(
    'failed running-report write retains the new attempt timestamp',
    () async {
      final fixedNow = DateTime.utc(2026, 11, 20, 4).toLocal();
      final previousAttempt = fixedNow.subtract(const Duration(days: 1));
      await TestStorageSeeder.seedThroughRepositories(
        syncAttemptAt: previousAttempt,
        syncReport: SyncReport(
          phase: SyncPhase.success,
          attemptedAt: previousAttempt,
          lastDataSuccessAt: previousAttempt,
          lastFullSuccessAt: previousAttempt,
        ),
      );
      final client = _QueuedChaoxingClient([[]]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      _installRunningReportFailure(prefs);

      await store.sync.syncAssignments();

      expect(
        client.fetchCount,
        0,
        reason:
            'the initial running report must be durable before network work',
      );
      expect(store.sync.syncReport.phase, SyncPhase.failed);
      expect(store.sync.syncReport.attemptedAt, isNotNull);
      expect(
        store.sync.syncReport.attemptedAt!.isAfter(previousAttempt),
        isTrue,
        reason: 'a failed report write must not restore the previous attempt',
      );
      expect(store.session.error, contains('同步结果未能保存'));
      await prefs.reload();
      final persisted = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>,
      );
      expect(persisted.phase, SyncPhase.failed);
      expect(persisted.attemptedAt, store.sync.syncReport.attemptedAt);
    },
  );
  test(
    'failed final report write recovers saved data as partial after restart',
    () async {
      TestStorageSeeder.empty();
      final fixedNow = DateTime.utc(2026, 11, 20, 4);
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: fixedNow.add(const Duration(days: 2)))],
      ]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => fixedNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      _installFinalReportFailure(prefs);

      await store.sync.syncAssignments();

      expect(client.fetchCount, 1);
      expect(
        store.home.findAssignment('cx:work:1:2:work-1'),
        isNotNull,
        reason: 'the successfully persisted journal remains available',
      );
      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.session.error, contains('同步结果记录未能保存'));
      await prefs.reload();
      final durableReport =
          jsonDecode(prefs.getString('sync_report_v1')!)
              as Map<String, dynamic>;
      expect(
        durableReport['phase'],
        'running',
        reason: 'the failed final write must not be represented as committed',
      );

      final restored = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(restored.dispose);
      await restored.restoreSession();

      expect(restored.home.findAssignment('cx:work:1:2:work-1'), isNotNull);
      expect(restored.sync.syncReport.phase, SyncPhase.partial);
      expect(restored.sync.syncReport.lastDataSuccessAt, isNotNull);
      expect(
        restored.sync.syncReport.lastFullSuccessAt,
        isNotNull,
        reason: 'the repository timestamp proves the full data commit',
      );
      expect(
        restored.sync.syncReport.issues,
        contains(
          predicate<SyncIssue>(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.stage == 'persistence',
          ),
        ),
      );
    },
  );

  test(
    'cold restore purges retired sweep keys once without a warning',
    () async {
      const legacyValues = {
        'historical_sweep_state_v1': '{broken-json',
        'historical_sweep_state_v1_recovery_backup': 'older invalid state',
        'historical_sweep_state_v1_recovery_backups': 'older invalid history',
      };
      TestStorageSeeder.seedRaw(legacyValues);
      final prefs = await SharedPreferences.getInstance();
      final platform = _RecordingPreferenceRemovals({
        for (final entry in legacyValues.entries)
          'flutter.${entry.key}': entry.value,
      });
      SharedPreferencesStorePlatform.instance = platform;

      for (var launch = 0; launch < 2; launch++) {
        final repository = LocalAssignmentRepository();
        final store = JournalTestHarness.createControllers(
          sessionStore: _MemorySessionStore(account: 'student'),
          repository: repository,
          notificationService: _RecordingNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        await prefs.reload();

        expect(
          prefs.getKeys().intersection(legacyValues.keys.toSet()),
          isEmpty,
        );
        expect(repository.recoveryWarning, isNull);
        expect(store.session.error ?? '', isNot(contains('往期')));
        expect(
          platform.removed.where(
            (key) => legacyValues.keys.any(
              (legacyKey) => key == 'flutter.$legacyKey',
            ),
          ),
          unorderedEquals(
            launch == 0
                ? legacyValues.keys.map((key) => 'flutter.$key')
                : const <String>[],
          ),
        );
        platform.removed.clear();
      }
    },
  );

  for (final legacyScope in [
    'historicalSweep',
    '往期巡检',
    '',
    'unknown_future',
    null,
  ]) {
    test(
      'restores legacy report scope ${jsonEncode(legacyScope)} as all',
      () async {
        TestStorageSeeder.seedRaw({
          'sync_report_v1': jsonEncode({
            'phase': 'success',
            if (legacyScope != null) 'syncScope': legacyScope,
          }),
        });
        final store = JournalTestHarness.createControllers(
          sessionStore: _MemorySessionStore(account: 'student'),
          notificationService: _RecordingNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        expect(store.sync.syncReport.syncScope, AssignmentSyncScope.all);
        expect(store.sync.syncReport.phase, SyncPhase.success);
        expect(store.session.error ?? '', isNot(contains('同步记录恢复未完成')));
      },
    );
  }

  group('Phase 3D current-course background sync', () {
    test(
      'daytime polling and unidentified notification signals read current courses only',
      () async {
        TestStorageSeeder.empty();
        var clockNow = DateTime(2026, 11, 20, 11, 0);
        final requestedCourses = <String>[];
        final courseRequestIds = <String>[];

        final catalogPayload = [
          {
            'courseId': '0',
            'clazzId': '10',
            'courseName': '本学期课程',
            'folderName': '2026年秋',
          },
          {
            'courseId': '1',
            'clazzId': '10',
            'courseName': '往期课1',
            'folderName': '2025年秋',
          },
          {
            'courseId': '2',
            'clazzId': '10',
            'courseName': '往期课2',
            'folderName': '2025年秋',
          },
          {
            'courseId': '3',
            'clazzId': '10',
            'courseName': '往期课3',
            'folderName': '2025年秋',
          },
          {
            'courseId': '4',
            'clazzId': '10',
            'courseName': '往期课4',
            'folderName': '2025年秋',
          },
          {
            'courseId': '5',
            'clazzId': '10',
            'courseName': '往期课5',
            'folderName': '2025年秋',
          },
          {
            'courseId': '9',
            'clazzId': '10',
            'courseName': '未关注往期',
            'folderName': '2025年秋',
          },
        ];

        final dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (o, h) {
                final path = o.uri.path;
                if (path == '/mycourse/backclazzdata') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: {'courses': catalogPayload},
                    ),
                  );
                  return;
                }
                final cid =
                    o.uri.queryParameters['courseId'] ??
                    o.uri.queryParameters['courseid'];
                if (cid != null) courseRequestIds.add(cid);
                if (path == '/visit/stucoursemiddle') {
                  requestedCourses.add('$cid:10');
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: '<input id="workEnc" value="w">',
                    ),
                  );
                  return;
                }
                if (path == '/mooc2/work/list') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: '<div>暂无作业</div>',
                    ),
                  );
                  return;
                }
                if (path == '/phone/moocAnalysis/examList') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data:
                          '<div class="ybox"><p class="blankTips">您好，本课程下暂未收到考试</p></div>',
                    ),
                  );
                  return;
                }
                if (path == '/exam-ans/exam/test/examcode/examlist') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data:
                          '<table class="dataTable"><tr><th>考试名称</th><th>作答状态</th></tr></table><script>page.showPage(0/12+1,Math.ceil(0/12));</script>',
                    ),
                  );
                  return;
                }
                if (path == '/pc/notice/getNoticeList') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: {'status': true},
                    ),
                  );
                  return;
                }
                throw StateError('unexpected $path');
              },
            ),
          );

        final repo = LocalAssignmentRepository();
        await repo.activateAccount('student');
        await repo.saveCourses([
          for (final row in catalogPayload)
            CourseRef(
              courseId: row['courseId']!,
              clazzId: row['clazzId']!,
              name: row['courseName']!,
              folderName: row['folderName'],
            ),
        ], account: 'student');
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('unfollowed_courses', ['9:10']);

        final client = _ScopedAutoSyncClient(
          dio: dio,
          enableClassroomTasks: false,
          wait: (_) async {},
        );
        final store = JournalTestHarness.createControllers(
          repository: repo,
          sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
          notificationService: _RecordingNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
          chaoxingClient: client,
          clock: () => clockNow,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        expect(
          store.home.termCatalog.entryFor('1:10')?.state,
          CourseCatalogState.archived,
        );

        // Unidentified notification signals use the same current-course scope.
        await store.reminders.saveNotificationListenerEnabled(true);
        final signalRes = await store.runBackgroundAutomaticCheck(
          BackgroundSyncTrigger.notificationSignal,
        );
        expect(signalRes.success, isTrue);
        expect(requestedCourses, ['0:10']);

        expect(courseRequestIds.toSet(), {'0'});
        for (final elapsed in [5, 24, 25]) {
          requestedCourses.clear();
          courseRequestIds.clear();
          clockNow = clockNow.add(Duration(hours: elapsed));
          final result = await store.runBackgroundAutomaticCheck(
            BackgroundSyncTrigger.daytime,
          );
          expect(result.success, isTrue);
          expect(result.skipped, isFalse);
          expect(requestedCourses, ['0:10']);
          expect(courseRequestIds.toSet(), {'0'});
          expect(store.sync.syncReport.syncScope, AssignmentSyncScope.current);
          expect(store.sync.syncReport.lastFullSuccessAt, isNull);
          expect(store.sync.syncReport.lastCurrentSuccessAt, isNotNull);
          expect(store.sync.syncReport.attemptedAt, clockNow);
        }
      },
    );
  });

  test(
    'app version upgrade triggers one automatic foreground refresh even when background polling is off',
    () async {
      final now = DateTime(2026, 12, 6, 21, 0);
      final staleReport = SyncReport(
        phase: SyncPhase.failed,
        attemptedAt: now.subtract(const Duration(seconds: 30)),
        lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
        issues: const [SyncIssue(SyncIssueKind.network, 'timeout')],
      );
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 173,
        syncReport: staleReport,
      );
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: now.add(const Duration(days: 1)))],
        [_assignment(deadlineAt: now.add(const Duration(days: 2)))],
      ]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final ranFirst = await store.sync.runDueAutoSync(now: now);
      expect(ranFirst, isTrue);
      expect(client.fetchCount, 1);
      expect(store.sync.syncReport.phase, SyncPhase.success);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('last_launched_app_version_code_v1'), 174);

      // Reopening the same version does not trigger another unscheduled refresh.
      final reopened = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now.add(const Duration(minutes: 1)),
        appVersionCode: 174,
      );
      addTearDown(reopened.dispose);
      await reopened.restoreSession();
      expect(
        await reopened.sync.runDueAutoSync(
          now: now.add(const Duration(minutes: 1)),
        ),
        isFalse,
      );
      expect(client.fetchCount, 1);
    },
  );

  test(
    'pure network failure retries automatically on foreground launch after 2 minutes but never retries auth or verification errors',
    () async {
      var now = DateTime(2026, 12, 6, 21, 0);
      final networkReport = SyncReport(
        phase: SyncPhase.failed,
        attemptedAt: now.subtract(const Duration(minutes: 1)),
        lastDataSuccessAt: now.subtract(const Duration(hours: 3)),
        issues: const [SyncIssue(SyncIssueKind.network, 'offline')],
      );
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 174,
        syncReport: networkReport,
      );
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: now.add(const Duration(days: 1)))],
      ]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // Only 1 minute since last failed attempt: still cooling down.
      expect(await store.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 0);

      // After 2+ minutes since the pure network failure, foreground auto-retries.
      now = now.add(const Duration(minutes: 2));
      expect(await store.sync.runDueAutoSync(now: now), isTrue);
      expect(client.fetchCount, 1);
      expect(store.sync.syncReport.phase, SyncPhase.success);

      // Verification required must never auto-retry even across an app upgrade.
      final verifyReport = SyncReport(
        phase: SyncPhase.failed,
        attemptedAt: now.subtract(const Duration(minutes: 10)),
        lastDataSuccessAt: now.subtract(const Duration(hours: 3)),
        issues: const [SyncIssue(SyncIssueKind.verificationRequired, '9010')],
      );
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 174,
        syncReport: verifyReport,
      );
      final blockedStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 175,
      );
      addTearDown(blockedStore.dispose);
      await blockedStore.restoreSession();
      expect(await blockedStore.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 1);
      final blockedPrefs = await SharedPreferences.getInstance();
      expect(blockedPrefs.getInt('last_launched_app_version_code_v1'), 174);
    },
  );

  test(
    'post-upgrade and pure-network foreground recovery run during 00:00-08:00 and keep upgrade trigger when lease is denied',
    () async {
      final lateNight = DateTime(2026, 12, 7, 2, 15);
      final staleReport = SyncReport(
        phase: SyncPhase.failed,
        attemptedAt: lateNight.subtract(const Duration(minutes: 10)),
        lastDataSuccessAt: lateNight.subtract(const Duration(hours: 6)),
        issues: const [SyncIssue(SyncIssueKind.network, 'offline')],
      );
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 173,
        syncReport: staleReport,
      );
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: lateNight.add(const Duration(days: 1)))],
        [_assignment(deadlineAt: lateNight.add(const Duration(days: 2)))],
      ]);
      final gateway = _ToggleLeaseGateway(allowAcquire: false);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
        chaoxingClient: client,
        clock: () => lateNight,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // Lease denied: upgrade trigger must not be consumed and version marker stays at 173.
      await store.sync.runDueAutoSync(now: lateNight);
      expect(client.fetchCount, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('last_launched_app_version_code_v1'), 173);

      // Once lease is available, 02:15 AM post-upgrade refresh bypasses daytime window and stamps 174.
      gateway.allowAcquire = true;
      expect(await store.sync.runDueAutoSync(now: lateNight), isTrue);
      expect(client.fetchCount, 1);
      expect(store.sync.syncReport.phase, SyncPhase.success);
      expect(prefs.getInt('last_launched_app_version_code_v1'), 174);

      // Pure-network foreground retry also runs during 00:00-08:00 after cooldown.
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 174,
        syncReport: staleReport,
      );
      final retryStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => lateNight,
        appVersionCode: 174,
      );
      addTearDown(retryStore.dispose);
      await retryStore.restoreSession();
      expect(await retryStore.sync.runDueAutoSync(now: lateNight), isTrue);
      expect(client.fetchCount, 2);
      expect(retryStore.sync.syncReport.phase, SyncPhase.success);
    },
  );

  test(
    'fresh install first login stamps app version so second launch on same version does not misdetect upgrade',
    () async {
      TestStorageSeeder.autoSyncDisabled();
      final now = DateTime(2026, 12, 6, 15, 0);
      final sessionStore = _MutableMemorySessionStore();
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: now.add(const Duration(days: 2)))],
        [_assignment(deadlineAt: now.add(const Duration(days: 3)))],
      ]);
      final first = JournalTestHarness.createControllers(
        sessionStore: sessionStore,
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(first.dispose);
      await first.restoreSession();
      await first.session.loginChaoxing(
        account: 'student',
        password: 'pw',
        agreementAccepted: true,
      );
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('last_launched_app_version_code_v1'), 174);
      final fetchesAfterLogin = client.fetchCount;

      final second = JournalTestHarness.createControllers(
        sessionStore: sessionStore,
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now.add(const Duration(minutes: 5)),
        appVersionCode: 174,
      );
      addTearDown(second.dispose);
      await second.restoreSession();
      expect(
        await second.sync.runDueAutoSync(
          now: now.add(const Duration(minutes: 5)),
        ),
        isFalse,
      );
      expect(client.fetchCount, fetchesAfterLogin);
    },
  );

  test(
    'authExpired, active server backoff, and interrupted running report do not trigger pure-network auto retry',
    () async {
      final now = DateTime(2026, 12, 6, 16, 0);
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: now.add(const Duration(days: 1)))],
      ]);

      // 1. authExpired must never auto-retry.
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 174,
        syncReport: SyncReport(
          phase: SyncPhase.failed,
          attemptedAt: now.subtract(const Duration(minutes: 10)),
          lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
          issues: const [SyncIssue(SyncIssueKind.authExpired, 'expired')],
        ),
      );
      final authStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 175,
      );
      addTearDown(authStore.dispose);
      await authStore.restoreSession();
      expect(await authStore.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 0);
      final authPrefs = await SharedPreferences.getInstance();
      expect(authPrefs.getInt('last_launched_app_version_code_v1'), 174);

      // 2. Active server backoff blocks both upgrade and pure-network auto-retry.
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 173,
        serverBackoffUntil: now.add(const Duration(hours: 2)),
        syncReport: SyncReport(
          phase: SyncPhase.failed,
          attemptedAt: now.subtract(const Duration(minutes: 10)),
          lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
          issues: const [SyncIssue(SyncIssueKind.network, 'offline')],
        ),
      );
      final backoffStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(backoffStore.dispose);
      await backoffStore.restoreSession();
      expect(await backoffStore.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 0);

      // 3. Interrupted running report deserialized with synthetic network issue must not auto-retry.
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 174,
        syncReport: SyncReport(
          phase: SyncPhase.running,
          attemptedAt: now.subtract(const Duration(minutes: 10)),
          lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
        ),
      );
      final interruptedStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(interruptedStore.dispose);
      await interruptedStore.restoreSession();
      expect(
        interruptedStore.sync.syncReport.issues.single.message,
        SyncReport.interruptedSyncMessage,
      );
      expect(await interruptedStore.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 0);
    },
  );

  test(
    'account logout clears pending upgrade flag and blocks stale upgrade refresh',
    () async {
      final now = DateTime(2026, 12, 6, 16, 0);
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 173,
        syncReport: SyncReport(
          phase: SyncPhase.failed,
          attemptedAt: now.subtract(const Duration(minutes: 10)),
          lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
          issues: const [SyncIssue(SyncIssueKind.network, 'offline')],
        ),
      );
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: now.add(const Duration(days: 1)))],
      ]);
      final store = JournalTestHarness.createControllers(
        sessionStore: _MutableMemorySessionStore(
          account: 'student',
          password: 'pw',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.session.logout();
      expect(store.session.isAuthenticated, isFalse);
      expect(await store.sync.runDueAutoSync(now: now), isFalse);
      expect(client.fetchCount, 0);
    },
  );

  test(
    'scheduled foreground sync crossing midnight while awaiting lease is blocked by execution clock',
    () async {
      var clockNow = DateTime(2026, 12, 6, 23, 59);
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 60,
        lastLaunchedAppVersionCode: 174,
      );
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: clockNow.add(const Duration(days: 1)))],
      ]);
      final gateway = _ToggleLeaseGateway(
        allowAcquire: true,
        onAcquire: () => clockNow = DateTime(2026, 12, 7, 0, 1),
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
        chaoxingClient: client,
        clock: () => clockNow,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      expect(
        await store.sync.runDueAutoSync(now: DateTime(2026, 12, 6, 23, 59)),
        isFalse,
      );
      expect(client.fetchCount, 0);
    },
  );

  test(
    'upgrade refresh blocked mid-flight by 9010 verificationRequired does not stamp new app version',
    () async {
      final now = DateTime(2026, 12, 6, 16, 0);
      await TestStorageSeeder.seedThroughRepositories(
        autoSyncIntervalMinutes: 0,
        lastLaunchedAppVersionCode: 173,
        syncReport: SyncReport(
          phase: SyncPhase.failed,
          attemptedAt: now.subtract(const Duration(minutes: 10)),
          lastDataSuccessAt: now.subtract(const Duration(hours: 2)),
          issues: const [SyncIssue(SyncIssueKind.network, 'offline')],
        ),
      );
      final client = _RestrictedClient(
        const SyncIssue(SyncIssueKind.verificationRequired, '需要滑块验证 9010'),
        throws: true,
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
        appVersionCode: 174,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      expect(await store.sync.runDueAutoSync(now: now), isFalse);
      expect(client.calls, 1);
      expect(
        store.sync.syncReport.issues.map((i) => i.kind),
        contains(SyncIssueKind.verificationRequired),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('last_launched_app_version_code_v1'), 173);
    },
  );

  test(
    'automatic parallel refresh keeps 5h59m59s vs 6h00m00s formal detail TTL without renewing TTL',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime(2026, 11, 11, 10, 0, 0);
      final requests = <String>[];
      final dio = _formalSyncDio(
        [for (var i = 1; i <= 5; i++) _formalCourse('$i')],
        (request) async {
          if (request.uri.path == '/mooc-ans/work/api/task') {
            return (
              200,
              _formalWorkList(request, dated: false),
              const <String, List<String>>{},
            );
          }
          return (
            200,
            '截止时间：2026-11-15 20:00 <p class="status">待提交</p>',
            const <String, List<String>>{},
          );
        },
        requests,
      );
      final store = _formalSyncStore(dio, () => now);
      addTearDown(store.dispose);
      await store.restoreSession();

      // Seed via automatic sync at 10:00.
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      expect(requests.where((p) => p.startsWith('/work/task')), hasLength(5));

      // At +5h59m59s, automatic refresh reuses all 5 formal details and must NOT renew TTL.
      requests.clear();
      now = now.add(const Duration(hours: 5, minutes: 59, seconds: 59));
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      expect(requests.where((p) => p.startsWith('/work/task')), isEmpty);

      // One second later (+6h00m00s from 10:00), watermark expires and re-reads all 5 details.
      requests.clear();
      now = now.add(const Duration(seconds: 1));
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      expect(requests.where((p) => p.startsWith('/work/task')), hasLength(5));
    },
  );

  test(
    'automatic parallel refresh isolates detail 401 while formal list 401 triggers single reauth and stops queued requests',
    () async {
      // Part A: detail 401 keeps list rows, stops queued details, and does not re-login.
      TestStorageSeeder.empty();
      final now = DateTime(2026, 11, 11, 10);
      final detailRequests = <String>[];
      var detail401Count = 0;
      final dioA = _formalSyncDio(
        [for (var i = 1; i <= 5; i++) _formalCourse('$i')],
        (request) async {
          if (request.uri.path == '/mooc-ans/work/api/task') {
            return (
              200,
              _formalWorkList(request, dated: false),
              const <String, List<String>>{},
            );
          }
          detailRequests.add(request.uri.queryParameters['courseId']!);
          if (request.uri.queryParameters['courseId'] == '1') {
            detail401Count++;
            return (401, 'unauthorized', const <String, List<String>>{});
          }
          return (
            200,
            '截止时间：2026-11-15 20:00 <p class="status">待提交</p>',
            const <String, List<String>>{},
          );
        },
        <String>[],
      );
      final storeA = _formalSyncStore(dioA, () => now);
      addTearDown(storeA.dispose);
      await storeA.restoreSession();
      await storeA.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(detail401Count, 1);
      expect(detailRequests, ['1']); // Course 0 serial blocked courses 2..5
      expect(
        storeA.sync.syncReport.issues.any(
          (i) => i.kind == SyncIssueKind.authExpired,
        ),
        isTrue,
      );

      // Part B: formal list 401 in concurrent courses triggers single re-login and stops queued 4th course.
      TestStorageSeeder.empty();
      var failCourse2List = true;
      final waveStarted = Completer<void>();
      final gate = Completer<void>();
      final listCourses = <String>[];
      final dioB = _formalSyncDio(
        [for (var i = 1; i <= 5; i++) _formalCourse('$i')],
        (request) async {
          if (request.uri.path == '/mooc-ans/work/api/task') {
            final cid = request.uri.queryParameters['courseId']!;
            listCourses.add(cid);
            if (failCourse2List && cid != '1') {
              if (listCourses.length == 4 && !waveStarted.isCompleted) {
                waveStarted.complete();
              }
              await gate.future;
              if (cid == '2') {
                return (401, 'unauthorized', const <String, List<String>>{});
              }
            }
            return (
              200,
              _formalWorkList(request, dated: true),
              const <String, List<String>>{},
            );
          }
          return (
            200,
            '截止时间：2026-11-15 20:00 <p class="status">待提交</p>',
            const <String, List<String>>{},
          );
        },
        <String>[],
      );
      final clientB = _ReauthCountingAutoClient(
        dio: dioB,
        clock: () => now,
        onLogin: () {
          failCourse2List = false;
        },
      );
      final storeB = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(
          account: 'student',
          password: 'pw',
        ),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: clientB,
        clock: () => now,
      );
      addTearDown(storeB.dispose);
      await storeB.restoreSession();
      final bgFuture = storeB.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      await waveStarted.future.timeout(const Duration(seconds: 2));
      await pumpEventQueue(times: 10);
      expect(listCourses, ['1', '2', '3', '4']); // Course 5 queued, not sent
      gate.complete();
      final res = await bgFuture;
      expect(res.success, isTrue);
      expect(clientB.loginCalls, 1);
    },
  );
}

class _ReauthCountingAutoClient extends ChaoxingLocalClient {
  _ReauthCountingAutoClient({
    required super.dio,
    required super.clock,
    required this.onLogin,
  }) : super(enableClassroomTasks: false, enableExams: false);

  final void Function() onLogin;
  int loginCalls = 0;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    loginCalls++;
    onLogin();
    return const ChaoxingLoginResult(success: true, displayName: '张同学');
  }
}

class _MutableMemorySessionStore extends SecureSessionStore {
  _MutableMemorySessionStore({String? account, String? password})
    : _account = account,
      _password = password;

  String? _account;
  String? _password;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    _account = account;
    _password = password;
  }

  @override
  Future<String?> readChaoxingAccount() async => _account;

  @override
  Future<String?> readChaoxingPassword() async => _password;

  @override
  Future<String?> readChaoxingDisplayName() async => null;

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;

  @override
  Future<void> clearWebSession() async {}

  @override
  Future<void> clearAuthentication() async {
    _account = null;
    _password = null;
  }

  @override
  Future<void> clear() async {
    _account = null;
    _password = null;
  }
}

class _ToggleLeaseGateway extends BackgroundReminderGateway {
  _ToggleLeaseGateway({required this.allowAcquire, this.onAcquire});

  bool allowAcquire;
  final void Function()? onAcquire;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<int> ensureActiveAccount(String accountHash) async => 1;

  @override
  Future<int> clearActiveAccount(
    String accountHash, {
    required int expectedSessionEpoch,
  }) async => 2;

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      true;

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {}

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {}

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async => const BackgroundReminderHealth(
    backgroundEnabled: false,
    intervalMinutes: 240,
    newAssignmentReminderEnabled: false,
    notificationListenerEnabled: false,
    notificationListenerGranted: false,
    nextCheckAt: null,
    pendingNewCount: 0,
    pendingDeadlineCount: 0,
    baselineCompleted: false,
    pendingSignalCount: 0,
    migrationPending: false,
    lastFailure: null,
  );

  @override
  Future<bool> acquireWriteLease(String owner) async => true;

  @override
  Future<void> releaseWriteLease(String owner) async {}

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async {
    onAcquire?.call();
    return SyncLeaseResult(
      acquired: allowAcquire,
      waited: false,
      lastAttemptAt: null,
      lastFullSuccessAt: null,
    );
  }

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}
}

Map<String, String> _formalCourse(String id) => {
  'courseId': id,
  'clazzId': '10',
  'courseName': '课程$id',
  'folderName': '2026年秋',
};

Map<String, Object> _formalWorkList(
  RequestOptions request, {
  bool dated = false,
}) {
  final id = request.uri.queryParameters['courseId'];
  return {
    'status': true,
    'total': 1,
    'data': [
      {
        'title': '作业$id',
        'stuStatus': 0,
        'endTime': dated
            ? DateTime.utc(2026, 11, 18, 12).millisecondsSinceEpoch
            : 0,
        'taskUrl':
            'https://mooc1.chaoxing.com/work/task?workId=a&courseId=$id&classId=10',
      },
    ],
  };
}

Dio _formalSyncDio(
  List<Map<String, String>> courses,
  Future<(int, Object, Map<String, List<String>>)> Function(RequestOptions)
  work,
  List<String> requests,
) => Dio()
  ..interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final path = options.uri.path;
        final id =
            options.uri.queryParameters['courseId'] ??
            options.uri.queryParameters['courseid'];
        requests.add('$path:$id');
        final (status, body, headers) = switch (path) {
          '/mycourse/backclazzdata' => (
            200,
            {'courses': courses},
            const <String, List<String>>{},
          ),
          '/visit/stucoursemiddle' => (
            200,
            '<script src="/mooc2-ans-vue/app.js"></script>',
            const <String, List<String>>{},
          ),
          '/mooc2-ans/coursemanagev3/stu-base-info' => (
            200,
            {'status': true},
            const <String, List<String>>{},
          ),
          '/mooc-ans/work/api/task' || '/work/task' => await work(options),
          _ => (404, '', const <String, List<String>>{}),
        };
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: status,
            data: body,
            headers: Headers.fromMap(headers),
          ),
        );
      },
    ),
  );

JournalControllers _formalSyncStore(
  Dio dio,
  DateTime Function() clock, {
  List<Duration>? waits,
  bool enableClassroomTasks = false,
}) => JournalTestHarness.createControllers(
  sessionStore: _MemorySessionStore(account: 'student'),
  notificationService: _RecordingNotificationService(),
  widgetSnapshotService: FakeWidgetSnapshotService(),
  chaoxingClient: _ScopedAutoSyncClient(
    dio: dio,
    enableClassroomTasks: enableClassroomTasks,
    enableExams: false,
    clock: clock,
    wait: (delay) async {
      waits?.add(delay);
    },
  ),
  clock: clock,
);

Assignment _assignment({required DateTime deadlineAt}) {
  return Assignment(
    id: 'cx:work:1:2:work-1',
    courseName: '大学英语',
    title: '章节作业',
    deadlineAt: deadlineAt,
    requirementsText: '完成后提交',
    status: 'pending',
    lastSyncedAt: DateTime(2026, 5, 6, 8),
  );
}

class _QueuedChaoxingClient extends ChaoxingLocalClient {
  _QueuedChaoxingClient(this.responses);

  final List<List<Assignment>> responses;
  int fetchCount = 0;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(success: true);
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    final index = fetchCount++;
    return responses[index];
  }
}

class _RecordingNotificationService extends LocalNotificationService {
  @override
  Future<void> cancelPrivateSchedules() async {}
  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> items,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}

  List<Assignment> lastAssignments = [];
  int rescheduleCalls = 0;

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {
    rescheduleCalls++;
    lastAssignments = List.of(assignments);
  }
}

class _ManualScheduleWarningService extends _RecordingNotificationService {
  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {
    lastWarning = '精确提醒不可用，个人日程已改为系统允许的近似时间提醒';
  }
}

class _MemorySessionStore extends SecureSessionStore {
  _MemorySessionStore({this.account, this.password});

  final String? account;
  final String? password;

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingDisplayName() async => null;

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;

  @override
  Future<String?> readChaoxingPassword() async => password;
}

class _PartialClient extends ChaoxingLocalClient {
  int calls = 0;
  @override
  Future<List<Assignment>> fetchAssignments() async {
    calls++;
    lastSyncWarning = '部分课程未读取';
    return [];
  }
}

class _RestrictedClient extends ChaoxingLocalClient {
  _RestrictedClient(this.issue, {this.throws = false});

  final SyncIssue issue;
  final bool throws;
  int calls = 0;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<List<Assignment>> fetchAssignments() async {
    calls++;
    if (throws) throw SyncReadException(issue);
    issues = [issue];
    lastSyncWarning = issue.message;
    return [_assignment(deadlineAt: DateTime(2026, 11, 14, 12))];
  }
}

class _OfflineClient extends ChaoxingLocalClient {
  @override
  bool get needsSessionInitialization => false;
  int logins = 0;
  @override
  Future<List<Assignment>> fetchAssignments() async =>
      throw StateError('Connection timeout');
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    logins++;
    return const ChaoxingLoginResult(success: true);
  }
}

void _installFailingStore(SharedPreferences prefs, Set<String> failingKeys) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
  };
  SharedPreferencesStorePlatform.instance = _FailSelectedWrites(
    values,
    failingKeys,
  );
}

void _installRunningReportFailure(SharedPreferences prefs) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
  };
  SharedPreferencesStorePlatform.instance = _FailRunningReportStore(values);
}

void _installFinalReportFailure(SharedPreferences prefs) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
  };
  SharedPreferencesStorePlatform.instance = _FailFinalReportStore(values);
}

class _FailRunningReportStore extends InMemorySharedPreferencesStore {
  _FailRunningReportStore(super.data) : super.withData();

  bool _failedRunningWrite = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (!_failedRunningWrite &&
        key == 'flutter.sync_report_v1' &&
        value is String &&
        jsonDecode(value)['phase'] == 'running') {
      _failedRunningWrite = true;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _FailFinalReportStore extends InMemorySharedPreferencesStore {
  _FailFinalReportStore(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.sync_report_v1' &&
        value is String &&
        jsonDecode(value)['phase'] != 'running') {
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

class _FailSelectedWrites extends InMemorySharedPreferencesStore {
  _FailSelectedWrites(super.data, this.failingKeys) : super.withData();

  final Set<String> failingKeys;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failingKeys.contains(key)) return false;
    return super.setValue(valueType, key, value);
  }
}

class _RecordingPreferenceRemovals extends InMemorySharedPreferencesStore {
  _RecordingPreferenceRemovals(super.data) : super.withData();

  final removed = <String>[];

  @override
  Future<bool> remove(String key) {
    removed.add(key);
    return super.remove(key);
  }
}

class _ColdClient extends ChaoxingLocalClient {
  final events = <String>[];
  bool ready = false;
  @override
  bool get needsSessionInitialization => !ready;
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    events.add('login');
    ready = true;
    return const ChaoxingLoginResult(success: true);
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    events.add('fetch');
    if (!ready) throw StateError('result=false');
    return [];
  }
}

class _ScopedAutoSyncClient extends ChaoxingLocalClient {
  _ScopedAutoSyncClient({
    required super.dio,
    super.enableClassroomTasks = false,
    super.enableExams,
    super.clock,
    super.wait,
  });

  @override
  bool get needsSessionInitialization => false;
}

class _ColdLoginClient extends ChaoxingLocalClient {
  _ColdLoginClient({required super.dio, this.ready = false})
    : super(enableClassroomTasks: false, enableExams: false);

  final bool ready;

  @override
  bool get needsSessionInitialization => !ready;
}
