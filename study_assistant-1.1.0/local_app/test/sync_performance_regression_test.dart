import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/assignment_sync_progress.dart';
import 'package:study_assistant_mobile/src/models/course.dart';
import 'package:study_assistant_mobile/src/models/course_notice.dart';
import 'package:study_assistant_mobile/src/models/course_term_preferences.dart';
import 'package:study_assistant_mobile/src/models/sync_report.dart';
import 'package:study_assistant_mobile/src/models/sync_scope.dart';
import 'package:study_assistant_mobile/src/models/sync_watermark_state.dart';
import 'package:study_assistant_mobile/src/services/course_term_catalog.dart';
import 'exam_sync_test.dart' show ExamFixture, accountGoRow;

const _classroomList = '/v2/apis/active/student/activelist';
const _phoneExamList = '/phone/moocAnalysis/examList';
const _emptyClassroom = {
  'result': 1,
  'data': {'activeList': []},
};

Future<List<Assignment>> _quickRefresh(ChaoxingLocalClient client) =>
    client.fetchAssignmentsForSync(
      automatic: false,
      forceDetailRevalidation: false,
      quickManual: true,
      knownNoticeIds: const {},
      collectCourseNotices: true,
      enableTaskEngineProbe: false,
      preferIncrementalDetails: true,
      watermarks: const SyncWatermarkState.empty(),
    );

void omitFirstExamCredential(ExamFixture f) {
  var first = true;
  f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) {
    if (first && o.uri.path == '/visit/stucoursemiddle') {
      first = false;
      f.middleReads++;
      f.requests.add(o);
      h.resolve(Response(
          requestOptions: o,
          statusCode: 200,
          data: '<input id="workEnc" value="synthetic">'));
    } else {
      h.next(o);
    }
  }));
}

void main() {
  test('quick refresh uses idle formal lanes for live classroom lists',
      () async {
    final f = ExamFixture()..courseCount = 3;
    final detailStarted = Completer<void>();
    final detailRelease = Completer<void>();
    final classroomRelease = Completer<void>();
    f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) async {
      final courseId = o.uri.queryParameters['courseId'];
      switch (o.uri.path) {
        case '/mooc2/work/list' when courseId == '7':
          f.requests.add(o);
          h.resolve(Response(
            requestOptions: o,
            statusCode: 200,
            data: '<li onclick="goTask(this);" data="/work/task?workId=9">'
                '<p class="overHidden2 fl">新作业</p>'
                '<p class="status fl">未提交</p></li>',
          ));
        case '/work/task':
          detailStarted.complete();
          await detailRelease.future;
          h.next(o);
        case _classroomList:
          f.requests.add(o);
          await classroomRelease.future;
          h.resolve(Response(
              requestOptions: o, statusCode: 200, data: _emptyClassroom));
        default:
          h.next(o);
      }
    }));
    final stages = <AssignmentSyncStage>[];
    final client = ChaoxingLocalClient(dio: f.dio)
      ..onProgress = (p) => stages.add(p.stage);
    final refresh = _quickRefresh(client);
    late final List<String> duringDetail;
    late final AssignmentSyncStage stageDuringDetail;
    try {
      await detailStarted.future;
      await pumpEventQueue();
      duringDetail = f.requests.map((o) => o.uri.path).toList();
      stageDuringDetail = stages.last;
    } finally {
      classroomRelease.complete();
      detailRelease.complete();
    }
    final rows = await refresh;

    expect(duringDetail.where((path) => path == _classroomList), hasLength(2));
    expect(duringDetail, isNot(contains(_phoneExamList)));
    expect(stageDuringDetail, AssignmentSyncStage.details);
    expect(f.requests.where((o) => o.uri.path == _classroomList), hasLength(3));
    expect(f.requests.where((o) => o.uri.path == '/exam/test'), hasLength(3));
    expect(rows.singleWhere((r) => r.title == '新作业').deadlineTrusted, isTrue);
    expect(rows.where((r) => r.isExam && !r.exam!.noticeOnly), hasLength(3));
    expect(client.lastFetchedNotices, hasLength(2));
  });

  test('quick refresh overlaps course lists within three total requests',
      () async {
    final f = ExamFixture()..courseCount = 3;
    final gate = Completer<void>();
    final waveStarted = Completer<void>();
    final active = <String>[];
    final entered = <String>[];
    var peak = 0;
    f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) async {
      final route = o.uri.path;
      if (route == _classroomList || route == _phoneExamList) {
        entered.add(route);
        active.add(route);
        if (active.length > peak) peak = active.length;
        if (active.length == 3 && !waveStarted.isCompleted) {
          waveStarted.complete();
        }
        await gate.future;
        active.remove(route);
      }
      if (route == _classroomList) {
        f.requests.add(o);
        h.resolve(Response(
            requestOptions: o, statusCode: 200, data: _emptyClassroom));
      } else {
        h.next(o);
      }
    }));
    final client = ChaoxingLocalClient(dio: f.dio);
    final refresh = _quickRefresh(client);
    late final List<String> concurrent;
    try {
      await waveStarted.future.timeout(const Duration(seconds: 3));
      concurrent = List.of(active);
    } finally {
      gate.complete();
    }
    final incoming = await refresh;

    expect(concurrent, hasLength(3));
    expect(concurrent, containsAll([_classroomList, _phoneExamList]));
    expect(peak, 3);
    expect(
        entered,
        unorderedEquals([
          for (var i = 0; i < 3; i++) ...[_classroomList, _phoneExamList],
        ]));
    expect(f.middleReads, 3);
    expect(f.requests.where((r) => r.uri.path == '/exam/test'), hasLength(3));
    expect(f.requests.where((r) => r.uri.path.endsWith('/getNoticeList')),
        hasLength(2)); // One page with new IDs, followed by its empty tail.
    expect(f.requests, hasLength(19));
    expect(client.lastFetchedNotices.map((n) => n.id), hasLength(2));
    expect(
        incoming.where((a) => a.isExam && !a.exam!.noticeOnly), hasLength(3));
    expect(client.sourceResults.map((s) => s.source), [
      'courseWork',
      'classroomActivity:35',
      'classroomActivity:42',
      'classroomActivity:77',
      'groupHistory',
      'exam',
      'examAccount',
      'examNotice',
      'courseNotice',
    ]);
  });

  for (final (status, route, kind) in [
    (429, _classroomList, SyncIssueKind.rateLimited),
    (200, _phoneExamList, SyncIssueKind.verificationRequired),
    (401, _phoneExamList, SyncIssueKind.authExpired),
    (503, _classroomList, SyncIssueKind.serverError),
    (200, _classroomList, SyncIssueKind.cancelled),
  ]) {
    test('quick refresh stops queued classroom and exams after $kind',
        () async {
      final f = ExamFixture()..courseCount = 5;
      final waveStarted = Completer<void>();
      final reject = Completer<void>();
      final releasePeers = Completer<void>();
      final dispatched = <String>[];
      f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) async {
        final path = o.uri.path;
        if (path != _classroomList && path != _phoneExamList) {
          h.next(o);
          return;
        }
        final course = o.uri.queryParameters['courseId'];
        dispatched.add('$path:$course');
        if (dispatched.length == 3) waveStarted.complete();
        if (path == route && course == '7') {
          await reject.future;
          h.resolve(Response(
            requestOptions: o,
            statusCode: status,
            data: kind == SyncIssueKind.verificationRequired
                ? {'status': false, 'code': 9010}
                : _emptyClassroom,
          ));
        } else {
          await releasePeers.future;
          if (path == _classroomList) {
            h.resolve(Response(
                requestOptions: o, statusCode: 200, data: _emptyClassroom));
          } else {
            h.next(o);
          }
        }
      }));
      final client = ChaoxingLocalClient(dio: f.dio, wait: (_) async {});
      final result = _quickRefresh(client);
      final checked = expectLater(
        result,
        throwsA(kind == SyncIssueKind.authExpired
            ? isA<ChaoxingAuthenticationException>()
            : isA<SyncReadException>()
                .having((e) => e.issue.kind, 'kind', kind)
                .having(
                    (e) => e.issue.circuitOpen, 'circuitOpen', status == 503)),
      );
      await waveStarted.future.timeout(const Duration(seconds: 3));
      final firstWave = List.of(dispatched);
      if (kind == SyncIssueKind.cancelled) client.cancelActiveRequests();
      reject.complete();
      await pumpEventQueue();
      releasePeers.complete();
      await checked;

      expect(
          firstWave,
          unorderedEquals(
              ['$_classroomList:7', '$_classroomList:8', '$_phoneExamList:7']));
      expect(dispatched, [
        ...firstWave,
        if (status == 503) '$_classroomList:7',
      ]);
      expect(f.requests.any((r) => r.uri.path == '/exam/test'), isFalse);
      expect(f.requests.any((r) => r.uri.path.endsWith('/getNoticeList')),
          isFalse);
      expect(client.lastFetchedNotices, isEmpty);
      expect(client.syncReadWasRestricted, kind != SyncIssueKind.cancelled);
    });
  }

  test('queued exam reads from a replaced session cannot publish sources',
      () async {
    final oldGate = Completer<void>();
    final f = ExamFixture()
      ..courseCount = 5
      ..gate = oldGate;
    final client = f.client();
    final old = _quickRefresh(client);
    await f.started.future;

    client.clearSession();
    f
      ..gate = null
      ..courseCount = 1;
    final current = await _quickRefresh(client);
    expect(current.where((a) => a.isExam && !a.exam!.noticeOnly), hasLength(1));
    final sources = client.sourceResults;
    final notices = client.lastFetchedNotices.map((n) => n.id).toList();
    final timings = client.diagnostics.phaseElapsedMs;
    oldGate.complete();
    expect(await old, isEmpty);

    expect(client.sourceResults, same(sources));
    expect(client.lastFetchedNotices.map((n) => n.id), notices);
    expect(client.diagnostics.phaseElapsedMs, timings);
    expect(client.lastFailedCourseKeys, isEmpty);
    expect(
        f.requests.where((r) =>
            r.uri.path == _phoneExamList &&
            const {'10', '11'}.contains(r.uri.queryParameters['courseId'])),
        isEmpty);
  });

  for (final singleCourse in [false, true]) {
    test('one refresh shares credential page, not exam lists ($singleCourse)',
        () async {
      final f = ExamFixture();
      final c = f.client();
      Future<void> refresh() async {
        final rows = singleCourse
            ? await c.fetchAssignmentsForCourse(courseId: '7', clazzId: '11')
            : await c.fetchAssignments();
        expect(
            rows.where((a) => a.isExam && !a.exam!.noticeOnly), hasLength(1));
        expect(c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
            SyncSourcePhase.success);
      }

      await refresh();
      expect(f.middleReads, 1); // Previously two GETs per course per refresh.
      expect(c.requestTimings['课程入口']?.count, 1);
      if (!singleCourse) expect(c.requestTimings['账号考试']?.count, 1);
      expect(f.requests.where((r) => r.uri.path == '/exam/test'), hasLength(1));
      await refresh(); // Manual refresh still contacts all list sources.
      expect(f.middleReads, 2);
      expect(f.requests.where((r) => r.uri.path == '/exam/test'), hasLength(2));
      expect(f.requests.where((r) => r.uri.path.endsWith('/examList')),
          hasLength(2));
      c.clearSession();
      await refresh();
      expect(f.middleReads, 3);
    });
  }

  test('missing exam credential is reread rather than reused', () async {
    final f = ExamFixture();
    omitFirstExamCredential(f);
    final c = f.client();
    await c.fetchAssignments();
    expect(f.middleReads, 2);
    expect(c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
        SyncSourcePhase.success);
  });

  test('redirects are revalidated while terminal course page is shared',
      () async {
    final f = ExamFixture();
    f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) {
      if (o.uri.path != '/visit/stucoursemiddle') {
        h.next(o);
        return;
      }
      f.middleReads++;
      f.requests.add(o);
      h.resolve(Response(
          requestOptions: o,
          statusCode: 302,
          headers: Headers.fromMap({
            'location': [
              'https://mooc2-ans.chaoxing.com/mooc2-ans/mycourse/stu?courseid=7&clazzid=11'
            ]
          })));
    }));
    final c = f.client();
    await c.fetchAssignments();
    expect(f.middleReads, 2); // Redirects never cached or bypassed.
    expect(f.requests.where((r) => r.uri.path == '/mooc2-ans/mycourse/stu'),
        hasLength(1)); // Previously two terminal GETs.
    expect(c.requestTimings['课程入口']?.count, 3);
    expect(c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
        SyncSourcePhase.success);
  });

  test('failed formal collection invalidates shared credentials', () async {
    final f = ExamFixture()..formalHttp = 403;
    await f.client().fetchAssignments();
    expect(f.middleReads, 2);
  });

  test('uncached redirect still rejects changed class identity', () async {
    final f = ExamFixture()
      ..redirectedMiddle = true
      ..redirectedClass = '12';
    omitFirstExamCredential(f);
    final c = f.client();
    await c.fetchAssignments();
    expect(f.middleReads, 2);
    expect(f.requests.any((r) => r.uri.path == '/mooc2-ans/mycourse/stu'),
        isFalse);
    expect(c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
        SyncSourcePhase.partial);
  });

  test('session replacement discards a cancelled refresh cache', () async {
    final f = ExamFixture()..gate = Completer<void>();
    final c = f.client();
    final old = c.fetchAssignments();
    await f.started.future;
    c.clearSession();
    f.gate!.complete();
    expect(await old, isEmpty);
    f.gate = null;
    await c.fetchAssignments();
    expect(f.middleReads, 2);
  });

  test(
      'current scope skips archived course requests while preserving account exams and shrinking HTTP count vs all',
      () async {
    final now = DateTime.utc(2026, 11, 20, 4);
    final rawCatalog = [
      {
        'courseId': '7',
        'clazzId': '11',
        'courseName': '本学期课程A',
        'folderName': '2026年秋'
      },
      {
        'courseId': '8',
        'clazzId': '11',
        'courseName': '本学期课程B',
        'folderName': '2026年秋'
      },
      {
        'courseId': '9',
        'clazzId': '11',
        'courseName': '往期课程C',
        'folderName': '2025年秋'
      },
      {
        'courseId': '10',
        'clazzId': '11',
        'courseName': '往期课程D',
        'folderName': '2025年秋'
      },
    ];
    final termCatalog = CourseTermCatalog.build(
      courses: [
        for (final row in rawCatalog)
          CourseRef(
            courseId: row['courseId']!,
            clazzId: row['clazzId']!,
            name: row['courseName']!,
            folderName: row['folderName'],
          ),
      ],
      assignments: const [],
      notices: const <CourseNotice>[],
      preferences: const CourseTermPreferences.empty(),
      now: now,
    );

    ExamFixture buildFixture() {
      final f = ExamFixture()
        ..accountHtml = accountGoRow(
          title: '全国统考',
          time: '2030-06-09 09:00 至 2030-06-09 11:00',
          courseId: '7',
          clazzId: '11',
          examId: '501',
        );
      f.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (o, h) {
        if (o.uri.path == '/mycourse/backclazzdata') {
          f.requests.add(o);
          h.resolve(Response(
            requestOptions: o,
            statusCode: 200,
            data: {'courses': rawCatalog},
          ));
          return;
        }
        h.next(o);
      }));
      return f;
    }

    final currentFx = buildFixture();
    final currentClient = currentFx.client()
      ..nextSyncCourseSelector = (catalog) => SyncScopeSelection.select(
            catalog: catalog,
            scope: AssignmentSyncScope.current,
            termCatalog: termCatalog,
          );
    final currentRows = await currentClient.fetchAssignments();

    final allFx = buildFixture();
    final allClient = allFx.client()
      ..nextSyncCourseSelector = (catalog) => SyncScopeSelection.select(
            catalog: catalog,
            scope: AssignmentSyncScope.all,
            termCatalog: termCatalog,
          );
    final allRows = await allClient.fetchAssignments();

    expect(currentClient.plannedCourses, 2);
    expect(currentClient.skippedCourses, 2);
    expect(allClient.plannedCourses, 4);
    expect(allClient.skippedCourses, 0);
    expect(currentFx.requests.length, lessThan(allFx.requests.length));
    expect(
      currentFx.requests.where((r) => const {'9', '10'}.contains(
          r.uri.queryParameters['courseId'] ??
              r.uri.queryParameters['courseid'])),
      isEmpty,
    );
    expect(
      currentFx.requests
          .where((r) => r.uri.path == '/exam-ans/exam/test/examcode/examlist'),
      hasLength(1),
    );
    expect(
      currentRows.any((a) => a.id == 'cx:exam:7:11:501'),
      isTrue,
    );
    expect(
        allRows.where((a) => a.isExam && !a.exam!.noticeOnly).length,
        greaterThan(
            currentRows.where((a) => a.isExam && !a.exam!.noticeOnly).length));
  });
}
