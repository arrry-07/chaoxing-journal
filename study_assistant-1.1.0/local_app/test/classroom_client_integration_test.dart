import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/assignment_sync_progress.dart';
import 'package:study_assistant_mobile/src/models/sync_report.dart';
import 'package:study_assistant_mobile/src/models/sync_scope.dart';
import 'package:study_assistant_mobile/src/models/sync_watermark_state.dart';

class ClassroomFixture {
  bool formalFails = false,
      listFails = false,
      taskFails = false,
      wrongUser = false;
  bool submittedTask = false, deleted = false, sendPersonalUid = true;
  bool includeQuiz = true;
  bool? answered = false;
  bool invalidExtraCourse = false, hasFormal = false, duplicateActivity = false;
  int totalCourses = 1, taskHttpStatus = 200;
  String activeClass = '11';
  final paths = <String>[];
  Completer<void>? gate;
  final started = Completer<void>();
  late final dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) async {
      paths.add(o.uri.path);
      dynamic data;
      var code = 200;
      switch (o.uri.path) {
        case '/mycourse/backclazzdata':
          data = {
            'courses': [
              for (var i = 0; i < totalCourses; i++)
                {
                  'courseId': '${7 + i}',
                  'clazzId': '${11 + i}',
                  'courseName': '合成课程',
                  'cpi': '8'
                },
              if (invalidExtraCourse)
                {'courseId': 'invalid-course', 'clazzId': 'invalid-class'},
            ]
          };
        case '/visit/stucoursemiddle':
          if (formalFails) {
            code = 403;
            data = 'forbidden';
          } else {
            data = '<input id="workEnc" value="synthetic">';
          }
        case '/mooc2/work/list':
          final q = o.uri.queryParameters;
          final url = Uri.encodeComponent(
              'https://mooc1.chaoxing.com/work/task?courseId=${q['courseId']}&classId=${q['classId']}&workId=9&enc=synthetic');
          data = hasFormal
              ? '<li onclick="goTask(this);" data="$url"><p class="overHidden2 fl">合成正式作业</p><p class="status fl">已提交</p></li>'
              : '<div class="no_data">暂无作业</div>';
        case '/work/task':
          data = '作答时间：2026-01-01 00:00 至 2026-01-01 00:30';
        case '/v2/apis/active/student/activelist':
          activeClass = o.queryParameters['classId'].toString();
          expect(o.queryParameters['showNotStartedActive'], 0);
          data = listFails
              ? {'result': 0}
              : {
                  'result': 1,
                  'data': {
                    'activeList': [
                      {'id': '35', 'activeType': 35, 'nameOne': '个人任务'},
                      if (includeQuiz)
                        {
                          'id': duplicateActivity ? '35' : '42',
                          'activeType': 42,
                          'nameOne': '随堂练习'
                        },
                      {'id': '47', 'activeType': 47, 'nameOne': '计时器'}
                    ]
                  }
                };
        case '/v2/apis/taskStu/getActiveInfoForMe':
          if (gate != null) {
            if (!started.isCompleted) started.complete();
            await gate!.future;
          }
          data = {
            'result': 1,
            'data': {
              'isNorm': 1,
              'toAnswerPage': 1,
              'useNoteEditor': 1,
              'isDelete': deleted ? 1 : 0
            }
          };
        case '/v2/apis/task/getTaskActiveInfo':
          data = {'result': 1, 'data': active('35')};
        case '/v2/apis/taskStu/getMyGroupInfo':
          if (taskFails || taskHttpStatus != 200) {
            code = taskFails ? 403 : taskHttpStatus;
            data = 'forbidden';
          } else {
            data = {
              'result': 1,
              'data': {
                'pptUserAttend': attend('35'),
                'groupId': 9,
                'taskGroupInfo': {
                  'activeId': '35',
                  'id': 9,
                  'submitStatus': submittedTask ? 1 : 0,
                  'submitTime': submittedTask ? 1796140000000 : null
                }
              }
            };
          }
        case '/v2/apis/quiz/quizDetail2':
          expect(o.queryParameters['moreClassAttendEnc'], '');
          expect(o.queryParameters['DB_STRATEGY'], 'PRIMARY_KEY');
          expect(o.queryParameters['STRATEGY_PARA'], 'activeId');
          data = {
            'result': 1,
            'data': {
              'pptActive': active('42'),
              'hasAnswerPermission': 1,
              'pptUserAttend': attend('42')
            }
          };
        case '/v2/apis/studentQuestion/getAnswerResult':
          data = {
            'result': 1,
            'data': {
              'uid': wrongUser ? 'other' : '123',
              'isAnswered': answered,
              'active': active('42')
            }
          };
        default:
          throw StateError('unexpected synthetic request');
      }
      h.resolve(Response(
          requestOptions: o,
          statusCode: code,
          data: data,
          headers: Headers.fromMap({
            if (sendPersonalUid)
              'set-cookie': ['UID=123; Domain=.chaoxing.com; Path=/; Secure']
          })));
    }));
  Map<String, dynamic> active(String id) => {
        'id': id,
        'clazzid': activeClass,
        'courseId': null,
        'activeType': int.parse(id),
        'endtime': id == '35' ? 1893456000000 : 1796140800000,
        'status': 2
      };
  Map<String, dynamic> attend(String id) =>
      {'uid': '123', 'activeId': id, 'groupId': 9, 'status': 0};
}

Future<List<Assignment>> _quickRefresh(ChaoxingLocalClient client,
    {bool targeted = false, bool force = false}) {
  if (targeted) {
    client.nextSyncCourseSelector = (catalog) => SyncScopeSelection(
          scope: AssignmentSyncScope.targeted,
          targetCourses: catalog,
          skippedCourseKeys: const {},
          includeAccountExams: false,
        );
  }
  return client.fetchAssignmentsForSync(
    automatic: false,
    forceDetailRevalidation: force,
    quickManual: true,
    requiredCourseKeys: targeted ? const {'7:11'} : const {},
    collectCourseNotices: false,
    enableTaskEngineProbe: false,
    preferIncrementalDetails: true,
    watermarks: const SyncWatermarkState.empty(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (scenario, reuse) in [
    ('submitted', true),
    ('unavailable', true),
    ('backup unavailable', false),
    ('old trusted overdue', true),
    ('exactly seven days overdue', false),
    ('untrusted deadline', false),
    ('failed deadline read', false),
    ('unknown personal status', false),
    ('changed title', false),
    ('changed activity type', false),
    ('new quiz', false),
  ]) {
    test('quick classroom refresh handles $scenario', () async {
      final f = ClassroomFixture()..deleted = true;
      var now = DateTime.utc(2026, 12, 1);
      final client =
          ChaoxingLocalClient(dio: f.dio, enableExams: false, clock: () => now);
      final first = await _quickRefresh(client);
      final quiz = first.singleWhere((row) => row.activityType == 42);
      now = quiz.deadlineAt!.toUtc().add(
          Duration(days: scenario == 'exactly seven days overdue' ? 7 : 8));
      final cached = quiz.copyWith(
        status: switch (scenario) {
          'submitted' => 'submitted',
          'unavailable' ||
          'backup unavailable' ||
          'unknown personal status' =>
            'unknown',
          _ => 'pending',
        },
        completedAt: scenario == 'submitted' ? quiz.lastSyncedAt : null,
        availability: scenario.endsWith('unavailable')
            ? AssignmentAvailability.unavailable
            : quiz.availability,
        lastSyncedAt: scenario == 'backup unavailable'
            ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
            : null,
        deadlineTrusted: scenario != 'untrusted deadline' &&
            scenario != 'backup unavailable',
        deadlineReadFailed: scenario == 'failed deadline read',
        title: scenario == 'changed title' ? '旧标题' : quiz.title,
        activityType: scenario == 'changed activity type' ? 35 : 42,
      );
      client.previousAssignments = {
        if (scenario != 'new quiz') cached.id: cached,
      };
      f.paths.clear();

      final rows = await _quickRefresh(client);
      final refreshed = rows.singleWhere((row) => row.activityType == 42);
      expect(f.paths, contains('/v2/apis/active/student/activelist'));
      for (final path in [
        '/v2/apis/quiz/quizDetail2',
        '/v2/apis/studentQuestion/getAnswerResult',
      ]) {
        expect(f.paths, reuse ? isNot(contains(path)) : contains(path));
      }
      expect(client.reusedWorkDetails, reuse ? 1 : 0);
      if (reuse) {
        expect(refreshed.toJson(), cached.copyWith(lastSyncedAt: now).toJson());
      } else {
        expect(refreshed.status, 'pending');
        expect(refreshed.deadlineTrusted, isTrue);
      }
    });
  }

  for (final targeted in [false, true]) {
    test(
        '${targeted ? 'targeted' : 'account'} quick refresh preserves saved group-task completion without UID and recovers',
        () async {
      SharedPreferences.setMockInitialValues({});
      final f = ClassroomFixture()..submittedTask = true;
      final signed = ChaoxingLocalClient(dio: f.dio, enableExams: false);
      final repository = LocalAssignmentRepository();
      final signedRows = await _quickRefresh(signed, targeted: targeted);
      await repository.mergeAndSave([
        for (final row in signedRows)
          if (targeted && row.activityId == '35')
            row.copyWith(
                id: 'saved-group-task',
                persistedCourseTaskKey: row.courseTaskKey)
          else
            row
      ]);
      final task = (await repository.loadJournal())
          .singleWhere((a) => a.activityId == '35');
      expect(task.status, 'submitted');
      expect(task.completedAt, isNotNull);

      f
        ..sendPersonalUid = false
        ..paths.clear();
      final limited = ChaoxingLocalClient(dio: f.dio, enableExams: false)
        ..previousAssignments = {task.id: task};
      final fetched =
          await _quickRefresh(limited, targeted: targeted, force: !targeted);
      await repository.mergeAndSave(fetched, completeSync: false);
      final saved = (await repository.loadJournal())
          .singleWhere((a) => a.courseTaskKey == task.courseTaskKey);
      expect(saved.status, 'submitted');
      expect(saved.completedAt, task.completedAt);
      expect(fetched.map((a) => a.courseTaskKey),
          isNot(contains(task.courseTaskKey)));
      expect(f.paths, contains('/v2/apis/taskStu/getActiveInfoForMe'));
      expect(f.paths, isNot(contains('/v2/apis/taskStu/getMyGroupInfo')));
      final source = limited.sourceResults
          .singleWhere((s) => s.source == 'classroomActivity:35');
      expect(source.phase, SyncSourcePhase.failed);
      expect(source.failedCourses, 1);
      expect(source.reasonCodes, ['personalIdentityUnavailable']);
      expect(limited.issues.map((i) => i.kind), [SyncIssueKind.partial]);

      f
        ..sendPersonalUid = true
        ..submittedTask = false
        ..paths.clear();
      await repository.mergeAndSave(
          await _quickRefresh(limited, targeted: targeted, force: !targeted));
      final reopened = (await repository.loadJournal())
          .singleWhere((a) => a.courseTaskKey == task.courseTaskKey);
      expect(reopened.id, task.id);
      expect(reopened.status, 'pending');
      expect(reopened.completedAt, isNull);
      expect(f.paths, contains('/v2/apis/taskStu/getMyGroupInfo'));
      expect(
          limited.sourceResults
              .singleWhere((s) => s.source == 'classroomActivity:35')
              .phase,
          SyncSourcePhase.success);
      expect(limited.issues, isEmpty);
    });
  }

  test('group task remains visible without UID or a saved row', () async {
    final f = ClassroomFixture()..sendPersonalUid = false;
    final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);

    final incoming = await _quickRefresh(client);
    final task = incoming.singleWhere((a) => a.activityId == '35');
    expect(task.title, '个人任务');
    expect(task.isInAssignmentScope, isTrue);
    expect(task.status, 'unknown');
    expect(task.completedAt, isNull);
    final source = client.sourceResults
        .singleWhere((s) => s.source == 'classroomActivity:35');
    expect(source.phase, SyncSourcePhase.partial);
    expect(source.unconfirmedCount, 1);
    expect(source.reasonCodes, ['personalIdentityUnavailable']);
  });

  test('explicit group-task unavailability replaces a saved row without UID',
      () async {
    SharedPreferences.setMockInitialValues({});
    final f = ClassroomFixture()..submittedTask = true;
    final signed = ChaoxingLocalClient(dio: f.dio, enableExams: false);
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(await _quickRefresh(signed));
    final task = (await repository.loadJournal())
        .singleWhere((a) => a.activityId == '35');
    expect(task.status, 'submitted');
    expect(task.completedAt, isNotNull);

    f
      ..sendPersonalUid = false
      ..deleted = true
      ..paths.clear();
    final limited = ChaoxingLocalClient(dio: f.dio, enableExams: false)
      ..previousAssignments = {task.id: task};
    await repository.mergeAndSave(await _quickRefresh(limited, force: true));
    final saved = (await repository.loadJournal())
        .singleWhere((a) => a.courseTaskKey == task.courseTaskKey);
    expect(saved.availability, AssignmentAvailability.unavailable);
    expect(saved.completedAt, isNull);
    expect(limited.issues, isEmpty);
    expect(f.paths, isNot(contains('/v2/apis/taskStu/getMyGroupInfo')));
  });

  test('single group-task recheck waits for personal identity', () async {
    final f = ClassroomFixture()..submittedTask = true;
    final signed = ChaoxingLocalClient(dio: f.dio, enableExams: false);
    final task =
        (await _quickRefresh(signed)).singleWhere((a) => a.activityId == '35');

    f.sendPersonalUid = false;
    final limited = ChaoxingLocalClient(dio: f.dio, enableExams: false);
    expect(await limited.fetchReturnedWork(task), isNull);

    f.deleted = true;
    final unavailable = await limited.fetchReturnedWork(task);
    expect(unavailable?.availability, AssignmentAvailability.unavailable);
  });

  test('forced refresh persists reopened and late-submitted classroom tasks',
      () async {
    SharedPreferences.setMockInitialValues({});
    final f = ClassroomFixture()..submittedTask = true;
    final now = DateTime.utc(2026, 12, 5);
    final client =
        ChaoxingLocalClient(dio: f.dio, enableExams: false, clock: () => now);
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(await _quickRefresh(client));
    final previous = await repository.loadJournal();
    final task = previous.singleWhere((r) => r.activityId == '35');
    final quiz = previous.singleWhere((r) => r.activityId == '42');
    expect(task.status, 'submitted');
    expect(task.completedAt, isNotNull);
    expect(task.deadlineAt!.isAfter(now), isTrue);
    expect(quiz.status, 'pending');
    expect(quiz.deadlineTrusted, isTrue);
    expect(quiz.deadlineAt, isNotNull);
    expect(quiz.deadlineAt!.isBefore(now), isTrue);
    client.previousAssignments = {for (final r in previous) r.id: r};
    f.paths.clear();
    f
      ..submittedTask = false
      ..answered = true;

    await repository.mergeAndSave(await _quickRefresh(client, force: true));
    final saved = await repository.loadJournal();
    final reopened = saved.singleWhere((r) => r.id == task.id);
    final lateSubmitted = saved.singleWhere((r) => r.id == quiz.id);
    expect([reopened.status, lateSubmitted.status], ['pending', 'submitted']);
    expect(reopened.completedAt, isNull);
    expect(f.paths, contains('/v2/apis/taskStu/getMyGroupInfo'));
    expect(f.paths, contains('/v2/apis/studentQuestion/getAnswerResult'));
  });

  test('quick refresh preserves the saved journal when the activity list fails',
      () async {
    SharedPreferences.setMockInitialValues({});
    final f = ClassroomFixture()..submittedTask = true;
    final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(await _quickRefresh(client));
    final previous = await repository.loadJournal();
    final previousSync = await repository.lastSyncAt();
    expect(previous, hasLength(2));
    client.previousAssignments = {for (final r in previous) r.id: r};
    f.listFails = true;

    final incoming = await _quickRefresh(client);
    expect(incoming, isEmpty);
    expect(client.sourceResults[1].phase, SyncSourcePhase.failed);
    expect(client.sourceResults[1].reasonCodes, contains('activityListFailed'));
    expect(client.lastSyncWarning, isNotNull);
    await repository.mergeAndSave(incoming, completeSync: false);
    expect((await repository.loadJournal()).map((r) => r.toJson()),
        previous.map((r) => r.toJson()));
    expect(await repository.lastSyncAt(), previousSync);
  });

  for (final (description, targeted, stop, deep) in [
    ('forced detail request fails', false, false, false),
    ('single-course detail request fails', true, false, false),
    ('detail source stops before dispatch', false, true, false),
    ('deep detail request fails', false, false, true),
  ]) {
    test('refresh preserves saved task when $description', () async {
      SharedPreferences.setMockInitialValues({});
      final f = ClassroomFixture()..submittedTask = true;
      final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);
      final repository = LocalAssignmentRepository();
      await repository
          .mergeAndSave(await _quickRefresh(client, targeted: targeted));
      final previous = await repository.loadJournal();
      final task = previous.singleWhere((r) => r.activityId == '35');
      expect(task.status, 'submitted');
      expect(task.completedAt, isNotNull);
      client.previousAssignments = {for (final r in previous) r.id: r};
      f.paths.clear();
      f.taskFails = !stop;
      var stopRequested = false;
      final progress = <AssignmentSyncProgress>[];
      client.onProgress = (event) {
        progress.add(event);
        if (stop && event.pendingDetailIds.contains(task.id)) {
          stopRequested = true;
        }
      };
      client.shouldStop = () => stopRequested;

      final incoming = deep
          ? await client.fetchAssignments()
          : await _quickRefresh(client, targeted: targeted, force: !targeted);
      final source = client.sourceResults
          .singleWhere((s) => s.source == 'classroomActivity:35');
      expect(client.lastSyncWarning, isNotNull);
      expect(source.failedCourses, 1);
      expect(source.reasonCodes,
          contains(stop ? 'sourceReadStopped' : 'personalDetailFailed'));
      expect(f.paths, contains('/v2/apis/active/student/activelist'));
      const personalPath = '/v2/apis/taskStu/getMyGroupInfo';
      expect(f.paths,
          stop ? isNot(contains(personalPath)) : contains(personalPath));
      await repository.mergeAndSave(incoming, completeSync: false);
      final afterFailure = await repository.loadJournal();
      final preserved = afterFailure.singleWhere((r) => r.id == task.id);
      expect(preserved.status, 'submitted');
      expect(preserved.completedAt, task.completedAt);
      expect(progress.last.pendingDetailIds, isEmpty);
      expect(
          progress.last.assignments.map((r) => r.id), isNot(contains(task.id)));

      client.onProgress = null;
      client.shouldStop = null;
      client.previousAssignments = {for (final r in afterFailure) r.id: r};
      f
        ..taskFails = false
        ..submittedTask = false;
      await repository.mergeAndSave(
          await _quickRefresh(client, targeted: targeted, force: !targeted));
      final saved = await repository.loadJournal();
      final reopened = saved.singleWhere((r) => r.id == task.id);
      expect(reopened.status, 'pending');
      expect(reopened.completedAt, isNull);
    });
  }

  test('forced refresh persists validated unknown and unavailable activities',
      () async {
    SharedPreferences.setMockInitialValues({});
    final f = ClassroomFixture()
      ..submittedTask = true
      ..answered = true;
    final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);
    final repository = LocalAssignmentRepository();
    await repository.mergeAndSave(await _quickRefresh(client));
    final previous = await repository.loadJournal();
    expect(previous.where((r) => r.status == 'submitted'), hasLength(2));
    client.previousAssignments = {for (final r in previous) r.id: r};
    f
      ..deleted = true
      ..answered = null;

    await repository.mergeAndSave(await _quickRefresh(client, force: true));
    final saved = await repository.loadJournal();
    final task = saved.singleWhere((r) => r.activityId == '35');
    final quiz = saved.singleWhere((r) => r.activityId == '42');
    expect(task.availability, AssignmentAvailability.unavailable);
    expect(task.completedAt, isNull);
    expect(quiz.status, 'unknown');
    expect(quiz.deadlineTrusted, isTrue);
    expect(client.issues, isEmpty);
  });

  test('an unparsed course keeps both classroom baselines incomplete',
      () async {
    final f = ClassroomFixture()..invalidExtraCourse = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    expect((await c.fetchAssignments()).length, 2);
    expect(c.failedCourses, 1);
    for (final s in c.sourceResults
        .where((s) => s.source.startsWith('classroomActivity:'))) {
      expect(s.phase, SyncSourcePhase.partial);
      expect(s.failedCourses, 1);
      expect(s.reasonCodes, contains('courseIdentityFailed'));
    }
  });
  test('activity authentication expiry retains successfully read formal work',
      () async {
    final f = ClassroomFixture()
      ..hasFormal = true
      ..taskHttpStatus = 401;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final rows = await c.fetchAssignments();
    expect(rows.where((a) => a.isFormal).length, 1);
    expect(c.sourceResults.first.phase, SyncSourcePhase.success);
    expect(c.sourceResults[1].phase, SyncSourcePhase.partial);
    expect(c.issues.any((i) => i.kind == SyncIssueKind.authExpired), isTrue);
  });
  test('type35 rate limit does not stop type42 in subsequent courses',
      () async {
    final f = ClassroomFixture()
      ..totalCourses = 2
      ..taskHttpStatus = 429;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final rows = await c.fetchAssignments();
    expect(
        rows.where((a) => a.activityType == 42 && a.status == 'pending').length,
        2);
    expect(c.sourceResults[2].phase, SyncSourcePhase.success);
    expect(c.sourceResults[1].failedCourses, 2);
    expect(
        f.paths.where((p) => p == '/v2/apis/taskStu/getMyGroupInfo').length, 1);
  });
  for (final cancel in [false, true]) {
    test(
        'last progress callback ${cancel ? 'cancels' : 'switches session'} without restoring old source results',
        () async {
      final f = ClassroomFixture();
      final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
      var changed = false;
      c.onProgress = (p) {
        if (!changed && p.resolvedCount == 2 && p.pendingDetailIds.isEmpty) {
          changed = true;
          if (cancel) {
            c.cancelActiveRequests();
          } else {
            c.clearSession();
          }
        }
      };
      final future = c.fetchAssignments();
      if (cancel) {
        await expectLater(
            future,
            throwsA(isA<SyncReadException>()
                .having((e) => e.issue.kind, 'kind', SyncIssueKind.cancelled)));
      } else {
        expect(await future, isEmpty);
        expect(c.sourceResults, isEmpty);
      }
      expect(changed, isTrue);
    });
  }
  test('conflicting types for the same activity never overwrite each other',
      () async {
    final f = ClassroomFixture()..duplicateActivity = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    expect(await c.fetchAssignments(), isEmpty);
    expect(
        c.sourceResults
            .where((s) => s.source.startsWith('classroomActivity:'))
            .every((s) => s.phase == SyncSourcePhase.failed),
        isTrue);
  });
  for (final single in [false, true]) {
    test(
        'normal ${single ? 'single-course' : 'full'} entry reads 35/42 without inbox and excludes 47',
        () async {
      final f = ClassroomFixture();
      final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
      final rows = single
          ? await c.fetchAssignmentsForCourse(courseId: '7', clazzId: '11')
          : await c.fetchAssignments();
      expect(rows.map((a) => a.activityType).toSet(), {35, 42});
      expect(
          rows.every((a) =>
              a.status == 'pending' &&
              a.isInAssignmentScope &&
              a.deadlineTrusted),
          isTrue);
      expect(c.issues, isEmpty);
      expect(
          c.sourceResults
              .where((s) => s.phase == SyncSourcePhase.success)
              .length,
          4);
      expect(c.sourceResults.last.phase, SyncSourcePhase.notEnabled);
    });
  }
  test('formal access refusal does not discard valid classroom tasks',
      () async {
    final f = ClassroomFixture()..formalFails = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    expect((await c.fetchAssignments()).length, 2);
    expect(c.sourceResults.first.phase, SyncSourcePhase.failed);
    expect(c.sourceResults[1].phase, SyncSourcePhase.success);
  });
  test('personal failure stays unknown and cannot contaminate another source',
      () async {
    final f = ClassroomFixture()
      ..taskFails = true
      ..answered = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final rows = await c.fetchAssignments();
    expect(rows.firstWhere((a) => a.activityType == 35).isPendingConfirmed,
        isFalse);
    expect(rows.firstWhere((a) => a.activityType == 42).status, 'submitted');
    expect(c.sourceResults[1].phase, SyncSourcePhase.partial);
    expect(c.sourceResults[2].phase, SyncSourcePhase.success);
  });
  test('another users answer cannot establish submission', () async {
    final f = ClassroomFixture()
      ..wrongUser = true
      ..answered = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final rows = await c.fetchAssignments();
    expect(rows.firstWhere((a) => a.activityType == 42).status, 'unknown');
    expect(rows.firstWhere((a) => a.activityType == 35).status, 'pending');
  });
  test(
      'deleted task stays outside the assignment scope without personal requests',
      () async {
    final f = ClassroomFixture()..deleted = true;
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final rows = await c.fetchAssignments();
    expect(rows.firstWhere((a) => a.activityType == 35).availability,
        AssignmentAvailability.unavailable);
    expect(f.paths, isNot(contains('/v2/apis/taskStu/getMyGroupInfo')));
  });
  test('session replacement retracts classroom preview and discards late data',
      () async {
    final f = ClassroomFixture()..gate = Completer<void>();
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final future = c.fetchAssignments();
    await f.started.future;
    c.clearSession();
    f.gate!.complete();
    expect(await future, isEmpty);
    expect(c.sourceResults, isEmpty);
    expect(c.issues, isEmpty);
  });
  test('progress announces the classroom stage before its gated detail',
      () async {
    final f = ClassroomFixture()..gate = Completer<void>();
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final stages = <AssignmentSyncStage>[];
    c.onProgress = (progress) => stages.add(progress.stage);
    final future = c.fetchAssignments();
    await f.started.future;
    expect(stages, contains(AssignmentSyncStage.classroomTasks));
    f.gate!.complete();
    await future;
  });
  test('explicit cancellation is never a valid empty source', () async {
    final f = ClassroomFixture()..gate = Completer<void>();
    final c = ChaoxingLocalClient(enableExams: false, dio: f.dio);
    final future = c.fetchAssignments();
    await f.started.future;
    c.cancelActiveRequests();
    f.gate!.complete();
    await expectLater(
        future,
        throwsA(isA<SyncReadException>()
            .having((e) => e.issue.kind, 'kind', SyncIssueKind.cancelled)));
  });
}
