import 'dart:async';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/interaction_feedback_service.dart';
import '../support/core_test_fakes.dart' as f;
import '../support/chaoxing_sync_fixtures.dart'
    show ExamFixture, accountGoRow, accountEmpty;

import '../support/pigeon_test_helper.dart';
import '../support/test_assembler.dart';

class TargetClient extends f.Client {
  int targets = 0;
  bool fail = false;
  String targetStatus = 'submitted';
  Completer<List<Assignment>>? fullGate;
  @override
  Future<List<Assignment>> fetchAssignments() =>
      fullGate?.future ?? super.fetchAssignments();
  @override
  Future<List<Assignment>> fetchAssignmentsForCourse({
    required String courseId,
    required String clazzId,
  }) async {
    targets++;
    if (fail) throw StateError('network timeout');
    return [f.sample('shared', status: targetStatus)];
  }
}

Assignment classroomSample(String status) => Assignment(
  id: 'cx:activity:1:2:task',
  activityType: 35,
  courseName: '合成课程',
  title: '合成个人任务',
  deadlineAt: DateTime.utc(2030),
  requirementsText: '',
  status: status,
  lastSyncedAt: DateTime.now(),
  submitUrl:
      'https://mobilelearn.chaoxing.com/page/renwuNew/stu/taskDetailStuForAnswer_new?courseId=1&classId=2&activeId=task',
);

class ClassroomTargetClient extends TargetClient {
  @override
  Future<List<Assignment>> fetchAssignmentsForCourse({
    required String courseId,
    required String clazzId,
  }) async => [classroomSample(targetStatus)];
}

void main() {
  final nowForReturn = DateTime.utc(2026, 12, 12, 4);
  final accountTarget = ChaoxingExamParser.make(
    id: '9999',
    title: '统考',
    status: 'pending',
    now: nowForReturn,
  );
  for (final courseExam in ['9999', '8888']) {
    test(
      'R4-1 course evidence with data-examid never confirms account $courseExam',
      () async {
        TestStorageSeeder.empty();
        final fixture = ExamFixture()
          ..accountHtml = accountGoRow(
            title: '课程考试',
            time: '2026-12-10 08:00 至 2026-12-10 10:00',
            examId: courseExam,
            personal: '已交卷',
          ).replaceFirst('class="dataTr"', 'class="dataTr" data-examid="9999"');
        final store = JournalTestHarness.createControllers(
          sessionStore: f.Session()..account = 'student',
          notificationService: f.Notifications(),
          widgetSnapshotService: f.WidgetService(),
          chaoxingClient: _MockAuthChaoxingClient(
            fixture.dio,
            clock: () => nowForReturn,
          ),
          clock: () => nowForReturn,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        final repo =
            store.accountSessionRepository as LocalAssignmentRepository;
        await repo.mergeAndSave([accountTarget]);
        await store.refreshAssignments();
        store.sync.beginAssignmentVisit(accountTarget.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        expect(store.sync.consumeReturnCheckConfirmation(), isNull);
        final saved = (await repo.loadJournal()).single;
        expect(saved.id, accountTarget.id);
        expect(saved.status, courseExam == '9999' ? 'unknown' : 'pending');
        final parsed = ChaoxingExamParser.account(fixture.accountHtml)!;
        expect(
          parsed.rows.map((row) => row.id),
          courseExam == '9999' ? ['cx:exam:7:11:9999'] : isEmpty,
        );
        final relative = fixture.accountHtml.replaceFirst(
          'https://mooc1-api.chaoxing.com/',
          '',
        );
        expect(
          ChaoxingExamParser.account(relative)!.rows.map((row) => row.id),
          parsed.rows.map((row) => row.id),
        );
      },
    );
  }

  const accountPath = '/exam-ans/exam/test/examcode/examlist';
  for (final location in [
    '/exam/test?courseId=7&classId=11',
    '$accountPath?start=12',
    '$accountPath?start=0&start=12',
    '$accountPath?start=0&start=',
    '$accountPath?START=0',
    '$accountPath?start=0&courseId=7',
    'https://mooc1.chaoxing.com$accountPath?start=0',
    '$accountPath?start=0&token=synthetic',
  ]) {
    test('R4-2 account redirect stays on same page $location', () async {
      final paths = <Uri>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              paths.add(request.uri);
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: paths.length == 1 ? 302 : 200,
                  headers: Headers.fromMap({
                    'location': [location],
                  }),
                  data: paths.length == 1 ? '' : accountEmpty,
                ),
              );
            },
          ),
        );
      final client = _MockAuthChaoxingClient(dio, clock: () => nowForReturn);
      final request = client.fetchReturnedAccountExam(accountTarget);
      if (location.endsWith('token=synthetic')) {
        expect((await request)?.status, 'unknown');
        expect(paths, hasLength(2));
      } else {
        await expectLater(request, throwsStateError);
        expect(paths, hasLength(1));
      }
    });
  }

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.empty());
  test(
    'classroom return persists unknown and removes pending reminder eligibility',
    () async {
      final client = ClassroomTargetClient()..targetStatus = 'unknown';
      final store = f.makeControllers(f.Session(), client: client);
      await store.restoreSession();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([classroomSample('pending')]);
      await store.refreshAssignments();
      expect(
        store.home.visibleAssignments.any(
          (a) => a.id == 'cx:activity:1:2:task',
        ),
        isTrue,
      );
      store.sync.beginAssignmentVisit('cx:activity:1:2:task');
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      final saved = store.home.findAssignment('cx:activity:1:2:task')!;
      expect(saved.status, 'unknown');
      expect(saved.isPendingConfirmed, isFalse);
      expect(store.sync.returnCheckMessage, contains('未能确认'));
      store.dispose();
    },
  );
  test(
    'verified classroom reopening updates previous completed status',
    () async {
      final client = ClassroomTargetClient()..targetStatus = 'pending';
      final store = f.makeControllers(f.Session(), client: client);
      await store.restoreSession();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([classroomSample('submitted')]);
      await store.refreshAssignments();
      store.sync.beginAssignmentVisit('cx:activity:1:2:task');
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(
        store.home.findAssignment('cx:activity:1:2:task')!.status,
        'pending',
      );
      expect(store.sync.returnCheckMessage, contains('仍为'));
      store.dispose();
    },
  );
  test(
    'queued return uses the latest confirmed state from preceding full sync',
    () async {
      final client = TargetClient()
        ..targetStatus = 'pending'
        ..fullGate = Completer<List<Assignment>>();
      final store = f.makeControllers(f.Session(), client: client);
      await store.restoreSession();
      store.replaceAssignmentsForTest([f.sample('shared')]);
      final full = store.sync.syncAssignments();
      store.sync.beginAssignmentVisit('cx:work:1:2:shared');
      store.sync.markAssignmentVisitLeftApp();
      final checking = store.sync.checkReturnedAssignment();
      client.fullGate!.complete([f.sample('shared', status: 'submitted')]);
      await full;
      await checking;
      expect(
        store.home.findAssignment('cx:work:1:2:shared')!.status,
        'submitted',
      );
      expect(store.sync.returnCheckMessage, contains('未能确认'));
      store.dispose();
    },
  );
  test('unknown target keeps its previous pending record', () async {
    final client = TargetClient()..targetStatus = 'unknown';
    final store = f.makeControllers(f.Session(), client: client);
    await store.restoreSession();
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([f.sample('shared')]);
    await store.refreshAssignments();
    store.sync.beginAssignmentVisit('cx:work:1:2:shared');
    store.sync.markAssignmentVisitLeftApp();
    await store.sync.checkReturnedAssignment();
    expect(store.home.findAssignment('cx:work:1:2:shared')!.status, 'pending');
    expect(store.sync.returnCheckMessage, contains('未能确认'));
    store.dispose();
  });
  test(
    'logout invalidates return results even while reminder update is awaiting',
    () async {
      final client = TargetClient();
      final n = f.Notifications();
      final store = f.makeControllers(
        f.Session(),
        client: client,
        notifications: n,
      );
      await store.restoreSession();
      store.replaceAssignmentsForTest([f.sample('shared')]);
      final gate = Completer<void>();
      n.gate = gate;
      n.started = Completer<void>();
      store.sync.beginAssignmentVisit('cx:work:1:2:shared');
      store.sync.markAssignmentVisitLeftApp();
      final checking = store.sync.checkReturnedAssignment();
      await n.started!.future;
      final logout = store.session.logout();
      gate.complete();
      await checking;
      await logout;
      expect(store.session.isAuthenticated, isFalse);
      expect(store.sync.returnCheckMessage, isNull);
      expect(store.sync.changes, isEmpty);
      store.dispose();
    },
  );
  test(
    'return check only runs after leaving and confirms server result',
    () async {
      final client = TargetClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: f.Session(),
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: client,
      );
      await store.restoreSession();
      store.replaceAssignmentsForTest([f.sample('shared')]);
      store.sync.beginAssignmentVisit('cx:work:1:2:shared');
      await store.sync.checkReturnedAssignment();
      expect(client.targets, 0);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(client.targets, 1);
      expect(store.sync.returnCheckMessage, contains('已确认提交'));
      await store.sync.checkReturnedAssignment();
      expect(client.targets, 1);
      store.dispose();
    },
  );
  test(
    'failed refresh preserves pending state and does not claim submission',
    () async {
      final client = TargetClient()..fail = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: f.Session(),
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: client,
      );
      await store.restoreSession();
      store.replaceAssignmentsForTest([f.sample('shared')]);
      store.sync.beginAssignmentVisit('cx:work:1:2:shared');
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(
        store.home.findAssignment('cx:work:1:2:shared')!.isCompleted,
        isFalse,
      );
      expect(store.sync.returnCheckMessage, contains('未能确认'));
      store.dispose();
    },
  );

  test(
    'Phase 2C fetchReturnedWork hits only target work/classroom and avoids 9010 full-sync fallback',
    () async {
      TestStorageSeeder.empty();
      final requests = <String>[];
      var workStatusCode = 4; // submitted on Chaoxing
      var blockWith9010 = false;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add('${options.uri.path}?${options.uri.query}');
              if (blockWith9010 &&
                  options.uri.path == '/mooc-ans/work/api/task') {
                handler.resolve(
                  Response(
                    requestOptions: options,
                    statusCode: 200,
                    data: {
                      'result': 0,
                      'status': false,
                      'code': 9010,
                      'msg': '请完成验证',
                    },
                  ),
                );
                return;
              }
              final dynamic data = switch (options.uri.path) {
                '/mycourse/backclazzdata' => {
                  'courses': [
                    {'courseId': '1', 'clazzId': '2', 'courseName': '计算机网络'},
                  ],
                },
                '/visit/stucoursemiddle' =>
                  '<script src="/mooc2-ans-vue/js/fanyav3.js"></script>',
                '/mooc2-ans/coursemanagev3/stu-base-info' => {
                  'status': true,
                  'navigationList': [],
                },
                '/mooc-ans/work/api/task'
                    when options.uri.queryParameters['pageNum'] == '1' =>
                  {
                    'status': true,
                    'total': 3,
                    'data': [
                      {
                        'title': '目标单份作业',
                        'stuStatus': workStatusCode,
                        'evaluation': 0,
                        'endTime': 1796119200000,
                        'taskUrl':
                            'https://mooc1.chaoxing.com/work/task?workId=target&courseId=1&classId=2',
                      },
                      {
                        'title': '同课无需水合的其它作业',
                        'stuStatus': 0,
                        'evaluation': 0,
                        'endTime': 0,
                        'taskUrl':
                            'https://mooc1.chaoxing.com/work/task?workId=other-work&courseId=1&classId=2',
                      },
                    ],
                  },
                _ => throw StateError('unexpected request: ${options.uri}'),
              };
              handler.resolve(
                Response(requestOptions: options, statusCode: 200, data: data),
              );
            },
          ),
        );
      final client = _MockAuthChaoxingClient(dio);
      final notifications = f.Notifications();
      final session = f.Session()..account = 'return-2c-student';
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: notifications,
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: client,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final priorSync = DateTime.utc(2026, 11, 20, 1);
      final targetWork = Assignment(
        id: 'cx:work:1:2:target',
        courseName: '计算机网络',
        title: '目标单份作业',
        deadlineAt: DateTime.utc(2026, 12, 1, 10),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: priorSync,
        submitUrl:
            'https://mooc1.chaoxing.com/work/task?workId=target&courseId=1&classId=2',
      );
      final siblingWork = Assignment(
        id: 'cx:work:1:2:sibling',
        courseName: '计算机网络',
        title: '同课未被改写作业',
        deadlineAt: DateTime.utc(2026, 12, 5, 10),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: priorSync,
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([targetWork, siblingWork], completeSync: true);
      await store.refreshAssignments();
      final savedLastSync = store.sync.lastSyncAt;

      store.sync.beginAssignmentVisit(targetWork.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();

      expect(requests.any((r) => r.contains('pageNum=2')), isFalse);
      expect(requests.any((r) => r.contains('activelist')), isFalse);
      expect(requests.any((r) => r.contains('exam')), isFalse);
      expect(requests.any((r) => r.contains('other-work')), isFalse);
      expect(store.home.findAssignment(targetWork.id)!.isCompleted, isTrue);
      expect(store.home.findAssignment(siblingWork.id)!.status, 'pending');
      expect(store.sync.lastSyncAt, savedLastSync);
      expect(store.sync.returnCheckMessage, '《目标单份作业》已确认提交');
      expect(store.sync.pendingReturnConfirmation?.assignmentId, targetWork.id);

      // Repeated check without new visit does nothing and emits no confirmation.
      store.sync.consumeReturnCheckConfirmation();
      await store.sync.checkReturnedAssignment();
      expect(store.sync.pendingReturnConfirmation, isNull);

      // Pending work hit with 9010 keeps pending status without full-sync fallback.
      final pending9010 = Assignment(
        id: 'cx:work:1:2:target9010',
        courseName: '计算机网络',
        title: '需验证单份作业',
        deadlineAt: DateTime.utc(2026, 12, 1, 10),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: priorSync,
        submitUrl:
            'https://mooc1.chaoxing.com/work/task?workId=target9010&courseId=1&classId=2',
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([pending9010]);
      await store.refreshAssignments();
      blockWith9010 = true;
      store.sync.beginAssignmentVisit(pending9010.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(store.home.findAssignment(pending9010.id)!.status, 'pending');
      expect(store.sync.returnCheckMessage, contains('未能确认'));
      expect(store.sync.pendingReturnConfirmation, isNull);
    },
  );

  testWidgets(
    'Phase 2C AppShell consumes return confirmation once and plays complete sound only on pending -> submitted',
    (tester) async {
      TestStorageSeeder.empty();
      InteractionFeedback.debugReset();
      addTearDown(InteractionFeedback.debugReset);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final played = <String>[];
        PigeonMockRegistry.mockInteractionSound((method, args) {
          if (method == 'feedback' && args[0] is String) {
            played.add(args[0]! as String);
          }
          return null;
        });
        addTearDown(() => PigeonMockRegistry.mockInteractionSound(null));

        final client = TargetClient()..targetStatus = 'pending';
        final store = f.makeControllers(f.Session(), client: client);
        addTearDown(store.dispose);
        await store.restoreSession();
        final target = f.sample('shared', status: 'pending');
        await (store.accountSessionRepository as LocalAssignmentRepository)
            .mergeAndSave([target], completeSync: true);
        await store.refreshAssignments();

        final router = GoRouter(
          initialLocation: '/assignments',
          routes: [
            ShellRoute(
              builder: (_, __, child) => AppShell(scope: store, child: child),
              routes: [
                GoRoute(
                  path: '/assignments',
                  builder: (_, __) => const SizedBox.shrink(),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump();

        // Pending -> still pending: no confirmation banner/sound.
        store.sync.beginAssignmentVisit(target.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        await tester.pump();
        expect(played.where((k) => k == 'complete'), isEmpty);

        // Pending -> submitted: shows 《shared》已确认提交 and plays complete sound ONCE.
        client.targetStatus = 'submitted';
        store.sync.beginAssignmentVisit(target.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        await tester.pump();
        expect(find.text('《shared》已确认提交'), findsOneWidget);
        expect(played.where((k) => k == 'complete').toList(), ['complete']);

        // Already submitted -> submitted again: does NOT replay sound.
        store.sync.beginAssignmentVisit(target.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        await tester.pump();
        expect(played.where((k) => k == 'complete').toList(), ['complete']);

        // Cleanly unmount & let TimedReturnCheck timer drain before exit.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test(
    'R4 account exam return check reads only account exam list without full sync and honors evidence boundaries',
    () async {
      TestStorageSeeder.empty();
      var now = DateTime.utc(2026, 12, 12, 4, 0); // 12:00 CST
      final requests = <String>[];
      var pageMode = 'singleSubmitted';
      String rowHtml(
        String id,
        String title,
        String personal, {
        String stateText = '未开始',
        String timeText = '2026-12-21 14:00 至 2026-12-21 16:00',
        String score = '--',
        String? goCourseId,
        String? goExamId,
      }) {
        final trAttr = id.isEmpty
            ? 'class="dataTr"'
            : 'class="dataTr" data-examid="$id"';
        final op = goCourseId == null
            ? '<a href="javascript:;">查看</a>'
            : '<a href="javascript:;" onclick="go(\'https://mooc1-api.chaoxing.com/exam-ans/mycourse/transfer?moocId=$goCourseId&amp;clazzid=11&amp;refer=${Uri.encodeComponent('/exam-ans/exam/test/examcode/examnotes?courseId=$goCourseId&classId=11&examId=${goExamId ?? id}')}\', stopExam)">查看</a>';
        return '''
  <tr $trAttr>
    <td>1</td><td>$title</td><td>$timeText</td><td>120</td><td>$stateText</td><td>$personal</td><td>$score</td><td>线上</td>
    <td>$op</td>
  </tr>''';
      }

      var return401Once = false;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add('${options.uri.path}?${options.uri.query}');
              if (options.uri.path != '/exam-ans/exam/test/examcode/examlist') {
                throw StateError(
                  'unexpected non-account-exam request: ${options.uri}',
                );
              }
              if (return401Once) {
                return401Once = false;
                handler.resolve(
                  Response(requestOptions: options, statusCode: 401, data: ''),
                );
                return;
              }
              final start = options.uri.queryParameters['start'] ?? '0';
              final String html;
              var statusCode = 200;
              switch (pageMode) {
                case 'singleSubmitted':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '已交卷')}
  ${rowHtml('8888', '另一场统考', '未交')}
</table>
<script>page.showPage(0/12+1,Math.ceil(2/12));</script>
''';
                case 'singlePending':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '未交')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'endedPending':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '未交', stateText: '已结束', timeText: '2026-12-10 14:00 至 2026-12-10 16:00')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'unknownEndedWithScore':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '未知', stateText: '已结束', score: '88', timeText: '2026-12-10 14:00 至 2026-12-10 16:00')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'page2Hit':
                  html = start == '0'
                      ? '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${[for (var i = 1; i <= 12; i++) rowHtml('${1000 + i}', '历史统考$i', '未交')].join('\n')}
</table>
<script>page.showPage(0/12+1,Math.ceil(13/12));</script>
'''
                      : '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '已交卷')}
</table>
<script>page.showPage(12/12+1,Math.ceil(13/12));</script>
''';
                case 'page1HitPage2Fails':
                  if (start == '0') {
                    html =
                        '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '已交卷')}
  ${[for (var i = 1; i <= 11; i++) rowHtml('${1000 + i}', '历史统考$i', '未交')].join('\n')}
</table>
<script>page.showPage(0/12+1,Math.ceil(13/12));</script>
''';
                  } else {
                    statusCode = 500;
                    html = 'server error';
                  }
                case 'repeatedId':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('9999', '账号统考', '已交卷')}
  ${rowHtml('9999', '账号统考', '未交')}
</table>
<script>page.showPage(0/12+1,Math.ceil(2/12));</script>
''';
                case 'disappearedClean':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('8888', '另一场统考', '未交')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'courseSameBareIdOnly':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('', '账号统考', '已交卷', goCourseId: '7', goExamId: '9999')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'skippedNoIdTargetMissing':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('', '历史无标识考试', '已交卷')}
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''';
                case 'skippedNoIdWithTargetHit':
                  html =
                      '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  ${rowHtml('', '历史无标识考试', '未交')}
  ${rowHtml('9999', '账号统考', '已交卷')}
</table>
<script>page.showPage(0/12+1,Math.ceil(2/12));</script>
''';
                default:
                  throw StateError('unknown pageMode: $pageMode');
              }
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: statusCode,
                  data: html,
                ),
              );
            },
          ),
        );
      final client = _MockAuthChaoxingClient(dio, clock: () => now);
      final store = JournalTestHarness.createControllers(
        sessionStore: f.Session()..account = 'return-r4-student',
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final exam9999Pending = ChaoxingExamParser.make(
        id: '9999',
        title: '账号统考',
        status: 'pending',
        stateText: '未开始',
        start: DateTime.utc(2026, 12, 21, 6, 0),
        end: DateTime.utc(2026, 12, 21, 8, 0),
        duration: 120,
        now: now,
      );
      final exam8888Submitted = ChaoxingExamParser.make(
        id: '8888',
        title: '另一场统考',
        status: 'submitted',
        stateText: '未开始',
        start: DateTime.utc(2026, 12, 22, 6, 0),
        end: DateTime.utc(2026, 12, 22, 8, 0),
        duration: 120,
        now: now,
      ).copyWith(completedAt: now);
      final repo = store.accountSessionRepository as LocalAssignmentRepository;
      await repo.mergeAndSave([
        exam9999Pending,
        exam8888Submitted,
      ], completeSync: true);
      await store.refreshAssignments();

      // 1. Before leaving app: 0 requests.
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      await store.sync.checkReturnedAssignment();
      expect(requests, isEmpty);

      // 2. Advance fixed clock 30 minutes, leave app, confirm 9999 submitted while 8888 stays submitted.
      now = now.add(const Duration(minutes: 30));
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(requests, ['/exam-ans/exam/test/examcode/examlist?start=0']);
      expect(
        store.home.findAssignment(exam9999Pending.id)!.status,
        'submitted',
      );
      expect(
        store.home.findAssignment(exam8888Submitted.id)!.status,
        'submitted',
      );
      expect(
        store.sync.consumeReturnCheckConfirmation()?.assignmentId,
        exam9999Pending.id,
      );
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      expect(store.sync.returnCheckMessage, '《账号统考》已确认提交');

      // 3. Pending stays pending with exam statusLabel (no '作业').
      requests.clear();
      pageMode = 'singlePending';
      await repo.mergeAndSave([
        exam9999Pending.copyWith(lastSyncedAt: now),
      ], completeSync: true);
      await store.refreshAssignments();
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(requests, ['/exam-ans/exam/test/examcode/examlist?start=0']);
      expect(store.home.findAssignment(exam9999Pending.id)!.status, 'pending');
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      expect(store.sync.returnCheckMessage, contains('未开始'));
      expect(store.sync.returnCheckMessage, isNot(contains('作业')));

      // 4. Ended + pending must NOT promise reminders continue.
      requests.clear();
      pageMode = 'endedPending';
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(store.home.findAssignment(exam9999Pending.id)!.status, 'pending');
      expect(store.sync.returnCheckMessage, contains('已结束'));
      expect(store.sync.returnCheckMessage, isNot(contains('提醒继续保留')));

      // 5. Unknown + ended + score clears completedAt and stays unconfirmed.
      requests.clear();
      pageMode = 'unknownEndedWithScore';
      await repo.mergeAndSave([
        exam9999Pending.copyWith(
          status: 'submitted',
          completedAt: now,
          lastSyncedAt: now,
        ),
      ], completeSync: true);
      await store.refreshAssignments();
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      final afterUnknown = store.home.findAssignment(exam9999Pending.id)!;
      expect(afterUnknown.status, 'unknown');
      expect(afterUnknown.completedAt, isNull);
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      expect(store.sync.returnCheckMessage, contains('待确认'));

      // 6. Page 2 hit reads both pages and confirms submission (with 1 auth recovery).
      requests.clear();
      pageMode = 'page2Hit';
      return401Once = true;
      await repo.mergeAndSave([
        exam9999Pending.copyWith(lastSyncedAt: now),
      ], completeSync: true);
      await store.refreshAssignments();
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(requests, [
        '/exam-ans/exam/test/examcode/examlist?start=0', // 401 -> single reauth
        '/exam-ans/exam/test/examcode/examlist?start=0',
        '/exam-ans/exam/test/examcode/examlist?start=12',
      ]);
      expect(
        store.home.findAssignment(exam9999Pending.id)!.status,
        'submitted',
      );
      expect(
        store.sync.consumeReturnCheckConfirmation()?.assignmentId,
        exam9999Pending.id,
      );

      // 7. Page 1 hit followed by page 2 failure or repeated ID keeps old state without confirmation.
      for (final failMode in ['page1HitPage2Fails', 'repeatedId']) {
        requests.clear();
        pageMode = failMode;
        await repo.mergeAndSave([
          exam9999Pending.copyWith(lastSyncedAt: now),
        ], completeSync: true);
        await store.refreshAssignments();
        now = now.add(const Duration(minutes: 5));
        store.sync.beginAssignmentVisit(exam9999Pending.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        expect(
          store.home.findAssignment(exam9999Pending.id)!.status,
          'pending',
        );
        expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      }

      // 8. Skipped row without ID + target missing -> no new observation, keeps old pending row.
      requests.clear();
      pageMode = 'skippedNoIdTargetMissing';
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(store.home.findAssignment(exam9999Pending.id)!.status, 'pending');
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      expect(store.sync.returnCheckMessage, contains('已保留原记录'));

      // 9. Skipped unrelated row without ID does NOT block exact match for 9999.
      requests.clear();
      pageMode = 'skippedNoIdWithTargetHit';
      now = now.add(const Duration(minutes: 5));
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(
        store.home.findAssignment(exam9999Pending.id)!.status,
        'submitted',
      );
      expect(
        store.sync.consumeReturnCheckConfirmation()?.assignmentId,
        exam9999Pending.id,
      );

      // 10. Clean disappearance (no skipped IDs, different course same bare ID) -> target unknown, cleared completedAt.
      for (final missMode in ['disappearedClean', 'courseSameBareIdOnly']) {
        requests.clear();
        pageMode = missMode;
        await repo.mergeAndSave([
          exam9999Pending.copyWith(
            status: 'submitted',
            completedAt: now,
            lastSyncedAt: now,
          ),
        ], completeSync: true);
        await store.refreshAssignments();
        now = now.add(const Duration(minutes: 5));
        store.sync.beginAssignmentVisit(exam9999Pending.id);
        store.sync.markAssignmentVisitLeftApp();
        await store.sync.checkReturnedAssignment();
        final disappeared = store.home.findAssignment(exam9999Pending.id)!;
        expect(disappeared.status, 'unknown');
        expect(disappeared.availability, AssignmentAvailability.unknown);
        expect(disappeared.completedAt, isNull);
        expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      }

      // 11. Another engine wrote a LATER pending state -> older return observation must NOT confirm.
      requests.clear();
      pageMode = 'singleSubmitted';
      final olderBase = now.add(const Duration(minutes: 5));
      final newerEngineAt = olderBase.add(const Duration(minutes: 10));
      await repo.mergeAndSave([
        exam9999Pending.copyWith(lastSyncedAt: olderBase),
      ], completeSync: true);
      await store.refreshAssignments();
      // Simulate another engine saving newer pending state while UI has older target.
      await repo.mergeAndSave([
        exam9999Pending.copyWith(lastSyncedAt: newerEngineAt),
      ], completeSync: false);
      now = olderBase; // client observes at olderBase (< newerEngineAt)
      store.sync.beginAssignmentVisit(exam9999Pending.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      final afterNewer = store.home.findAssignment(exam9999Pending.id)!;
      expect(afterNewer.status, 'pending');
      expect(afterNewer.lastSyncedAt.toUtc(), newerEngineAt.toUtc());
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);

      // 12. Malformed formal exam (missing clazzId, not account exam / not noticeOnly) stays unconfirmed with 0 HTTP.
      requests.clear();
      final malformedExam = Assignment(
        id: 'cx:exam:7:account:5555',
        courseName: '畸形课程',
        title: '缺半截身份考试',
        deadlineAt: DateTime.utc(2026, 12, 22),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
        source: AssignmentSource.exam,
        exam: ExamInfo(
          examId: '5555',
          courseId: '7',
          clazzId: null,
          lifecycle: 'scheduled',
          noticeOnly: false,
        ),
      );
      await repo.mergeAndSave([malformedExam], completeSync: true);
      await store.refreshAssignments();
      store.sync.beginAssignmentVisit(malformedExam.id);
      store.sync.markAssignmentVisitLeftApp();
      await store.sync.checkReturnedAssignment();
      expect(requests, isEmpty);
      expect(store.sync.returnCheckMessage, contains('未能确认'));
    },
  );

  test(
    'R4 account exam return check discards late response on logout and allows subsequent due auto sync',
    () async {
      TestStorageSeeder.empty();
      final now = DateTime.utc(2026, 12, 12, 4, 0);
      final gate = Completer<void>();
      final started = Completer<void>();
      var autoSyncFetched = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              if (options.uri.path == '/exam-ans/exam/test/examcode/examlist') {
                if (!started.isCompleted) started.complete();
                await gate.future;
                handler.resolve(
                  Response(
                    requestOptions: options,
                    statusCode: 200,
                    data: '''
<table class="dataTable">
  <tr><th>序号</th><th>考试名称</th><th>时间</th><th>时长</th><th>考试状态</th><th>作答状态</th><th>分数</th><th>方式</th><th>操作</th></tr>
  <tr class="dataTr" data-examid="9999">
    <td>1</td><td>账号统考</td><td>2026-12-21 14:00 至 2026-12-21 16:00</td><td>120</td><td>未开始</td><td>已交卷</td><td>--</td><td>线上</td>
    <td><a href="javascript:;">查看</a></td>
  </tr>
</table>
<script>page.showPage(0/12+1,Math.ceil(1/12));</script>
''',
                  ),
                );
                return;
              }
              if (options.uri.path == '/mycourse/backclazzdata') {
                autoSyncFetched++;
                handler.resolve(
                  Response(
                    requestOptions: options,
                    statusCode: 200,
                    data: {'courses': <Object?>[]},
                  ),
                );
                return;
              }
              if (options.uri.path == '/pc/notice/getNoticeList') {
                handler.resolve(
                  Response(
                    requestOptions: options,
                    statusCode: 200,
                    data: {
                      'status': true,
                      'notices': {'list': <Object?>[]},
                    },
                  ),
                );
                return;
              }
              throw StateError('unexpected route: ${options.uri}');
            },
          ),
        );
      final client = _MockAuthChaoxingClient(dio, clock: () => now);
      final store = JournalTestHarness.createControllers(
        sessionStore: f.Session()..account = 'student-a',
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final exam9999 = ChaoxingExamParser.make(
        id: '9999',
        title: '账号统考',
        status: 'pending',
        stateText: '未开始',
        now: now,
      );
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([exam9999], completeSync: true);
      await store.refreshAssignments();

      // Account logout mid-flight must not confirm or leak.
      store.sync.beginAssignmentVisit(exam9999.id);
      store.sync.markAssignmentVisitLeftApp();
      final pendingCheck = store.sync.checkReturnedAssignment();
      await started.future.timeout(const Duration(seconds: 2));
      final logoutFuture = store.session.logout();
      gate.complete();
      await pendingCheck;
      await logoutFuture;
      expect(store.session.isAuthenticated, isFalse);
      expect(store.sync.consumeReturnCheckConfirmation(), isNull);
      expect(store.sync.returnCheckMessage, isNull);

      // Returning on authenticated session and then calling runDueAutoSync still executes due sync.
      await TestStorageSeeder.seedThroughRepositories(
        activeAccount: 'student-b',
        autoSyncIntervalMinutes: 60,
        syncAttemptAt: now.subtract(const Duration(hours: 2)),
        syncDataAt: now.subtract(const Duration(hours: 2)),
      );
      final storeB = JournalTestHarness.createControllers(
        sessionStore: f.Session()..account = 'student-b',
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        chaoxingClient: _MockAuthChaoxingClient(dio, clock: () => now),
        clock: () => now,
      );
      addTearDown(storeB.dispose);
      await storeB.restoreSession();
      await (storeB.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([exam9999]);
      await storeB.refreshAssignments();
      storeB.sync.beginAssignmentVisit(exam9999.id);
      storeB.sync.markAssignmentVisitLeftApp();
      await storeB.sync.checkReturnedAssignment();
      expect(
        storeB.sync.consumeReturnCheckConfirmation()?.assignmentId,
        exam9999.id,
      );
      await storeB.sync.runDueAutoSync(now: now);
      expect(autoSyncFetched, 1);
    },
  );
}

class _MockAuthChaoxingClient extends ChaoxingLocalClient {
  _MockAuthChaoxingClient(Dio dio, {super.clock})
    : super(
        enableExams: true,
        enableClassroomTasks: true,
        dio: dio,
        wait: (_) async {},
      );

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);
}
