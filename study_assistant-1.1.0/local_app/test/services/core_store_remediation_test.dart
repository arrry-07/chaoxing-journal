import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import '../support/core_test_fakes.dart';

import '../support/test_assembler.dart';

void main() {
  test(
    'restored synchronization timestamps preserve local display semantics',
    () {
      final local = DateTime(2030, 11, 6, 12, 30);
      final restored = SyncReport.fromJson(
        SyncReport(
          phase: SyncPhase.success,
          attemptedAt: local,
          lastDataSuccessAt: local,
        ).toJson(),
      );
      expect(restored.attemptedAt, local);
      expect(restored.lastDataSuccessAt!.isUtc, isFalse);
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.empty());
  test(
    'switching account isolates completed, hidden and followed state',
    () async {
      final repo = LocalAssignmentRepository();
      await repo.mergeAndSave([
        sample('shared', status: 'submitted'),
        sample('A-only'),
      ]);
      await repo.updateCompletion('cx:work:1:2:A-only', true);
      final session = Session();
      final store = makeControllers(session);
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.courses.followCourse('1:2', false);
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );
      await store.sync.syncAssignments();
      expect(store.session.account, 'B');
      expect(
        store.home.visibleAssignments.map((a) => a.title),
        containsAll(['shared', 'B-only']),
      );
      expect(
        store.home.assignments.map((a) => a.title),
        isNot(contains('A-only')),
      );
      expect(store.home.hiddenAssignments, isEmpty);
      expect(store.courses.follows('1:2'), isTrue);
      await store.session.loginChaoxing(
        account: 'A',
        password: 'dummy',
        agreementAccepted: true,
      );
      await store.sync.syncAssignments();
      expect(
        store.home.hiddenAssignments.map((a) => a.title),
        contains('A-only'),
      );
      expect(store.courses.follows('1:2'), isFalse);
    },
  );
  test('failed switch preserves the previous identity and records', () async {
    final session = Session(), client = Client()..failLogin = true;
    final store = makeControllers(session, client: client);
    addTearDown(store.dispose);
    await LocalAssignmentRepository().mergeAndSave([sample('A-only')]);
    await store.restoreSession();
    await store.session.loginChaoxing(
      account: 'B',
      password: 'bad',
      agreementAccepted: true,
    );
    expect(store.session.account, 'A');
    expect(session.account, 'A');
    expect(store.home.assignments.map((a) => a.title), ['A-only']);
    expect(store.session.error, contains('登录失败'));
  });
  test('credential write failure rolls the active scope back', () async {
    final repo = LocalAssignmentRepository();
    await repo.mergeAndSave([sample('A-only')]);
    final session = Session();
    final client = Client();
    final store = makeControllers(session, client: client);
    addTearDown(store.dispose);
    await store.restoreSession();
    session.failNextSave = true;
    await store.session.loginChaoxing(
      account: 'B',
      password: 'dummy',
      agreementAccepted: true,
    );
    expect(store.session.account, 'A');
    expect(session.account, 'A');
    expect((await repo.loadJournal()).single.title, 'A-only');
    expect(store.session.error, contains('凭据写入失败'));
    expect(client.needsSessionInitialization, isTrue);
    await store.sync.syncAssignments();
    expect(client.cookieOwner, 'A');
    expect(
      store.home.assignments.map((a) => a.title),
      isNot(contains('B-only')),
    );
  });
  test(
    'a restored cache without credentials cannot publish private reminders',
    () async {
      await LocalAssignmentRepository().mergeAndSave([sample('private')]);
      final notifications = Notifications();
      final store = makeControllers(
        Session()..account = null,
        notifications: notifications,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.session.isAuthenticated, isFalse);
      expect(
        notifications.starts.single.where((s) => s.startsWith('cx:')),
        isEmpty,
      );
    },
  );
  test('persisted instants include UTC designator', () {
    final json = sample('time').toJson();
    expect(json['deadlineAt'], endsWith('Z'));
    expect(json['lastSyncedAt'], endsWith('Z'));
  });
  test(
    'logout cleanup warning remains visible with actionable system guidance',
    () async {
      final notifications = LogoutNotifications();
      final session = Session();
      final store = makeControllers(session, notifications: notifications);
      addTearDown(store.dispose);
      await store.restoreSession();
      notifications.fail = true;
      await store.session.logout();
      expect(store.session.isAuthenticated, isFalse);
      expect(session.account, isNull);
      expect(store.session.error, contains('账号已退出'));
      expect(store.session.error, contains('系统'));
    },
  );
  test(
    'account switch removes old reminders even if new scheduling fails',
    () async {
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('B', previousAccount: 'B');
      await repo.mergeAndSave([sample('B-only')]);
      await repo.activateAccount('A');
      await repo.mergeAndSave([sample('A-only')]);
      final notifications = BoundaryNotifications();
      final store = makeControllers(Session(), notifications: notifications);
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(notifications.pending, contains('A-only'));
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );
      await store.sync.syncAssignments();
      expect(notifications.pending, isNot(contains('A-only')));
    },
  );
  test(
    'legacy ambiguous deadline is retained but cannot schedule as trusted',
    () {
      final json = sample('time').toJson()
        ..['deadlineAt'] = '2030-11-06T23:59:00.000'
        ..['deadlineTrusted'] = true;
      final a = Assignment.fromJson(json);
      expect(a.deadlineAt, isNotNull);
      expect(a.deadlineTrusted, isFalse);
    },
  );
  test('damaged course references do not hide an intact journal', () async {
    await LocalAssignmentRepository().mergeAndSave([sample('intact')]);
    await (await SharedPreferences.getInstance()).setString(
      'course_refs',
      '{broken',
    );
    final store = makeControllers(Session());
    addTearDown(store.dispose);
    await store.restoreSession();
    expect(store.home.assignments.single.title, 'intact');
    expect(store.session.error, contains('课程'));
  });
  test('partial synchronization and its action survive restart', () async {
    final session = Session();
    final store = makeControllers(session, client: Client()..partial = true);
    addTearDown(store.dispose);
    await store.restoreSession();
    await store.sync.syncAssignments();
    expect(store.sync.syncReport.phase, SyncPhase.partial);
    final restored = makeControllers(session);
    addTearDown(restored.dispose);
    await restored.restoreSession();
    expect(restored.sync.syncReport.phase, SyncPhase.partial);
    expect(
      restored.sync.syncReport.issues.single.kind,
      SyncIssueKind.verificationRequired,
    );
  });
  test('rule save waits for an older notification reschedule', () async {
    final notifications = Notifications();
    final store = makeControllers(Session(), notifications: notifications);
    addTearDown(store.dispose);
    await store.restoreSession();
    final gate = Completer<void>();
    notifications.gate = gate;
    notifications.started = Completer<void>();
    final refreshing = store.refreshAssignments();
    await notifications.started!.future;
    var finished = false;
    final saving = store.reminders
        .saveReminderRule([7])
        .then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    gate.complete();
    await refreshing;
    await saving;
    expect(notifications.starts.last.last, 'offsets:[7]');
  });
}
