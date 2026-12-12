// Formal-source fixtures intentionally isolate the existing formal request flow.
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_theme.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/course_list_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_agenda_screen.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/chaoxing_sync_fixtures.dart'
    show ClassroomFixture, ExamFixture;

import '../support/test_assembler.dart';

void main() {
  test(
    'quick refresh discovers new work, classroom quiz and unread notice',
    () async {
      TestStorageSeeder.empty();
      final classroom = ClassroomFixture()
        ..includeQuiz = false
        ..submittedTask = true;
      final inbox = ExamFixture()
        ..legacy = classroom.dio
        ..emptyPhone = true
        ..noticeRows = [];
      final store = JournalTestHarness.createControllers(
        repository: LocalAssignmentRepository(),
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _ScopedSyncClient(
          dio: inbox.dio,
          enableClassroomTasks: true,
          wait: (_) async {},
        )..deferProfile = true,
        clock: () => DateTime.utc(2026, 11, 30),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.manual,
        skipTaskEngineProbe: true,
      );
      expect(store.sync.syncReport.phase, SyncPhase.success);
      final oldTask = store.home.assignments.singleWhere(
        (a) => a.activityType == 35,
      );
      expect(oldTask.status, 'submitted');
      expect(oldTask.completedAt, isNotNull);
      expect(store.sync.changes, isEmpty);
      final oldUnreadCount = store.courses.unreadCourseNoticeCount;

      classroom
        ..hasFormal = true
        ..includeQuiz = true
        ..paths.clear();
      inbox.noticeRows = [
        {
          'uuid': 'new-course-notice',
          'title': '《合成课程》上课安排',
          'content': '请携带课堂材料',
          'sendTime': '2026-11-30 09:00',
        },
      ];
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.manual,
        skipTaskEngineProbe: true,
        preferIncrementalDetails: true,
      );

      expect(store.sync.syncReport.phase, SyncPhase.success);
      final formal = store.home.assignments.singleWhere((a) => a.isFormal);
      final quiz = store.home.assignments.singleWhere(
        (a) => a.activityType == 42,
      );
      expect([formal.title, quiz.title], ['合成正式作业', '随堂练习']);
      expect(
        store.sync.changes
            .where((change) => change.kind == AssignmentChangeKind.published)
            .map((change) => change.assignmentId),
        unorderedEquals([formal.id, quiz.id]),
      );
      expect(
        store.courses.courseNotices.primaryItems.single.title,
        '《合成课程》上课安排',
      );
      expect(store.courses.unreadCourseNoticeCount, oldUnreadCount + 1);
      final preserved = store.home.findAssignment(oldTask.id)!;
      expect(
        preserved.toJson(),
        oldTask.copyWith(lastSyncedAt: preserved.lastSyncedAt).toJson(),
      );
      expect(
        classroom.paths,
        isNot(contains('/v2/apis/taskStu/getMyGroupInfo')),
      );
      expect(
        classroom.paths,
        contains('/v2/apis/studentQuestion/getAnswerResult'),
      );
    },
  );

  test(
    'failed formal work never requests activities; legacy remains in records',
    () async {
      TestStorageSeeder.empty();
      var recovered = false;
      var activityRequests = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              if (o.uri.path.contains('activelist')) activityRequests++;
              final dynamic body = switch (o.uri.path) {
                '/mycourse/backclazzdata' => {
                  'courses': [
                    {'courseId': '7', 'clazzId': '11', 'courseName': '数学'},
                  ],
                },
                '/visit/stucoursemiddle' =>
                  '<input id="workEnc" value="signed">',
                '/mooc2/work/list' =>
                  recovered
                      ? '<li onclick="goTask(this);" data="https://mooc1.chaoxing.com/work/task?workId=9"><p class="overHidden2 fl">作业</p><p class="status fl">已提交</p></li>'
                      : '没有此页面访问权限',
                '/work/task' => '截止时间：2026-12-01 18:00',
                _ => {
                  'data': {
                    'activeList': [
                      {
                        'id': '88',
                        'name': '作业',
                        'activeType': '6',
                        'submitStatusName': recovered ? '已提交' : '未提交',
                        'endTime': '2026-12-01 18:00:00',
                      },
                      if (recovered)
                        {'id': '99', 'name': '另一份作业', 'activeType': '6'},
                    ],
                  },
                },
              };
              h.resolve(
                Response(requestOptions: o, statusCode: 200, data: body),
              );
            },
          ),
        );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        clock: () => DateTime(2026, 5, 25, 12),
        chaoxingClient: ChaoxingLocalClient(
          enableExams: false,
          enableClassroomTasks: false,
          dio: dio,
        ),
      );
      addTearDown(store.dispose);
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([
            _assignment(id: 'cx:activity:7:11:88', title: '旧课堂题'),
          ]);
      await store.restoreSession();
      await store.sync.syncAssignments();
      expect(store.home.visibleAssignments, isEmpty);
      expect(store.session.error, isNotNull);
      expect(activityRequests, 0);
      recovered = true;
      await store.sync.syncAssignments();
      expect(store.session.error, isNull);
      expect(activityRequests, 0);
      expect(store.home.visibleAssignments, isEmpty);
      expect(
        store.home.assignments.map((a) => a.id),
        unorderedEquals(['cx:activity:7:11:88', 'cx:work:7:11:9']),
      );
    },
  );
  test(
    'partial course sync retains old work and last successful sync time',
    () async {
      TestStorageSeeder.empty();
      final repository = LocalAssignmentRepository();
      await repository.mergeAndSave([_assignment(id: 'cx:one', title: '第一课')]);
      final previous = await repository.lastSyncAt();
      final client = _FakeChaoxingClient([
        _assignment(id: 'cx:two', title: '第二课'),
      ])..lastSyncWarning = '部分课程读取失败';
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.sync.syncAssignments();
      expect(store.session.error, '部分课程读取失败');
      expect(
        store.home.assignments.map((a) => a.id),
        unorderedEquals(['cx:one', 'cx:two']),
      );
      expect(store.sync.lastSyncAt, previous);
    },
  );

  test(
    'course notice read failure is partial without losing homework',
    () async {
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _NoticeSourceClient(SyncSourcePhase.partial),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();

      expect(store.home.assignments.single.id, 'cx:work:1:2:3');
      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(store.sync.syncReport.summary, '部分课程通知未更新');
      expect(store.sync.syncReport.issues.single.stage, 'courseNotice');
      final presentation = HomeSyncPresentation.from(
        store.sync.syncReport,
        loading: false,
        hasCache: true,
        hasPreviousData: true,
        now: DateTime.now(),
        successAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      expect(presentation.summary, '部分课程通知未更新');
      expect(presentation.showCached, isFalse);
    },
  );

  test('partial course notice keeps old cache and local read state', () async {
    TestStorageSeeder.empty();
    final repository = LocalAssignmentRepository();
    await repository.activateAccount('student');
    final oldNotice = CourseNotice(
      id: 'cx:notice:${'a' * 64}',
      courseName: '高等数学',
      title: '旧通知',
      platformUnread: true,
      localRead: true,
      lastSyncedAt: DateTime.utc(2030, 5, 19),
    );
    final newNotice = CourseNotice(
      id: 'cx:notice:${'b' * 64}',
      courseName: '高等数学',
      title: '新通知',
      platformUnread: true,
      lastSyncedAt: DateTime.utc(2030, 5, 20),
    );
    await repository.saveCourseNotices(
      CourseNoticeCollection(items: [oldNotice]),
      'student',
    );
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(account: 'student'),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      repository: repository,
      chaoxingClient: _NoticeSourceClient(
        SyncSourcePhase.partial,
        notices: [newNotice],
      ),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await store.sync.syncAssignments();

    expect(store.home.assignments.single.id, 'cx:work:1:2:3');
    expect(store.sync.syncReport.summary, '部分课程通知未更新');
    expect(
      store.courses.courseNotices.items.map((notice) => notice.id),
      containsAll([oldNotice.id, newNotice.id]),
    );
    expect(
      store.courses.courseNotices.items
          .singleWhere((notice) => notice.id == oldNotice.id)
          .localRead,
      isTrue,
    );
    expect(
      (await repository.loadCourseNotices()).items.map((notice) => notice.id),
      containsAll([oldNotice.id, newNotice.id]),
    );
  });

  test(
    'concurrent markNoticeLocalRead paused mid-save and syncAssignments preserves both read state and new notice (P3-1)',
    () async {
      TestStorageSeeder.empty();
      final repository = _GatedNoticeSaveRepository();
      await repository.activateAccount('student');
      final oldNotice = CourseNotice(
        id: 'cx:notice:${'a' * 64}',
        courseName: '高等数学',
        title: '旧通知',
        platformUnread: true,
        localRead: false,
        lastSyncedAt: DateTime.utc(2030, 5, 19),
      );
      final incomingOldUnread = CourseNotice(
        id: oldNotice.id,
        courseName: '高等数学',
        title: '旧通知',
        platformUnread: true,
        localRead: false,
        lastSyncedAt: DateTime.utc(2030, 5, 20),
      );
      final newNotice = CourseNotice(
        id: 'cx:notice:${'b' * 64}',
        courseName: '高等数学',
        title: '新通知',
        platformUnread: true,
        lastSyncedAt: DateTime.utc(2030, 5, 20),
      );
      await repository.saveCourseNotices(
        CourseNoticeCollection(items: [oldNotice]),
        'student',
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: _NoticeSourceClient(
          SyncSourcePhase.success,
          notices: [incomingOldUnread, newNotice],
        ),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(
        store.courses.courseNotices.items
            .singleWhere((notice) => notice.id == oldNotice.id)
            .localRead,
        isFalse,
      );

      repository.gateNextSave = true;
      final readFuture = store.courses.markNoticeLocalRead(oldNotice.id);
      await repository.firstGatedSaveStarted.future;
      final syncFuture = store.sync.syncAssignments();
      await Future<void>.delayed(Duration.zero);
      expect(repository.gatedSaveCount, 1);

      repository.releaseFirstGatedSave.complete();
      expect(await readFuture, isTrue);
      await syncFuture;

      for (final collection in [
        store.courses.courseNotices,
        await repository.loadCourseNotices(),
      ]) {
        expect(
          collection.items.map((notice) => notice.id),
          containsAll([oldNotice.id, newNotice.id]),
        );
        expect(
          collection.items
              .singleWhere((notice) => notice.id == oldNotice.id)
              .localRead,
          isTrue,
        );
        expect(
          collection.items
              .singleWhere((notice) => notice.id == newNotice.id)
              .localRead,
          isFalse,
        );
      }
    },
  );

  test(
    'concurrent syncAssignments paused mid-fetch and markNoticeLocalRead preserves both new notice and read state (P3-1)',
    () async {
      TestStorageSeeder.empty();
      final repository = LocalAssignmentRepository();
      await repository.activateAccount('student');
      final oldNotice = CourseNotice(
        id: 'cx:notice:${'a' * 64}',
        courseName: '高等数学',
        title: '旧通知',
        platformUnread: true,
        localRead: false,
        lastSyncedAt: DateTime.utc(2030, 5, 19),
      );
      final incomingOldUnread = CourseNotice(
        id: oldNotice.id,
        courseName: '高等数学',
        title: '旧通知',
        platformUnread: true,
        localRead: false,
        lastSyncedAt: DateTime.utc(2030, 5, 20),
      );
      final newNotice = CourseNotice(
        id: 'cx:notice:${'b' * 64}',
        courseName: '高等数学',
        title: '新通知',
        platformUnread: true,
        lastSyncedAt: DateTime.utc(2030, 5, 20),
      );
      await repository.saveCourseNotices(
        CourseNoticeCollection(items: [oldNotice]),
        'student',
      );
      final client = _GatedNoticeFetchClient(
        SyncSourcePhase.success,
        notices: [incomingOldUnread, newNotice],
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final syncFuture = store.sync.syncAssignments();
      await client.fetchStarted.future;
      final readFuture = store.courses.markNoticeLocalRead(oldNotice.id);
      await Future<void>.delayed(Duration.zero);

      client.releaseFetch.complete();
      await syncFuture;
      expect(await readFuture, isTrue);

      for (final collection in [
        store.courses.courseNotices,
        await repository.loadCourseNotices(),
      ]) {
        expect(
          collection.items.map((notice) => notice.id),
          containsAll([oldNotice.id, newNotice.id]),
        );
        expect(
          collection.items
              .singleWhere((notice) => notice.id == oldNotice.id)
              .localRead,
          isTrue,
        );
      }
    },
  );

  test(
    'non-session operation clears legacy facade error without wiping SessionReadPort typed error',
    () async {
      TestStorageSeeder.empty();
      final repository = LocalAssignmentRepository();
      await repository.activateAccount('student');
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: _NoticeSourceClient(SyncSourcePhase.success),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.session.loginChaoxing(
        account: 'student',
        password: 'pw',
        agreementAccepted: false,
      );
      expect(store.session.operationError, '请先阅读并同意服务协议和隐私协议');
      expect(
        store.session.contextListenable.value.errorMessage,
        '请先阅读并同意服务协议和隐私协议',
      );

      await store.sync.syncAssignments();
      expect(store.session.operationError, isNull);
      expect(
        store.session.contextListenable.value.errorMessage,
        '请先阅读并同意服务协议和隐私协议',
      );
    },
  );

  test(
    'pin save failure survives subsequent failing and succeeding syncs until cleared by a pin operation (P3 §2.4)',
    () async {
      TestStorageSeeder.autoSyncDisabled();
      final repository = _FailingPinSaveRepository();
      await repository.activateAccount('student');
      final targetWork = _assignment(id: 'cx:work:1:2:3', title: '新作业');
      await repository.mergeAndSave(<Assignment>[targetWork]);
      final client = _MutableSyncClient(<Assignment>[targetWork]);
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(
          account: 'student',
          password: 'pw',
        ),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
        manageBackgroundSchedule: true,
        clock: () => DateTime(2026, 5, 26, 12),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.home.canTogglePin(targetWork), isTrue);

      repository.failPinSaves = true;
      expect(await store.home.togglePin(targetWork), isFalse);
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
      expect(store.session.operationError, isNull);

      // 1. Failing sync shows sync failure while keeping pinSaveError intact.
      client.shouldFail = true;
      await store.sync.syncAssignments();
      expect(store.syncController.errorMessage, '模拟读取失败');
      expect(store.session.operationError, '模拟读取失败');
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

      // 2. Subsequent successful sync clears sync error without leaking pinSaveError into operationError.
      client.shouldFail = false;
      await store.sync.syncAssignments();
      expect(store.syncController.error, isNull);
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
      expect(store.session.operationError, isNull);

      // 3. Only a pin-domain operation clears the pin save error.
      repository.failPinSaves = false;
      expect(await store.home.togglePin(targetWork), isTrue);
      expect(store.home.pinSaveError, isNull);
      expect(store.session.operationError, isNull);
    },
  );

  testWidgets(
    'decoupled pinSaveError does not poison calendar refresh or course follow undo, and active sync error does not mask new pin failure copy',
    (tester) async {
      await initializeDateFormatting('zh_CN');
      TestStorageSeeder.autoSyncDisabled();
      final now = DateTime(2026, 5, 26, 12, 0, 5);
      final repository = _FailingPinSaveRepository();
      await repository.activateAccount('student');
      const course = CourseRef(courseId: '1', clazzId: '2', name: '高等数学');
      await repository.saveCourses(const <CourseRef>[
        course,
      ], account: 'student');
      final targetWork = _assignment(id: 'cx:work:1:2:3', title: '高数作业');
      await repository.mergeAndSave(<Assignment>[targetWork]);
      final client = _MutableSyncClient(<Assignment>[targetWork]);
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(
          account: 'student',
          password: 'pw',
        ),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
        manageBackgroundSchedule: true,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final todo = ManualEntry(
        id: 'todo-pin-1',
        title: '带考证入场',
        kind: 'todo',
        at: now.add(const Duration(hours: 2)),
      );
      expect(
        await store.notebook.saveNotebook(
          (_) => StudyNotebook(entries: <ManualEntry>[todo]),
          store.session.accountEpoch,
        ),
        isTrue,
      );

      // Trigger a pin save failure first so store.home.pinSaveError is populated.
      repository.failPinSaves = true;
      expect(await store.home.togglePin(targetWork), isFalse);
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
      expect(store.session.operationError, isNull);

      // (1a) Calendar refresh succeeds and shows "本次刷新已完成", while pinSaveError stays readable.
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(body: CalendarScreen(clock: () => now)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(find.textContaining('本次刷新已完成（12:00:05）'), findsOneWidget);
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

      // (1b) Course follow toggle succeeds and keeps "撤销" action while pinSaveError stays readable.
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: CourseListScreen(clock: () => now),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(store.home.follows(course.key), isFalse);
      expect(find.text('撤销'), findsOneWidget);
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

      // (2) With an active sync failure on store.session.operationError, a new pin failure shows pin copy rather than stale sync error.
      client.shouldFail = true;
      await store.sync.syncAssignments();
      expect(store.session.operationError, '模拟读取失败');

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: ManualAgendaScreen(clock: () => now),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.text('带考证入场'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('置顶'));
      await tester.pumpAndSettle();
      expect(find.text('置顶更改未保存，请稍后重试'), findsOneWidget);
      expect(find.text('模拟读取失败'), findsNothing);
      expect(store.session.operationError, '模拟读取失败');
      expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
    },
  );

  test(
    'cold-start restoreSession consumes notificationClickMissingV1 once and preserves message on facade across account sync-memory reset until user sync',
    () async {
      const missingCopy = '该提醒对应的课业已不存在';
      TestStorageSeeder.seed(
        autoSyncIntervalMinutes: 0,
        extra: const <String, Object>{
          StorageKeyRegistry.notificationClickMissingV1: missingCopy,
        },
      );
      final repository = LocalAssignmentRepository();
      await repository.activateAccount('student');
      final targetWork = _assignment(id: 'cx:work:1:2:9', title: '既有作业');
      await repository.mergeAndSave(<Assignment>[targetWork]);
      final client = _MutableSyncClient(<Assignment>[targetWork]);
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(
          account: 'student',
          password: 'pw',
        ),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
        manageBackgroundSchedule: false,
        clock: () => DateTime(2026, 5, 26, 12),
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      // Preference key was consumed once and removed from SharedPreferences.
      expect(
        await const NativeSharedPrefsAdapter()
            .consumeNotificationClickMissingMessage(),
        isNull,
      );
      // Facade still exposes the exact session notice after _restoreAccountData's sync reset.
      expect(store.session.operationError, missingCopy);
      expect(store.session.error, missingCopy);

      // Subsequent user-initiated sync clears the old facade notice via onQueuedOperationStart.
      await store.sync.syncAssignments();
      expect(store.session.operationError, isNull);
      expect(store.session.error, isNull);
    },
  );

  test(
    'course notice cache save failure is partial after homework save',
    () async {
      TestStorageSeeder.empty();
      final repository = _FailingNoticeSaveRepository();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: _NoticeSourceClient(SyncSourcePhase.success),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();

      expect(store.home.assignments.single.id, 'cx:work:1:2:3');
      expect(repository.noticeSaveAttempts, 1);
      expect(store.sync.syncReport.phase, SyncPhase.partial);
      expect(
        store.sync.syncReport.issues.any(
          (issue) =>
              issue.stage == 'persistence' && issue.message.contains('课程通知缓存'),
        ),
        isTrue,
      );
      expect(store.sync.syncReport.summary, '作业数据已保存，但同步状态记录需要处理');
    },
  );

  test(
    'overlapping refreshes share one fetch and logout clears its result',
    () async {
      TestStorageSeeder.empty();
      final client = _DelayedClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      final first = store.sync.syncAssignments();
      final second = store.sync.syncAssignments();
      // Wait until the coalesced fetch is actually in flight before logging out;
      // a sync cancelled before starting now aborts cleanly without fetching.
      await client.started.future;
      final logout = store.session.logout();
      client.response.complete([_assignment(id: 'cx:one', title: '第一课')]);
      await Future.wait([first, second, logout]);
      expect(client.fetchCount, 1);
      expect(store.session.error, isNull);
      expect(store.session.isAuthenticated, isFalse);
      expect(store.home.assignments, isEmpty);
      expect(
        await (store.accountSessionRepository as LocalAssignmentRepository)
            .loadJournal(),
        isEmpty,
      );
      expect(store.sync.lastSyncAt, isNull);
    },
  );

  test(
    'syncAssignments cancelled immediately by logout before fetch starts aborts with zero fetches',
    () async {
      TestStorageSeeder.empty();
      final client = _DelayedClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final sync = store.sync.syncAssignments();
      final logout = store.session.logout();
      await Future.wait([sync, logout]);
      expect(client.fetchCount, 0);
      expect(store.session.isAuthenticated, isFalse);
    },
  );

  for (final retryAfterAuthFailure in [false, true]) {
    test(
      'sync cancellation during password read prevents login '
      '(${retryAfterAuthFailure ? 'authentication retry' : 'initialization'})',
      () async {
        TestStorageSeeder.empty();
        final session = _BlockingPasswordStore();
        final client = _SyncInterleaveClient()
          ..needsInitialization = !retryAfterAuthFailure;
        client.onFetch = () {
          if (retryAfterAuthFailure && client.fetchCount == 1) {
            throw const ChaoxingAuthenticationException();
          }
        };
        final store = JournalTestHarness.createControllers(
          sessionStore: session,
          chaoxingClient: client,
          notificationService: FakeNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        final sync = store.sync.syncAssignments();
        await session.passwordReadStarted.future;
        store.cancelSynchronization();
        session.passwordResult.complete('password');
        await sync;

        expect(client.loginCount, 0);
        expect(client.fetchCount, retryAfterAuthFailure ? 1 : 0);
        expect(store.sync.syncReport.phase, SyncPhase.cancelled);
        expect(store.sync.lastSyncAt, isNull);
      },
    );
  }

  test(
    'sync cancellation during login clears the late session and skips retry',
    () async {
      TestStorageSeeder.empty();
      final loginResult = Completer<ChaoxingLoginResult>();
      final client = _SyncInterleaveClient()..loginResult = loginResult.future;
      final session = _MemorySessionStore(
        account: 'student',
        password: 'password',
      );
      client.onFetch = () {
        if (client.fetchCount == 1) {
          throw const ChaoxingAuthenticationException();
        }
      };
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        chaoxingClient: client,
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final sync = store.sync.syncAssignments();
      await client.loginStarted.future;
      store.cancelSynchronization();
      loginResult.complete(
        const ChaoxingLoginResult(success: true, displayName: '迟到的资料'),
      );
      await sync;

      expect(client.clearSessionCount, 1);
      expect(client.fetchCount, 1);
      expect(session.accountSaveCount, 0);
      expect(store.session.profileDisplayName, 'student');
      expect(store.sync.syncReport.phase, SyncPhase.cancelled);
    },
  );

  test(
    'sync cancellation while waiting for the course write lease keeps cache',
    () async {
      TestStorageSeeder.empty();
      final gateway = _GatedWriteLeaseGateway();
      final repository = LocalAssignmentRepository(
        backgroundReminderGateway: gateway,
      );
      await repository.activateAccount('student');
      await repository.saveCourses(const [
        CourseRef(courseId: '1', clazzId: '2', name: '已缓存课程'),
      ], account: 'student');
      final client = _SyncInterleaveClient();
      client.onFetch = () {
        client.hasCourseResponse = true;
        client.courses = const [
          ChaoxingCourseRef(courseId: '2', clazzId: '3', courseName: '迟到的课程'),
        ];
        gateway.gateNextWrite = true;
      };
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        repository: repository,
        chaoxingClient: client,
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      repository.crossEngineLockEnabled = true;
      expect(store.courses.courses.map((course) => course.key), ['1:2']);

      final sync = store.sync.syncAssignments();
      await gateway.writeLeaseStarted.future;
      store.cancelSynchronization();
      gateway.writeLease.complete(true);
      await sync;

      final cached = await repository.loadCourses(account: 'student');
      expect(cached.map((course) => course.key), ['1:2']);
      expect(store.courses.courses.map((course) => course.key), ['1:2']);
      expect(store.sync.syncReport.phase, SyncPhase.cancelled);
    },
  );

  test(
    'late sync lease denial leaves logged-out warnings and listeners alone',
    () async {
      TestStorageSeeder.empty();
      final gateway = _GatedSyncAcquireGateway();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final sync = store.sync.syncAssignments();
      await gateway.acquireStarted.future;
      await store.session.logout();
      expect(store.session.isAuthenticated, isFalse);
      var lateNotifications = 0;
      final mergedListeners = Listenable.merge(<Listenable>[
        store.sync.listenable,
        store.home.listenable,
        store.courses.listenable,
        store.reminders.listenable,
        store.session.contextListenable,
      ]);
      mergedListeners.addListener(() => lateNotifications++);

      gateway.acquire.complete(
        const SyncLeaseResult(
          acquired: false,
          waited: true,
          lastAttemptAt: null,
          lastFullSuccessAt: null,
        ),
      );
      await sync;

      expect(store.reminders.backgroundWarning, isNull);
      expect(store.sync.serviceWarnings, isEmpty);
      expect(lateNotifications, 0);
    },
  );

  test(
    'late sync lease release failure leaves logged-out warnings clean',
    () async {
      TestStorageSeeder.empty();
      final gateway = _GatedSyncReleaseGateway();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
        manageBackgroundSchedule: false,
        clock: () => DateTime(2026, 11, 27, 3),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final sync = store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.daytime,
      );
      await gateway.releaseStarted.future;
      await store.session.logout();
      expect(store.session.isAuthenticated, isFalse);
      expect(store.sync.serviceWarnings, isEmpty);
      expect(store.reminders.backgroundWarning, isNull);

      gateway.release.completeError(StateError('旧租约释放未确认'));
      await sync;
      expect(store.sync.serviceWarnings, isEmpty);
      expect(store.reminders.backgroundWarning, isNull);
    },
  );

  test('syncAssignments stores Chaoxing homework', () async {
    TestStorageSeeder.empty();
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        account: 'student',
        password: 'password',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: _FakeChaoxingClient([
        _assignment(id: 'cx:activity:1', title: '学习通作业'),
      ]),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await store.sync.syncAssignments();

    expect(store.session.error, isNull);
    expect(store.home.assignments.map((item) => item.id), ['cx:activity:1']);
  });

  test('failed sync preserves cached Chaoxing homework', () async {
    TestStorageSeeder.empty();
    final repository = LocalAssignmentRepository();
    final oldChaoxing = _assignment(id: 'cx:activity:old', title: '旧学习通作业');
    await repository.mergeAndSave([oldChaoxing]);
    final store = JournalTestHarness.createControllers(
      sessionStore: _MemorySessionStore(
        account: 'student',
        password: 'password',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      repository: repository,
      chaoxingClient: _FailingFetchChaoxingClient(),
    );
    addTearDown(store.dispose);
    await store.restoreSession();

    await store.sync.syncAssignments();

    expect(store.session.error, contains('学习通临时失败'));
    expect(
      store.home.assignments.map((item) => item.id),
      unorderedEquals(['cx:activity:old']),
    );
  });

  test(
    'sync context includes hidden assignments for deadline reconciliation',
    () async {
      TestStorageSeeder.empty();
      final repository = LocalAssignmentRepository();
      final hidden = _assignment(
        id: 'cx:activity:7:11:88',
        title: '隐藏课堂题',
      ).copyWith(status: 'submitted');
      await repository.mergeAndSave([hidden]);
      await repository.updateCompletion(hidden.id, true);
      final client = _InspectingClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncAssignments();

      expect(client.previousIds, contains(hidden.id));
      expect(client.trackedIds, contains(hidden.id));
      expect(store.home.hiddenAssignments.single.deadlineAt, hidden.deadlineAt);
    },
  );

  test(
    'hidden exam group stays hidden when a new notice is discovered',
    () async {
      TestStorageSeeder.empty();
      final formal = _exam(id: 'cx:exam:1:2:3', examId: '3', title: '高等数学期末考试');
      final noticeA = _exam(
        id: 'cx:examNotice:inbox:701',
        examId: '701',
        related: '3',
        notice: true,
        title: '考试通知 A',
      );
      final noticeB = _exam(
        id: 'cx:examNotice:inbox:702',
        examId: '702',
        related: '3',
        notice: true,
        title: '考试通知 B',
      );
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: _FakeChaoxingClient(const []),
      );
      addTearDown(store.dispose);
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([formal, noticeA, noticeB]);
      await store.restoreSession();

      expect(store.home.courseworkGroups, hasLength(1));
      expect(store.home.courseworkGroups.single.sourceCount, 3);
      expect(store.home.statsAssignments.single.id, formal.id);
      await store.home.setAssignmentsHidden([
        formal.id,
        noticeA.id,
        noticeB.id,
      ], true);
      expect(store.home.hiddenCourseworkGroups.single.sourceCount, 3);
      expect(store.home.courseAssignments, isEmpty);
      expect(store.home.statsAssignments, isEmpty);

      final newNotice = _exam(
        id: 'cx:examNotice:inbox:703',
        examId: '703',
        related: '3',
        notice: true,
        title: '考试通知 C',
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([newNotice]);
      await store.refreshAssignments();

      expect(
        store.home.assignments.map((item) => item.id),
        contains(newNotice.id),
      );
      expect(store.home.hiddenCourseworkGroups.single.sourceCount, 4);
      expect(store.home.courseAssignments, isEmpty);
      expect(store.home.statsAssignments, isEmpty);

      await store.home.setCourseworkGroupHidden(
        store.home.hiddenCourseworkGroups.single,
        false,
      );
      expect(store.home.hiddenCourseworkGroups, isEmpty);
      expect(store.home.courseworkGroups.single.sourceCount, 4);
      expect(store.home.statsAssignments.single.id, formal.id);
    },
  );

  test(
    'deadline alert tracks official advance/unknown->72h per account, ignores manual/extension/backup/fail, and preserves unacknowledged on write error',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime.utc(2026, 11, 20, 4);
      final client = _MutableSyncClient([
        Assignment(
          id: 'cx:work:1:2:10',
          courseName: '操作系统',
          title: '实验报告一',
          deadlineAt: now.add(const Duration(days: 5)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
        Assignment(
          id: 'cx:work:1:2:11',
          courseName: '计算机网络',
          title: '抓包实验',
          deadlineAt: null,
          deadlineTrusted: false,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ]);
      final repo = _FailingAckRepository();
      JournalControllers makeBoundStore(String account) =>
          JournalTestHarness.createControllers(
            sessionStore: _MemorySessionStore(account: account, password: 'pw'),
            notificationService: FakeNotificationService(),
            widgetSnapshotService: FakeWidgetSnapshotService(),
            repository: repo,
            chaoxingClient: client,
            clock: () => now,
          );

      var store = makeBoundStore('student-a');
      await store.restoreSession();
      // Baseline sync creates no alerts.
      await store.sync.syncAssignments();
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:10')!,
        ),
        isNull,
      );

      // Manual deadline change does not trigger teacher advance alert.
      expect(
        await store.home.setManualDeadline(
          store.home.findAssignment('cx:work:1:2:11')!,
          now.add(const Duration(hours: 12)),
        ),
        isTrue,
      );
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:11')!,
        ),
        isNull,
      );

      // Failed sync & backup restore do not trigger alerts.
      client.shouldFail = true;
      await store.sync.syncAssignments();
      client.shouldFail = false;
      final backup = BackupSnapshot.create(
        owner: BackupSnapshot.ownerFor('student-a'),
        createdAt: now,
        records: [
          Assignment(
            id: 'cx:work:1:2:99',
            courseName: '备份课',
            title: '旧备份作业',
            deadlineAt: now.add(const Duration(hours: 10)),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ],
        hidden: const {},
        courses: const [],
        unfollowed: const {},
        reminderOffsets: const [120],
        autoSyncIntervalMinutes: 60,
        personal: PersonalWorkspace(),
        notebook: StudyNotebook(),
      );
      expect(await store.session.restoreLocalBackup(backup), isTrue);
      expect(store.sync.changes, isEmpty);

      // Next sync: 10 is moved earlier (+5d -> +2d); 11 gets unknown->within 72h.
      now = now.add(const Duration(hours: 1));
      client.nextAssignments = [
        Assignment(
          id: 'cx:work:1:2:10',
          courseName: '操作系统',
          title: '实验报告一',
          deadlineAt: now.add(const Duration(days: 2)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
        Assignment(
          id: 'cx:work:1:2:11',
          courseName: '计算机网络',
          title: '抓包实验',
          deadlineAt: now.add(const Duration(hours: 36)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ];
      await store.sync.syncAssignments();
      final hw10 = store.home.findAssignment('cx:work:1:2:10')!;
      final hw11 = store.home.findAssignment('cx:work:1:2:11')!;
      final alert10 = store.home.activeDeadlineAlertFor(hw10);
      final alert11 = store.home.activeDeadlineAlertFor(hw11);
      expect(alert10, isNotNull);
      expect(alert11, isNotNull);

      // Persistence failure leaves badge unacknowledged.
      repo.failAckWrites = true;
      expect(
        await store.home.acknowledgeDeadlineAlert(alert10!.effectiveChangeId),
        isFalse,
      );
      expect(
        store.home.activeDeadlineAlertFor(hw10)?.effectiveChangeId,
        alert10.effectiveChangeId,
      );
      repo.failAckWrites = false;

      // Succeeding persist hides alert across cold restart of same account.
      expect(
        await store.home.acknowledgeDeadlineAlert(alert10.effectiveChangeId),
        isTrue,
      );
      expect(store.home.activeDeadlineAlertFor(hw10), isNull);
      store.dispose();

      store = makeBoundStore('student-a');
      await store.restoreSession();
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:10')!,
        ),
        isNull,
      );
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:11')!,
        ),
        isNotNull,
      );

      // Later official advance event on 10 requires fresh confirmation; extension clears it.
      now = now.add(const Duration(hours: 2));
      client.nextAssignments = [
        Assignment(
          id: 'cx:work:1:2:10',
          courseName: '操作系统',
          title: '实验报告一',
          deadlineAt: now.add(const Duration(hours: 18)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ];
      await store.sync.syncAssignments();
      final alert10Second = store.home.activeDeadlineAlertFor(
        store.home.findAssignment('cx:work:1:2:10')!,
      );
      expect(alert10Second, isNotNull);
      expect(
        alert10Second!.effectiveChangeId,
        isNot(alert10.effectiveChangeId),
      );

      // Teacher extending 10 cancels urgent advance alert.
      now = now.add(const Duration(hours: 1));
      client.nextAssignments = [
        Assignment(
          id: 'cx:work:1:2:10',
          courseName: '操作系统',
          title: '实验报告一',
          deadlineAt: now.add(const Duration(days: 6)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ];
      await store.sync.syncAssignments();
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:10')!,
        ),
        isNull,
      );

      // Account switch isolates change acks & logs.
      client.nextAssignments = const [];
      await store.session.loginChaoxing(
        account: 'student-b',
        password: 'pw',
        agreementAccepted: true,
      );
      expect(store.session.account, 'student-b');
      expect(store.sync.changes, isEmpty);
      await store.session.loginChaoxing(
        account: 'student-a',
        password: 'pw',
        agreementAccepted: true,
      );
      expect(store.session.account, 'student-a');
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:10')!,
        ),
        isNull,
      );
      expect(
        store.home.activeDeadlineAlertFor(
          store.home.findAssignment('cx:work:1:2:11')!,
        ),
        isNotNull,
      );
      store.dispose();
    },
  );

  test(
    'Phase 3D sync scopes separate current vs full timestamps, keep skipped course data intact, bootstrap ungrouped first sync, and preserve verification scope',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime(2026, 11, 20, 12);
      final requestedCourseIds = <String>[];
      var accountExamRequests = 0;
      var triggerVerificationOnAll = false;
      var triggerCurrentVerification = false;
      var rawCourses = [
        {
          'courseId': '1',
          'clazzId': '10',
          'courseName': '本学期算法',
          'folderName': '2026年秋',
        },
        {
          'courseId': '2',
          'clazzId': '20',
          'courseName': '往期高数',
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
                    data: {'courses': rawCourses},
                  ),
                );
                return;
              }
              final cid =
                  o.uri.queryParameters['courseId'] ??
                  o.uri.queryParameters['courseid'];
              if (cid != null) requestedCourseIds.add('$path:$cid');
              if ((triggerVerificationOnAll && cid == '2') ||
                  (triggerCurrentVerification && cid == '1')) {
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: '<html><p>请完成安全验证</p></html>',
                  ),
                );
                return;
              }
              if (path == '/visit/stucoursemiddle') {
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
                final workId = cid == '2' ? 'past99' : 'curr1';
                final title = cid == '2' ? '往期刷新作业' : '本周作业';
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data:
                        '<li onclick="goTask(this);" data="https://mooc1.chaoxing.com/work/task?courseId=$cid&classId=${cid}0&workId=$workId"><p class="overHidden2 fl">$title</p><p class="status fl">未提交</p></li>',
                  ),
                );
                return;
              }
              if (path == '/work/task' || path.contains('/mooc2/work/')) {
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: cid == '2'
                        ? '截止时间：2025-11-20 20:00'
                        : '截止时间：2026-11-28 20:00',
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
                accountExamRequests++;
                final refer = Uri.encodeComponent(
                  '/exam-ans/exam/test/examcode/examnotes?courseId=1&classId=10&examId=500',
                );
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data:
                        '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  <tr class="dataTr">
    <td>1</td><td>全国统考</td><td>2026-12-01 09:00 至 2026-12-01 11:00</td><td>120</td><td>未开始</td><td>未交</td><td>--</td><td>线上</td>
    <td><a href="javascript:;" onclick="go('https://mooc1-api.chaoxing.com/exam-ans/mycourse/transfer?moocId=1&amp;clazzid=10&amp;refer=$refer', stopExam)">查看</a></td>
  </tr>
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''',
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
      final pastWork = Assignment(
        id: 'cx:work:2:20:cached',
        courseName: '往期高数',
        title: '往期缓存习题',
        deadlineAt: DateTime.utc(2025, 11, 20),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2025, 11, 1),
      );
      final pastExam = Assignment(
        id: 'cx:exam:2:20:88',
        source: AssignmentSource.exam,
        courseName: '往期高数',
        title: '往期考试',
        deadlineAt: DateTime.utc(2025, 11, 22),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.utc(2025, 11, 1),
        exam: ExamInfo(
          examId: '88',
          courseId: '2',
          clazzId: '20',
          startAt: DateTime.utc(2025, 11, 22, 1),
          endAt: DateTime.utc(2025, 11, 22, 3),
          startTrusted: true,
          endTrusted: true,
          lifecycle: 'ended',
        ),
      );
      await repo.mergeAndSave([pastWork, pastExam], completeSync: false);

      final client = _ScopedSyncClient(
        dio: dio,
        enableClassroomTasks: false,
        wait: (_) async {},
      );
      final store = JournalTestHarness.createControllers(
        repository: repo,
        sessionStore: _MemorySessionStore(account: 'student', password: 'pw'),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.sync.syncDeepCheck();

      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.current);
      expect(store.sync.syncReport.plannedCourses, 1);
      expect(store.sync.syncReport.skippedCourses, 1);
      expect(store.sync.syncReport.lastCurrentSuccessAt, isNotNull);
      expect(store.sync.syncReport.lastFullSuccessAt, isNull);
      expect(store.sync.lastSyncAt, isNull);
      expect(requestedCourseIds.any((e) => e.endsWith(':2')), isFalse);
      expect(accountExamRequests, 1);
      // Skipped course cached work & exam remain completely untouched.
      expect(store.home.findAssignment(pastWork.id)?.status, 'pending');
      expect(store.home.findAssignment(pastExam.id)?.status, 'pending');
      expect(store.home.findAssignment('cx:exam:1:10:500'), isNotNull);

      final currentSuccessBeforeTargeted =
          store.sync.syncReport.lastCurrentSuccessAt!;

      // Targeted sync touches only course 2:20 and preserves both current & full timestamps.
      requestedCourseIds.clear();
      await store.sync.syncTargetedCourses({'2:20'});
      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.targeted);
      expect(store.sync.syncReport.plannedCourses, 1);
      expect(store.sync.syncReport.skippedCourses, 1);
      expect(requestedCourseIds.any((e) => e.endsWith(':1')), isFalse);
      expect(requestedCourseIds.any((e) => e.endsWith(':2')), isTrue);
      expect(accountExamRequests, 1);
      expect(
        store.sync.syncReport.lastCurrentSuccessAt,
        currentSuccessBeforeTargeted,
      );
      expect(store.sync.syncReport.lastFullSuccessAt, isNull);

      triggerCurrentVerification = true;
      await store.syncController.syncAssignmentsForTrigger(
        BackgroundSyncTrigger.foregroundDue,
      );
      expect(
        store.sync.syncReport.issues.any(
          (issue) => issue.kind == SyncIssueKind.verificationRequired,
        ),
        isTrue,
      );
      triggerCurrentVerification = false;
      requestedCourseIds.clear();
      final daytime = now;
      now = DateTime(2026, 11, 20, 3);
      await store.sync.retryLastSyncAfterVerification();
      now = daytime;
      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.current);
      expect(store.sync.syncReport.timingSummary?.mode.name, 'foregroundDue');
      expect(
        store.sync.syncReport.issues.any(
          (issue) => issue.kind == SyncIssueKind.verificationRequired,
        ),
        isFalse,
      );
      expect(requestedCourseIds.any((item) => item.endsWith(':2')), isFalse);
      expect(requestedCourseIds.any((item) => item.endsWith(':1')), isTrue);

      // Full scan touches both courses and advances both timestamps; verification retry preserves 'all' scope.
      triggerVerificationOnAll = true;
      await store.sync.syncAllTerms();
      expect(
        store.sync.syncReport.issues.any(
          (i) => i.kind == SyncIssueKind.verificationRequired,
        ),
        isTrue,
      );
      triggerVerificationOnAll = false;
      requestedCourseIds.clear();
      await store.sync.retryLastSyncAfterVerification();
      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.all);
      expect(store.sync.syncReport.plannedCourses, 2);
      expect(store.sync.syncReport.skippedCourses, 0);
      expect(store.sync.syncReport.lastCurrentSuccessAt, isNotNull);
      expect(store.sync.syncReport.lastFullSuccessAt, isNotNull);
      expect(store.sync.lastSyncAt, isNotNull);

      triggerVerificationOnAll = true;
      await store.sync.syncAllTerms();
      expect(
        store.sync.syncReport.issues.any(
          (issue) => issue.kind == SyncIssueKind.verificationRequired,
        ),
        isTrue,
      );
      // The displayed report was reloaded and no longer belongs to the retry descriptor.
      store.replaceSyncReportForTest(store.sync.syncReport.copyWith());
      triggerVerificationOnAll = false;
      await store.sync.retryLastSyncAfterVerification();
      expect(store.sync.syncReport.syncScope, AssignmentSyncScope.current);
      expect(store.sync.syncReport.timingSummary?.mode.name, 'quickManual');

      // First-run ungrouped folder still participates in current scope bootstrap.
      rawCourses = [
        {
          'courseId': '3',
          'clazzId': '30',
          'courseName': '自定义分组课',
          'folderName': '大二专业课',
        },
      ];
      await store.sync.syncDeepCheck();
      expect(store.sync.syncReport.plannedCourses, 1);
      expect(store.sync.syncReport.skippedCourses, 0);
    },
  );
}

Assignment _assignment({required String id, required String title}) {
  return Assignment(
    id: id,
    courseName: '高等数学',
    title: title,
    deadlineAt: DateTime(2026, 5, 28, 22),
    requirementsText: '完成后提交',
    status: 'pending',
    lastSyncedAt: DateTime(2026, 5, 25, 12),
  );
}

Assignment _exam({
  required String id,
  required String examId,
  String? related,
  bool notice = false,
  required String title,
}) => Assignment(
  id: id,
  source: AssignmentSource.exam,
  exam: ExamInfo(
    examId: examId,
    relatedExamId: related,
    courseId: '1',
    clazzId: '2',
    startAt: DateTime.utc(2026, 11, 20, 1),
    endAt: DateTime.utc(2026, 11, 20, 2),
    startTrusted: !notice,
    endTrusted: !notice,
    lifecycle: notice ? 'unknown' : 'scheduled',
    noticeOnly: notice,
  ),
  courseName: '高等数学',
  title: title,
  deadlineAt: null,
  requirementsText: '',
  status: 'unknown',
  lastSyncedAt: DateTime.utc(2026, 11, 16, 8),
);

class _DelayedClient extends ChaoxingLocalClient {
  final started = Completer<void>();
  final response = Completer<List<Assignment>>();
  int fetchCount = 0;

  @override
  Future<List<Assignment>> fetchAssignments() {
    fetchCount++;
    started.complete();
    return response.future;
  }
}

class _SyncInterleaveClient extends ChaoxingLocalClient {
  bool needsInitialization = false;
  int loginCount = 0;
  int fetchCount = 0;
  int clearSessionCount = 0;
  final loginStarted = Completer<void>();
  Future<ChaoxingLoginResult>? loginResult;
  void Function()? onFetch;
  List<Assignment> Function()? fetchResult;

  @override
  bool get needsSessionInitialization => needsInitialization;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    loginCount++;
    if (!loginStarted.isCompleted) loginStarted.complete();
    return loginResult ?? const ChaoxingLoginResult(success: true);
  }

  @override
  void clearSession() {
    clearSessionCount++;
    super.clearSession();
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    fetchCount++;
    onFetch?.call();
    return fetchResult?.call() ?? [];
  }
}

class _BlockingPasswordStore extends _MemorySessionStore {
  _BlockingPasswordStore() : super(account: 'student');

  final passwordReadStarted = Completer<void>();
  final passwordResult = Completer<String?>();

  @override
  Future<String?> readChaoxingPassword() {
    if (!passwordReadStarted.isCompleted) passwordReadStarted.complete();
    return passwordResult.future;
  }
}

class _GatedWriteLeaseGateway extends BackgroundReminderGateway {
  bool gateNextWrite = false;
  final writeLeaseStarted = Completer<void>();
  final writeLease = Completer<bool>();

  @override
  Future<bool> acquireWriteLease(String owner) async {
    if (!gateNextWrite) return true;
    gateNextWrite = false;
    writeLeaseStarted.complete();
    return writeLease.future;
  }

  @override
  Future<void> releaseWriteLease(String owner) async {}
}

class _SyncTestGateway extends _GatedWriteLeaseGateway {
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
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => const SyncLeaseResult(
    acquired: true,
    waited: false,
    lastAttemptAt: null,
    lastFullSuccessAt: null,
  );

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}
}

class _GatedSyncAcquireGateway extends _SyncTestGateway {
  final acquireStarted = Completer<void>();
  final acquire = Completer<SyncLeaseResult>();

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) {
    acquireStarted.complete();
    return acquire.future;
  }
}

class _GatedSyncReleaseGateway extends _SyncTestGateway {
  final releaseStarted = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) {
    releaseStarted.complete();
    return release.future;
  }
}

class _FakeChaoxingClient extends ChaoxingLocalClient {
  _FakeChaoxingClient(this.assignments);

  final List<Assignment> assignments;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(success: true);
  }

  @override
  Future<List<Assignment>> fetchAssignments() async => assignments;
}

class _FailingFetchChaoxingClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    return const ChaoxingLoginResult(success: true);
  }

  @override
  Future<List<Assignment>> fetchAssignments() async {
    throw StateError('学习通临时失败');
  }
}

class _NoticeSourceClient extends ChaoxingLocalClient {
  _NoticeSourceClient(
    this.courseNoticePhase, {
    this.notices = const <CourseNotice>[],
  });

  final SyncSourcePhase courseNoticePhase;
  final List<CourseNotice> notices;

  @override
  List<CourseNotice> get lastFetchedNotices => notices;

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    sourceResults = [
      const SyncSourceResult(
        source: 'courseWork',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
      const SyncSourceResult(
        source: 'exam',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
      SyncSourceResult(
        source: 'courseNotice',
        phase: courseNoticePhase,
        succeededCourses: courseNoticePhase == SyncSourcePhase.success ? 1 : 0,
        failedCourses: courseNoticePhase == SyncSourcePhase.success ? 0 : 1,
      ),
    ];
    issues = const [];
    lastSyncWarning = null;
    return [_assignment(id: 'cx:work:1:2:3', title: '新作业')];
  }
}

class _FailingNoticeSaveRepository extends LocalAssignmentRepository {
  int noticeSaveAttempts = 0;

  @override
  Future<void> saveCourseNotices(
    CourseNoticeCollection value,
    String account,
  ) async {
    noticeSaveAttempts++;
    throw StateError('通知缓存写入失败');
  }
}

class _FailingPinSaveRepository extends LocalAssignmentRepository {
  bool failPinSaves = false;

  @override
  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    if (failPinSaves) {
      throw StateError('模拟置顶保存失败');
    }
    await super.savePinnedAssignments(pins, account, canCommit: canCommit);
  }
}

class _GatedNoticeSaveRepository extends LocalAssignmentRepository {
  bool gateNextSave = false;
  int gatedSaveCount = 0;
  final Completer<void> firstGatedSaveStarted = Completer<void>();
  final Completer<void> releaseFirstGatedSave = Completer<void>();

  @override
  Future<void> saveCourseNotices(
    CourseNoticeCollection value,
    String account,
  ) async {
    if (gateNextSave) {
      gatedSaveCount++;
      if (!firstGatedSaveStarted.isCompleted) {
        firstGatedSaveStarted.complete();
        await releaseFirstGatedSave.future;
      }
    }
    await super.saveCourseNotices(value, account);
  }
}

class _GatedNoticeFetchClient extends _NoticeSourceClient {
  _GatedNoticeFetchClient(super.courseNoticePhase, {super.notices});

  final Completer<void> fetchStarted = Completer<void>();
  final Completer<void> releaseFetch = Completer<void>();

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    if (!fetchStarted.isCompleted) {
      fetchStarted.complete();
    }
    await releaseFetch.future;
    return super.fetchAssignmentsWithOptions(
      collectCourseNotices: collectCourseNotices,
      enableTaskEngineProbe: enableTaskEngineProbe,
      preferIncrementalDetails: preferIncrementalDetails,
      watermarks: watermarks,
    );
  }
}

class _InspectingClient extends ChaoxingLocalClient {
  Set<String> previousIds = {};
  Set<String> trackedIds = {};

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    previousIds = previousAssignments.keys.toSet();
    trackedIds = Set.of(trackedActivityIds);
    return [];
  }
}

class _MemorySessionStore extends SecureSessionStore {
  _MemorySessionStore({this.account, this.password});

  String? account;
  String? password;
  int accountSaveCount = 0;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    accountSaveCount++;
    this.account = account;
    this.password = password;
  }

  @override
  Future<void> clear() async {
    account = null;
    password = null;
  }

  @override
  Future<void> clearWebSession() async {}

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingDisplayName() async => null;

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;

  @override
  Future<String?> readChaoxingPassword() async => password;
}

class _MutableSyncClient extends ChaoxingLocalClient {
  _MutableSyncClient(this.nextAssignments);

  List<Assignment> nextAssignments;
  bool shouldFail = false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    if (shouldFail) throw StateError('模拟读取失败');
    return nextAssignments;
  }
}

class _FailingAckRepository extends LocalAssignmentRepository {
  bool failAckWrites = false;

  @override
  Future<void> writeAcknowledgedDeadlineChangeIdsInPrefs(
    SharedPreferences prefs,
    Iterable<String> orderedIds,
  ) async {
    if (failAckWrites) throw StateError('模拟确认状态写入失败');
    await super.writeAcknowledgedDeadlineChangeIdsInPrefs(prefs, orderedIds);
  }
}

class _ScopedSyncClient extends ChaoxingLocalClient {
  _ScopedSyncClient({
    required super.dio,
    super.enableClassroomTasks = false,
    super.wait,
  });

  @override
  bool get needsSessionInitialization => false;
}
