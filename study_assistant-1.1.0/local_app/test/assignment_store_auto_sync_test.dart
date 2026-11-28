import 'dart:convert';

import 'package:study_assistant_mobile/src/models/study_notebook.dart';
import 'package:study_assistant_mobile/src/models/personal_workspace.dart';
import 'package:dio/dio.dart';
import 'package:study_assistant_mobile/src/models/course.dart';
import 'package:study_assistant_mobile/src/models/sync_scope.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/course_term_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Failure injection into the persistence boundary used by SharedPreferences.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/sync_report.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

void main() {
  test('cold session authenticates before requesting courses', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _ColdClient();
    final store = AssignmentStore(
        sessionStore:
            _MemorySessionStore(account: 'student', password: 'dummy'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client);
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.syncAssignments();
    expect(client.events, ['login', 'fetch']);
    expect(store.error, isNull);
  });
  test('network failure does not trigger credential login', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _OfflineClient();
    final store = AssignmentStore(
        sessionStore:
            _MemorySessionStore(account: 'student', password: 'dummy'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client);
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.syncAssignments();
    expect(client.logins, 0);
    expect(store.error, isNotNull);
  });
  test('partial sync attempt cools down repeated foreground refresh', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _PartialClient();
    final now = DateTime(2026, 11, 11, 10);
    final store = AssignmentStore(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now);
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.runDueAutoSync(now: now);
    expect(store.lastSyncAt, isNull);
    expect(client.calls, 1);
    expect(await store.runDueAutoSync(now: now.add(const Duration(minutes: 1))),
        isFalse);
    expect(client.calls, 1);
    await store.runDueAutoSync(now: now.add(const Duration(minutes: 241)));
    expect(client.calls, 2);
  });
  test(
    'auto sync updates changed deadlines and reschedules reminders',
    () async {
      SharedPreferences.setMockInitialValues({});
      final initialDeadline = DateTime(2026, 5, 7, 8);
      final updatedDeadline = DateTime(2026, 5, 8, 20);
      var clockNow = DateTime(2026, 5, 7, 10);
      final client = _QueuedChaoxingClient([
        [_assignment(deadlineAt: initialDeadline)],
        [_assignment(deadlineAt: updatedDeadline)],
      ]);
      final notificationService = _RecordingNotificationService();
      final store = AssignmentStore(
        sessionStore: _MemorySessionStore(
          account: 'student',
          password: 'password',
        ),
        notificationService: notificationService,
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => clockNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.syncAssignments();
      expect(store.findAssignment('cx:work:1:2:work-1')?.deadlineAt,
          initialDeadline);
      expect(notificationService.lastAssignments.single.deadlineAt,
          initialDeadline);

      await store.saveBackgroundCheckIntervalMinutes(360);
      final lastSync = store.lastSyncAt!;
      clockNow = DateTime(lastSync.year, lastSync.month, lastSync.day + 1, 10);
      final ran = await store.runDueAutoSync(
        now: clockNow,
      );

      expect(ran, isTrue);
      expect(store.findAssignment('cx:work:1:2:work-1')?.deadlineAt,
          updatedDeadline);
      expect(notificationService.lastAssignments.single.deadlineAt,
          updatedDeadline);
      expect(client.fetchCount, 2);
    },
  );

  test('one-hour interval is saved and used by due checks', () async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime(2026, 11, 11, 10);
    final client = _PartialClient();
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.saveBackgroundCheckIntervalMinutes(60);
    await store.runDueAutoSync(now: now);

    expect(store.autoSyncIntervalMinutes, 60);
    now = now.add(const Duration(minutes: 59));
    expect(await store.runDueAutoSync(now: now), isFalse);
    expect(client.calls, 1);
    now = now.add(const Duration(minutes: 1));
    await store.runDueAutoSync(now: now);
    expect(client.calls, 2);

    final restored = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(restored.dispose);
    await restored.restoreSession();

    expect(restored.autoSyncIntervalMinutes, 60);
  });

  test('background 429 persists across restore and allows manual retry',
      () async {
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 60});
    var now = DateTime(2026, 11, 11, 10);
    final client = _RestrictedClient(
      const SyncIssue(SyncIssueKind.rateLimited, '429', retryAfterSeconds: 30),
    );
    AssignmentStore makeStore() => AssignmentStore(
          sessionStore: _MemorySessionStore(account: 'student'),
          notificationService: _RecordingNotificationService(),
          widgetSnapshotService: _NoopWidgetSnapshotService(),
          chaoxingClient: client,
          clock: () => now,
        );
    final store = makeStore();
    addTearDown(store.dispose);
    await store.restoreSession();

    final first =
        await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
    expect(first.nextTargetAt, DateTime(2026, 11, 11, 14));
    expect(client.calls, 1);

    now = DateTime(2026, 11, 11, 11);
    final restored = makeStore();
    addTearDown(restored.dispose);
    await restored.restoreSession();
    final blocked = await restored
        .runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
    expect(blocked.skipped, isTrue);
    expect(blocked.nextTargetAt, DateTime(2026, 11, 11, 14));
    expect(client.calls, 1);

    await restored.syncAssignments();
    expect(client.calls, 2);
    now = DateTime(2026, 11, 11, 13);
    expect(await restored.runDueAutoSync(now: now), isFalse);
    expect(client.calls, 2);

    now = DateTime(2026, 11, 11, 14);
    await restored.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
    expect(client.calls, 3);
  });

  test('thrown 9010 holds daytime polling until the next morning', () async {
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 60});
    final client = _RestrictedClient(
      const SyncIssue(SyncIssueKind.verificationRequired, '9010'),
      throws: true,
    );
    final now = DateTime(2026, 11, 11, 21);
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
      clock: () => now,
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    final result =
        await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
    expect(result.success, isFalse);
    expect(result.nextTargetAt, DateTime(2026, 11, 12, 8));
    final prefs = await SharedPreferences.getInstance();
    expect(
      DateTime.parse(prefs.getString('background_server_backoff_until_v1')!)
          .toLocal(),
      DateTime(2026, 11, 12, 1),
    );
    expect(client.calls, 1);
  });

  test('failed reminder write keeps old offsets and schedules unchanged',
      () async {
    SharedPreferences.setMockInitialValues({
      'reminder_offsets_minutes': ['1440']
    });
    final notificationService = _RecordingNotificationService();
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: notificationService,
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final callsBefore = notificationService.rescheduleCalls;
    final prefs = await SharedPreferences.getInstance();
    _installFailingStore(prefs, {'flutter.reminder_offsets_minutes'});
    await prefs.reload();

    await store.saveReminderRule([5]);

    expect(store.reminderOffsetsMinutes, [1440]);
    expect(notificationService.rescheduleCalls, callsBefore);
    expect(store.error, contains('提醒设置未能保存'));
    await prefs.reload();
    expect(prefs.getStringList('reminder_offsets_minutes'), ['1440']);
  });

  test('failed background interval write keeps old value in memory and on disk',
      () async {
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 30});
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    _installFailingStore(
        prefs, {'flutter.background_check_interval_minutes_v1'});
    await prefs.reload();

    await store.saveBackgroundCheckIntervalMinutes(120);

    expect(store.autoSyncIntervalMinutes, 240);
    expect(store.error, contains('后台检查设置未能保存'));
    await prefs.reload();
    expect(prefs.getInt('background_check_interval_minutes_v1'), 240);
  });

  test(
      'sync timestamp mirror failures are visible and canonical report survives',
      () async {
    SharedPreferences.setMockInitialValues({});
    final client = _QueuedChaoxingClient([
      [_assignment(deadlineAt: DateTime.now().add(const Duration(days: 2)))],
    ]);
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    _installFailingStore(
        prefs, {'flutter.sync_attempt_at', 'flutter.sync_data_at'});
    await prefs.reload();
    expect(await prefs.setString('sync_attempt_at', 'probe'), isFalse,
        reason: 'failure injection must target the legacy attempt timestamp');
    await prefs.reload();

    await store.syncAssignments();

    expect(client.fetchCount, 1,
        reason:
            'a failed legacy mirror must not discard a successful data read');
    expect(store.findAssignment('cx:work:1:2:work-1'), isNotNull);
    expect(store.syncReport.phase, SyncPhase.partial);
    expect(store.syncReport.lastDataSuccessAt, isNotNull);
    expect(store.syncReport.lastFullSuccessAt, isNotNull);
    expect(
        store.syncReport.issues,
        contains(predicate<SyncIssue>((issue) =>
            issue.kind == SyncIssueKind.storage &&
            issue.stage == 'persistence')));
    expect(store.syncReport.summary, contains('状态记录需要处理'));
    expect(store.error, contains('同步时间记录'));

    await prefs.reload();
    final persisted = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>);
    expect(persisted.phase, SyncPhase.partial);
    expect(persisted.attemptedAt, isNotNull);
    expect(persisted.lastDataSuccessAt, isNotNull);
    expect(prefs.getString('sync_attempt_at'), isNull);
    expect(prefs.getString('sync_data_at'), isNull);

    final restored = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(restored.dispose);
    await restored.restoreSession();
    expect(restored.syncReport.attemptedAt, persisted.attemptedAt);
    expect(restored.syncReport.lastDataSuccessAt, persisted.lastDataSuccessAt);
    expect(
        await restored.runDueAutoSync(
            now: persisted.attemptedAt!.add(const Duration(minutes: 1))),
        isFalse,
        reason: 'cooldown falls back to the canonical report timestamp');
  });
  test('manual schedule degradation warning is surfaced by the store',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _ManualScheduleWarningService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: _QueuedChaoxingClient([[]]),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    expect(store.error, contains('个人日程'));
    expect(store.error, contains('近似时间'));
  });
  test(
      'startup reconciles a running report with a newer durable data timestamp',
      () async {
    final attempted = DateTime.now().subtract(const Duration(minutes: 5));
    final dataSaved = DateTime.now().subtract(const Duration(minutes: 2));
    SharedPreferences.setMockInitialValues({
      'sync_attempt_at': attempted.toUtc().toIso8601String(),
      'sync_data_at': dataSaved.toUtc().toIso8601String(),
      'sync_report_v1': jsonEncode({
        'phase': 'running',
        'attemptedAt': attempted.toUtc().toIso8601String(),
        'lastDataSuccessAt': null,
        'lastFullSuccessAt': null,
        'succeededCourses': 1,
        'failedCourses': 0,
        'issues': [],
      }),
    });
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    expect(store.syncReport.phase, SyncPhase.partial);
    expect(store.syncReport.attemptedAt, attempted);
    expect(store.syncReport.lastDataSuccessAt, dataSaved);
    expect(
        store.syncReport.issues,
        contains(predicate<SyncIssue>((issue) =>
            issue.kind == SyncIssueKind.storage &&
            issue.stage == 'persistence')));
  });

  test('corrupt sync report is recovered as partial when journal has data',
      () async {
    SharedPreferences.setMockInitialValues({'sync_report_v1': '{broken-json'});
    final repository = LocalAssignmentRepository();
    final savedAt = DateTime.now().subtract(const Duration(minutes: 3));
    await repository.mergeAndSave(
        [_assignment(deadlineAt: DateTime.now().add(const Duration(days: 2)))]);
    final durable = await repository.lastSyncAt();
    expect(durable, isNotNull);
    final store = AssignmentStore(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      repository: repository,
    );
    addTearDown(store.dispose);

    await store.restoreSession();

    expect(store.syncReport.phase, SyncPhase.partial);
    expect(store.syncReport.lastDataSuccessAt, durable);
    expect(store.syncReport.lastFullSuccessAt, durable);
    expect(
        store.syncReport.issues,
        contains(predicate<SyncIssue>((issue) =>
            issue.kind == SyncIssueKind.storage &&
            issue.stage == 'persistence')));
    expect(store.error, contains('同步记录恢复未完成'));
    expect(savedAt.isBefore(durable!), isTrue);
  });

  test(
      'corrupt report recovers partial-sync data timestamp and persists repaired report',
      () async {
    final attempted = DateTime.now().subtract(const Duration(minutes: 4));
    final dataSaved = DateTime.now().subtract(const Duration(minutes: 2));
    SharedPreferences.setMockInitialValues({
      'sync_attempt_at': attempted.toUtc().toIso8601String(),
      'sync_data_at': dataSaved.toUtc().toIso8601String(),
      'sync_report_v1': '{broken-json',
    });
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(
        [_assignment(deadlineAt: DateTime.now().add(const Duration(days: 2)))],
        completeSync: false);
    expect(await repository.lastSyncAt(), isNull,
        reason:
            'a partial course sync must not advance the full-sync timestamp');
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      repository: repository,
    );
    addTearDown(store.dispose);

    await store.restoreSession();

    expect(store.syncReport.phase, SyncPhase.partial);
    expect(store.syncReport.attemptedAt, attempted);
    expect(store.syncReport.lastDataSuccessAt, dataSaved);
    expect(store.syncReport.lastFullSuccessAt, isNull,
        reason: 'the data mirror must not be promoted to a full sync');
    expect(store.error, contains('同步记录恢复未完成'));
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final repaired = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>);
    expect(repaired.phase, SyncPhase.partial);
    expect(repaired.lastDataSuccessAt, dataSaved);
    expect(repaired.lastFullSuccessAt, isNull);
  });

  test(
      'newer durable full-sync timestamp downgrades stale success report and persists repair',
      () async {
    final previous = DateTime.now().subtract(const Duration(days: 1));
    SharedPreferences.setMockInitialValues({
      'sync_attempt_at': previous.toUtc().toIso8601String(),
      'sync_data_at': previous.toUtc().toIso8601String(),
      'sync_report_v1': jsonEncode(SyncReport(
        phase: SyncPhase.success,
        attemptedAt: previous,
        lastDataSuccessAt: previous,
        lastFullSuccessAt: previous,
        succeededCourses: 1,
      ).toJson()),
    });
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(
        [_assignment(deadlineAt: DateTime.now().add(const Duration(days: 2)))]);
    final durable = await repository.lastSyncAt();
    expect(durable, isNotNull);
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      repository: repository,
    );
    addTearDown(store.dispose);

    await store.restoreSession();

    expect(store.syncReport.phase, SyncPhase.partial,
        reason:
            'the repository advanced after the last durable success report');
    expect(store.syncReport.lastFullSuccessAt, durable);
    expect(
        store.syncReport.issues,
        contains(predicate<SyncIssue>((issue) =>
            issue.kind == SyncIssueKind.storage &&
            issue.stage == 'persistence')));
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final repaired = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>);
    expect(repaired.phase, SyncPhase.partial);
    expect(repaired.lastFullSuccessAt, durable);
  });

  test('failed running-report write retains the new attempt timestamp',
      () async {
    final previousAttempt = DateTime.now().subtract(const Duration(days: 1));
    SharedPreferences.setMockInitialValues({
      'sync_attempt_at': previousAttempt.toUtc().toIso8601String(),
      'sync_report_v1': jsonEncode(SyncReport(
        phase: SyncPhase.success,
        attemptedAt: previousAttempt,
        lastDataSuccessAt: previousAttempt,
        lastFullSuccessAt: previousAttempt,
      ).toJson()),
    });
    final client = _QueuedChaoxingClient([[]]);
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    _installRunningReportFailure(prefs);

    await store.syncAssignments();

    expect(client.fetchCount, 0,
        reason:
            'the initial running report must be durable before network work');
    expect(store.syncReport.phase, SyncPhase.failed);
    expect(store.syncReport.attemptedAt, isNotNull);
    expect(store.syncReport.attemptedAt!.isAfter(previousAttempt), isTrue,
        reason: 'a failed report write must not restore the previous attempt');
    expect(store.error, contains('同步结果未能保存'));
    await prefs.reload();
    final persisted = SyncReport.fromJson(
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>);
    expect(persisted.phase, SyncPhase.failed);
    expect(persisted.attemptedAt, store.syncReport.attemptedAt);
  });
  test('failed final report write recovers saved data as partial after restart',
      () async {
    SharedPreferences.setMockInitialValues({});
    final client = _QueuedChaoxingClient([
      [_assignment(deadlineAt: DateTime.now().add(const Duration(days: 2)))],
    ]);
    final store = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
      chaoxingClient: client,
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final prefs = await SharedPreferences.getInstance();
    _installFinalReportFailure(prefs);

    await store.syncAssignments();

    expect(client.fetchCount, 1);
    expect(store.findAssignment('cx:work:1:2:work-1'), isNotNull,
        reason: 'the successfully persisted journal remains available');
    expect(store.syncReport.phase, SyncPhase.partial);
    expect(store.error, contains('同步结果记录未能保存'));
    await prefs.reload();
    final durableReport =
        jsonDecode(prefs.getString('sync_report_v1')!) as Map<String, dynamic>;
    expect(durableReport['phase'], 'running',
        reason: 'the failed final write must not be represented as committed');

    final restored = AssignmentStore(
      sessionStore:
          _MemorySessionStore(account: 'student', password: 'password'),
      notificationService: _RecordingNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(restored.dispose);
    await restored.restoreSession();

    expect(restored.findAssignment('cx:work:1:2:work-1'), isNotNull);
    expect(restored.syncReport.phase, SyncPhase.partial);
    expect(restored.syncReport.lastDataSuccessAt, isNotNull);
    expect(restored.syncReport.lastFullSuccessAt, isNotNull,
        reason: 'the repository timestamp proves the full data commit');
    expect(
        restored.syncReport.issues,
        contains(predicate<SyncIssue>((issue) =>
            issue.kind == SyncIssueKind.storage &&
            issue.stage == 'persistence')));
  });

  group('Phase 3D bounded historical sweep and unidentified signal check', () {
    test(
        'HistoricalSweepState enforces 24h cooldown, max 3/batch, retry-first cursor rotation, and safe corruption fallback',
        () async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('student-a');

      final now = DateTime.utc(2026, 11, 20, 4);
      final eligible = ['10:1', '10:2', '10:3', '10:4', '10:5'];
      var state = const HistoricalSweepState.empty();

      final batch1 = state.selectNextBatch(eligible, now: now);
      expect(batch1, ['10:1', '10:2', '10:3']);

      state = state.recordBatchResult(
        plannedKeys: batch1,
        failedKeys: const {'10:2'},
        eligiblePastCourseKeys: eligible,
        at: now,
      );
      expect(state.pendingRetryKeys, ['10:2']);
      expect(state.cursorIndex, 3);
      expect(
        state.selectNextBatch(eligible,
            now: now.add(const Duration(hours: 23))),
        isEmpty,
      );

      final batch2 = state.selectNextBatch(
        eligible,
        now: now.add(const Duration(hours: 24)),
      );
      expect(batch2, ['10:2', '10:4', '10:5']);

      state = state.recordBatchResult(
        plannedKeys: batch2,
        failedKeys: const {},
        eligiblePastCourseKeys: eligible,
        at: now.add(const Duration(hours: 24)),
      );
      expect(state.pendingRetryKeys, isEmpty);
      expect(state.cursorIndex, 0);

      await repo.saveHistoricalSweepState(state, 'student-a');
      final loaded = await repo.loadHistoricalSweepState('student-a');
      expect(loaded.cursorIndex, 0);
      expect(loaded.lastBatchAtUtc, now.add(const Duration(hours: 24)));

      await repo.activateAccount('student-b');
      expect((await repo.loadHistoricalSweepState('student-b')).lastBatchAtUtc,
          isNull);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('historical_sweep_state_v1', '{broken-json');
      final recovered = await repo.loadHistoricalSweepState('student-b');
      expect(recovered.lastBatchAtUtc, isNull);
      expect(recovered.cursorIndex, 0);
    });

    test(
        'daytime check sweeps <=3 followed archived courses per 24h without inflating current/full timestamps or false new alerts, recalls extended course, and keeps notificationSignal light',
        () async {
      SharedPreferences.setMockInitialValues({});
      var clockNow = DateTime(2026, 11, 20, 11, 0);
      final requestedCourses = <String>[];
      var failCourse2 = true;
      var returnExtendedCourse1 = false;

      final catalogPayload = [
        {
          'courseId': '0',
          'clazzId': '10',
          'courseName': '本学期课程',
          'folderName': '2026年秋'
        },
        {
          'courseId': '1',
          'clazzId': '10',
          'courseName': '往期课1',
          'folderName': '2025年秋'
        },
        {
          'courseId': '2',
          'clazzId': '10',
          'courseName': '往期课2',
          'folderName': '2025年秋'
        },
        {
          'courseId': '3',
          'clazzId': '10',
          'courseName': '往期课3',
          'folderName': '2025年秋'
        },
        {
          'courseId': '4',
          'clazzId': '10',
          'courseName': '往期课4',
          'folderName': '2025年秋'
        },
        {
          'courseId': '5',
          'clazzId': '10',
          'courseName': '往期课5',
          'folderName': '2025年秋'
        },
        {
          'courseId': '9',
          'clazzId': '10',
          'courseName': '未关注往期',
          'folderName': '2025年秋'
        },
      ];

      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
          final path = o.uri.path;
          if (path == '/mycourse/backclazzdata') {
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data: {'courses': catalogPayload},
            ));
            return;
          }
          final cid = o.uri.queryParameters['courseId'] ??
              o.uri.queryParameters['courseid'];
          if (path == '/visit/stucoursemiddle') {
            requestedCourses.add('$cid:10');
            if (failCourse2 && cid == '2') {
              h.resolve(Response(
                requestOptions: o,
                statusCode: 200,
                data: '没有此页面访问权限',
              ));
              return;
            }
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data: '<input id="workEnc" value="w">',
            ));
            return;
          }
          if (path == '/mooc2/work/list') {
            if (returnExtendedCourse1 && cid == '1') {
              h.resolve(Response(
                requestOptions: o,
                statusCode: 200,
                data:
                    '<li onclick="goTask(this);" data="https://mooc1.chaoxing.com/work/task?courseId=1&classId=10&workId=ext99"><p class="overHidden2 fl">补修作业</p><p class="status fl">未提交</p></li>',
              ));
              return;
            }
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data: cid == '1'
                  ? '<li onclick="goTask(this);" data="https://mooc1.chaoxing.com/work/task?courseId=1&classId=10&workId=old1"><p class="overHidden2 fl">旧作业</p><p class="status fl">已提交</p></li>'
                  : '<div>暂无作业</div>',
            ));
            return;
          }
          if (path == '/work/task' || path.contains('/mooc2/work/')) {
            final workId = o.uri.queryParameters['workId'];
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data: workId == 'old1'
                  ? '截止时间：2025-11-20 20:00'
                  : '截止时间：2026-11-23 20:00',
            ));
            return;
          }
          if (path == '/phone/moocAnalysis/examList') {
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data:
                  '<div class="ybox"><p class="blankTips">您好，本课程下暂未收到考试</p></div>',
            ));
            return;
          }
          if (path == '/exam-ans/exam/test/examcode/examlist') {
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data:
                  '<table class="dataTable"><tr><th>考试名称</th><th>作答状态</th></tr></table><script>page.showPage(0/12+1,Math.ceil(0/12));</script>',
            ));
            return;
          }
          if (path == '/pc/notice/getNoticeList') {
            h.resolve(Response(
              requestOptions: o,
              statusCode: 200,
              data: {'status': true},
            ));
            return;
          }
          throw StateError('unexpected $path');
        }));

      final repo = LocalAssignmentRepository();
      await repo.activateAccount('student');
      await repo.saveCourses(
        [
          for (final row in catalogPayload)
            CourseRef(
              courseId: row['courseId']!,
              clazzId: row['clazzId']!,
              name: row['courseName']!,
              folderName: row['folderName'],
            ),
        ],
        account: 'student',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('unfollowed_courses', ['9:10']);

      final client = _ScopedAutoSyncClient(
        dio: dio,
        enableClassroomTasks: false,
        wait: (_) async {},
      );
      final store = AssignmentStore(
        repository: repo,
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => clockNow,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      // Unidentified notification signal: light current check only (1 current course, no sweep, no full scan).
      await store.saveNotificationListenerEnabled(true);
      final signalRes = await store.runBackgroundAutomaticCheck(
          BackgroundSyncTrigger.notificationSignal);
      expect(signalRes.success, isTrue);
      expect(requestedCourses, ['0:10']);

      // Advance clock 5 hours for due daytime check -> current + 1st bounded sweep batch (<=3: 1:10, 2:10, 3:10).
      requestedCourses.clear();
      clockNow = clockNow.add(const Duration(hours: 5));
      final daytimeRes1 = await store
          .runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(daytimeRes1.success, isTrue);
      expect(requestedCourses.first, '0:10');
      expect(
        requestedCourses.skip(1).toList(),
        unorderedEquals(['1:10', '2:10', '3:10']),
      );
      expect(requestedCourses, isNot(contains('9:10')));
      expect(store.historicalSweepState.pendingRetryKeys, ['2:10']);
      expect(store.syncReport.syncScope, AssignmentSyncScope.current);
      expect(store.syncReport.lastFullSuccessAt, isNull);
      expect(store.syncReport.lastCurrentSuccessAt, isNotNull);

      // Cooldown (<24h) prevents second sweep even on later daytime check.
      requestedCourses.clear();
      clockNow = clockNow.add(const Duration(hours: 5));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(requestedCourses, ['0:10']);

      // After 24h cooldown, batch 2 retries 2:10 first and advances to 4:10, 5:10; also recall course 1 via new extension on batch 3 or check 2:10 recovery.
      failCourse2 = false;
      requestedCourses.clear();
      clockNow = clockNow.add(const Duration(hours: 20));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(
        requestedCourses.skip(1).toList(),
        unorderedEquals(['2:10', '4:10', '5:10']),
      );
      expect(store.historicalSweepState.pendingRetryKeys, isEmpty);

      // Wrap around after 24h with an extended deadline on 1:10 -> course 1 recalls into current scope.
      returnExtendedCourse1 = true;
      requestedCourses.clear();
      clockNow = clockNow.add(const Duration(hours: 25));
      await store.runBackgroundAutomaticCheck(BackgroundSyncTrigger.daytime);
      expect(
        store.termCatalog.entryFor('1:10')!.state,
        CourseCatalogState.recalled,
      );
    });
  });
}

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
  Future<void> rescheduleSummary(List<Assignment> items,
      PersonalWorkspace personal, DateTime? lastSync) async {}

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

class _NoopWidgetSnapshotService extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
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
  Future<ChaoxingLoginResult> login(
      {required String account, required String password}) async {
    logins++;
    return const ChaoxingLoginResult(success: true);
  }
}

void _installFailingStore(
  SharedPreferences prefs,
  Set<String> failingKeys,
) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!
  };
  SharedPreferencesStorePlatform.instance =
      _FailSelectedWrites(values, failingKeys);
}

void _installRunningReportFailure(SharedPreferences prefs) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!
  };
  SharedPreferencesStorePlatform.instance = _FailRunningReportStore(values);
}

void _installFinalReportFailure(SharedPreferences prefs) {
  final values = {
    for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!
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

class _ColdClient extends ChaoxingLocalClient {
  final events = <String>[];
  bool ready = false;
  @override
  bool get needsSessionInitialization => !ready;
  @override
  Future<ChaoxingLoginResult> login(
      {required String account, required String password}) async {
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
    super.wait,
  });

  @override
  bool get needsSessionInitialization => false;
}
