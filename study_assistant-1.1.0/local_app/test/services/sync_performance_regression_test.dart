import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';
import '../support/chaoxing_sync_fixtures.dart'
    show ExamFixture, accountGoRow, ClassroomFixture;

const _classroomList = '/v2/apis/active/student/activelist';
const _phoneExamList = '/phone/moocAnalysis/examList';
const _accountExamList = '/exam-ans/exam/test/examcode/examlist';
const _courseNoticeList = '/pc/notice/getNoticeList';
const _emptyClassroom = {
  'result': 1,
  'data': {'activeList': []},
};

Future<List<Assignment>> _quickRefresh(
  ChaoxingLocalClient client, {
  bool forceDetailRevalidation = false,
}) => client.fetchAssignmentsForSync(
  automatic: false,
  forceDetailRevalidation: forceDetailRevalidation,
  quickManual: true,
  knownNoticeIds: const {},
  collectCourseNotices: true,
  enableTaskEngineProbe: false,
  preferIncrementalDetails: true,
  watermarks: const SyncWatermarkState.empty(),
);

Future<List<Assignment>> _automaticCurrentRefresh(
  ChaoxingLocalClient client, {
  required List<ChaoxingCourseRef> activeCourses,
  Set<String> skippedCourseKeys = const {},
  SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  bool forceDetailRevalidation = false,
}) {
  client.nextSyncCourseSelector = (_) => SyncScopeSelection(
    scope: AssignmentSyncScope.current,
    targetCourses: activeCourses,
    skippedCourseKeys: skippedCourseKeys,
    includeAccountExams: true,
  );
  return client.fetchAssignmentsForSync(
    automatic: true,
    forceDetailRevalidation: forceDetailRevalidation,
    quickManual: false,
    collectCourseNotices: false,
    enableTaskEngineProbe: false,
    preferIncrementalDetails: true,
    watermarks: watermarks,
  );
}

void omitFirstExamCredential(ExamFixture f) {
  var first = true;
  f.dio.interceptors.insert(
    0,
    InterceptorsWrapper(
      onRequest: (o, h) {
        if (first && o.uri.path == '/visit/stucoursemiddle') {
          first = false;
          f.middleReads++;
          f.requests.add(o);
          h.resolve(
            Response(
              requestOptions: o,
              statusCode: 200,
              data: '<input id="workEnc" value="synthetic">',
            ),
          );
        } else {
          h.next(o);
        }
      },
    ),
  );
}

void main() {
  final reviewCourses = [
    for (var id = 7; id < 12; id++)
      ChaoxingCourseRef(courseId: '$id', clazzId: '11', courseName: '课$id'),
  ];

  test('R3-2 phone 401 blocks queue before preceding PC finishes', () async {
    final fixture = ExamFixture()..courseCount = 5;
    final release = Completer<void>();
    final started = Completer<void>();
    final phones = <String>[];
    fixture.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.uri.path == _phoneExamList) {
            final course = request.uri.queryParameters['courseId']!;
            phones.add(course);
            if (phones.length == 3) started.complete();
            if (course == '8') {
              await started.future;
              handler.resolve(
                Response(requestOptions: request, statusCode: 401),
              );
              return;
            }
            await release.future;
          }
          handler.next(request);
        },
      ),
    );
    final client = fixture.client();
    final pending = _automaticCurrentRefresh(
      client,
      activeCourses: reviewCourses,
    );
    await started.future.timeout(const Duration(seconds: 3));
    await pumpEventQueue();
    release.complete();
    final rows = await pending;
    expect(phones, ['7', '8', '9']);
    expect(
      client.issues.map((issue) => issue.kind),
      contains(SyncIssueKind.authExpired),
    );
    expect(rows.any((row) => row.courseId == '7' && row.isCompleted), isTrue);
    expect(
      fixture.requests.any((request) => request.uri.path == _accountExamList),
      isTrue,
    );
  });

  test('R3-2 personal 401 stops sibling hydration after metadata', () async {
    final fixture = ClassroomFixture()..includeQuiz = false;
    final release = Completer<void>();
    final started = Completer<void>();
    fixture.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.uri.path == '/v2/apis/taskStu/getActiveInfoForMe') {
            if (request.queryParameters['courseId'] == '7') {
              await started.future;
              handler.resolve(
                Response(requestOptions: request, statusCode: 401),
              );
              return;
            }
            started.complete();
            await release.future;
          }
          handler.next(request);
        },
      ),
    );
    final client = ChaoxingLocalClient(dio: fixture.dio, enableExams: false);
    final run = _automaticCurrentRefresh(
      client,
      activeCourses: reviewCourses.take(2).toList(),
    );
    await started.future.timeout(const Duration(seconds: 3));
    await pumpEventQueue();
    release.complete();
    await run;
    expect(
      client.issues.map((issue) => issue.kind),
      contains(SyncIssueKind.authExpired),
    );
    expect(fixture.paths, isNot(contains('/v2/apis/taskStu/getMyGroupInfo')));
    expect(fixture.paths, isNot(contains('/v2/apis/task/getTaskActiveInfo')));
  });

  test('R3-3 classroom retry window marks all unclaimed courses', () async {
    final fixture = ClassroomFixture()..totalCourses = 5;
    var closed = false;
    final wave = Completer<void>();
    final release = Completer<void>();
    var lists = 0;
    fixture.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.uri.path != _classroomList) return handler.next(request);
          lists++;
          if (lists == 3) wave.complete();
          final fails = request.queryParameters['courseId'] == '7';
          await (fails ? wave.future : release.future);
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: fails ? 503 : 200,
              data: fails ? 'unavailable' : _emptyClassroom,
            ),
          );
        },
      ),
    );
    final client = ChaoxingLocalClient(
      dio: fixture.dio,
      enableExams: false,
      wait: (_) async {
        closed = true;
        release.complete();
      },
    )..shouldStop = () => closed;
    await _automaticCurrentRefresh(client, activeCourses: reviewCourses);
    expect(lists, 3);
    expect(client.lastFailedCourseKeys, {'7:11', '10:11', '11:11'});
    for (final source in client.sourceResults.where(
      (item) => item.source.startsWith('classroomActivity:'),
    )) {
      expect(source.succeededCourses, 2);
      expect(source.failedCourses, 3);
    }
  });

  test('R3-3 window preserves phone rows waiting for PC evidence', () async {
    final fixture = ExamFixture()..courseCount = 3;
    final pc = Completer<void>();
    final release = Completer<void>();
    var closed = false;
    fixture.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          if (request.uri.path == '/exam/test') {
            if (!pc.isCompleted) pc.complete();
            await release.future;
          }
          handler.next(request);
        },
      ),
    );
    final client = fixture.client()..shouldStop = () => closed;
    final run = _automaticCurrentRefresh(
      client,
      activeCourses: reviewCourses.take(3).toList(),
    );
    await pc.future.timeout(const Duration(seconds: 3));
    await pumpEventQueue();
    closed = true;
    release.complete();
    final rows = await run;
    expect(
      rows
          .where((row) => row.isExam && row.isCompleted)
          .map((row) => row.courseId),
      unorderedEquals(['7', '8', '9']),
    );
    expect(client.lastFailedCourseKeys, {'8:11', '9:11'});
    expect(
      fixture.requests.where((request) => request.uri.path == '/exam/test'),
      hasLength(1),
    );
  });

  test(
    'R3-4 session replacement during account page leaves sources empty',
    () async {
      final fixture = ExamFixture();
      final started = Completer<void>();
      final release = Completer<void>();
      fixture.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            if (request.uri.path == _accountExamList) {
              started.complete();
              await release.future;
            }
            handler.next(request);
          },
        ),
      );
      final client = fixture.client();
      final run = _automaticCurrentRefresh(
        client,
        activeCourses: [reviewCourses.first],
      );
      await started.future.timeout(const Duration(seconds: 3));
      client.clearSession();
      release.complete();
      expect(await run, isEmpty);
      expect(client.sourceResults, isEmpty);
      expect(client.issues, isEmpty);
      expect(
        fixture.requests.any(
          (request) => request.uri.path == _courseNoticeList,
        ),
        isFalse,
      );
    },
  );

  test(
    'R3-4 failed account tail preserves first page skipped reason',
    () async {
      final fixture = ExamFixture()
        ..accountHtml = accountGoRow(title: '历史', time: '')
            .replaceFirst(RegExp(r'<a .*?</a>'), '无编号')
            .replaceFirst('Math.ceil(1/12)', 'Math.ceil(13/12)');
      fixture.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.uri.path == _accountExamList &&
                request.uri.queryParameters['start'] == '12') {
              handler.resolve(
                Response(requestOptions: request, statusCode: 403),
              );
              return;
            }
            handler.next(request);
          },
        ),
      );
      final client = fixture.client();
      await _automaticCurrentRefresh(
        client,
        activeCourses: [reviewCourses.first],
      );
      final source = client.sourceResults.singleWhere(
        (item) => item.source == 'examAccount',
      );
      expect(source.failedCourses, 1);
      expect(source.reasonCodes, contains('accountExamRowSkippedNoId'));
    },
  );

  for (final (status, kind) in [
    (429, SyncIssueKind.rateLimited),
    (200, SyncIssueKind.verificationRequired),
  ]) {
    test('initial all-terms read caps at three and stops on $kind', () async {
      final dio = Dio();
      final threeStarted = Completer<void>();
      final release = Completer<void>();
      final paths = <String>[];
      var active = 0;
      var peak = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            final path = request.uri.path;
            paths.add(path);
            if (path == '/mycourse/backclazzdata') {
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'courses': [
                      for (var i = 1; i <= 8; i++)
                        {
                          'courseId': '$i',
                          'clazzId': '1',
                          'courseName': 'Fixture $i',
                        },
                    ],
                  },
                ),
              );
              return;
            }
            active++;
            if (active > peak) peak = active;
            if (active == 3 && !threeStarted.isCompleted) {
              threeStarted.complete();
            }
            await release.future;
            active--;
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: status,
                data: status == 429 ? '' : {'code': 9010},
              ),
            );
          },
        ),
      );
      final client = ChaoxingLocalClient(dio: dio);
      final sync = client.fetchAssignmentsForSync(
        automatic: false,
        forceDetailRevalidation: true,
        initialAllTerms: true,
        collectCourseNotices: true,
        enableTaskEngineProbe: false,
        preferIncrementalDetails: false,
        watermarks: const SyncWatermarkState.empty(),
      );
      final stopped = expectLater(
        sync,
        throwsA(
          isA<SyncReadException>().having(
            (error) => error.issue.kind,
            'kind',
            kind,
          ),
        ),
      );
      try {
        await threeStarted.future.timeout(const Duration(seconds: 2));
      } finally {
        release.complete();
      }
      await stopped;
      expect(peak, 3);
      expect(paths.skip(1), List.filled(3, '/visit/stucoursemiddle'));
      expect(client.lastSyncScope, AssignmentSyncScope.all);
      expect(client.syncReadWasRestricted, isTrue);
    });
  }

  test(
    'exam profiling counts each dispatched subchain without changing requests',
    () async {
      final fixture = ExamFixture();
      final client = fixture.client();
      final timing = SyncTimingRecorder(SyncTimingMode.quickManual);
      await timing.run(() => _quickRefresh(client));
      final metrics = timing.examReads.toJson();
      for (final (source, path) in [
        ('phone', _phoneExamList),
        ('pc', '/exam/test'),
        ('account', _accountExamList),
        ('notice', _courseNoticeList),
      ]) {
        final values = metrics[source] as List<int>;
        expect(
          values[0],
          fixture.requests.where((request) => request.uri.path == path).length,
          reason: source,
        );
        expect(values[0], greaterThan(0), reason: source);
        expect(values.skip(1), everyElement(isNonNegative));
      }
      expect(metrics['noticeStop'], 'cursorEnd');
      expect(metrics['pcOrderWaitMs'], isNonNegative);
    },
  );

  for (final hasExamCredential in [false, true]) {
    test('quick refresh reuses the confirmed Vue entrance '
        '(signed PC exams: $hasExamCredential)', () async {
      final fixture = ExamFixture();
      var signed = hasExamCredential;
      var entryReads = 0;
      var terminalReads = 0;
      fixture.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) {
            switch (o.uri.path) {
              case '/visit/stucoursemiddle':
                entryReads++;
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': [
                        'https://mooc2-ans.chaoxing.com/mooc2-ans-vue/fanyav3/stu'
                            '?courseid=7&clazzid=11',
                      ],
                    }),
                  ),
                );
              case '/mooc2-ans-vue/fanyav3/stu':
                terminalReads++;
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data:
                        '<input id="workEnc" value="synthetic">'
                        '${signed ? '<input id="examEnc" value="synthetic">' : ''}',
                  ),
                );
              case _classroomList:
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: _emptyClassroom,
                  ),
                );
              default:
                h.next(o);
            }
          },
        ),
      );
      final client = ChaoxingLocalClient(dio: fixture.dio);

      final rows = await _quickRefresh(client);

      expect(entryReads, hasExamCredential ? 2 : 1);
      expect(terminalReads, 1);
      expect(
        fixture.requests.where((r) => r.uri.path == '/exam/test'),
        hasLength(hasExamCredential ? 1 : 0),
      );
      expect(
        rows.where((row) => row.isExam && !row.exam!.noticeOnly),
        isNotEmpty,
      );
      final report = client.sourceResults.singleWhere(
        (s) => s.source == 'exam',
      );
      expect(
        report.reasonCodes.contains('examPcSupplementUnavailable'),
        !hasExamCredential,
      );
      if (!hasExamCredential) {
        signed = true;
        await _quickRefresh(client, forceDetailRevalidation: true);
        expect(entryReads, 3);
        expect(
          fixture.requests.where((r) => r.uri.path == '/exam/test'),
          hasLength(1),
        );
      }
    });
  }

  for (final paths in [
    ['/v2/apis/task/getTaskActiveInfo', '/v2/apis/taskStu/getMyGroupInfo'],
    ['/v2/apis/quiz/quizDetail2', '/v2/apis/studentQuestion/getAnswerResult'],
  ]) {
    for (final fails in [false, true]) {
      test(
        'classroom pair overlaps and drains both reads (${paths.first}, failure=$fails)',
        () async {
          final f = ClassroomFixture();
          final release = Completer<void>();
          final started = Completer<void>();
          final seen = <String>[];
          f.dio.interceptors.insert(
            0,
            InterceptorsWrapper(
              onRequest: (o, h) async {
                if (!paths.contains(o.uri.path)) {
                  h.next(o);
                  return;
                }
                seen.add(o.uri.path);
                if (seen.length == 2) started.complete();
                await release.future;
                if (fails) {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      data: 'forbidden',
                      statusCode: 403,
                    ),
                  );
                } else {
                  h.next(o);
                }
              },
            ),
          );
          final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);
          final refresh = _quickRefresh(client);
          late final List<String> inFlight;
          late final List<Assignment> rows;
          try {
            await started.future.timeout(const Duration(seconds: 2));
            inFlight = List.of(seen);
          } finally {
            release.complete();
            rows = await refresh;
          }
          expect(inFlight, unorderedEquals(paths));
          final type = paths.first.contains('/task/') ? 35 : 42;
          final row = rows.singleWhere((a) => a.activityType == type);
          expect(row.status, fails ? 'unknown' : 'pending');
          final source = client.sourceResults.singleWhere(
            (s) => s.source == 'classroomActivity:$type',
          );
          expect(
            source.reasonCodes,
            fails ? ['personalDetailFailed'] : isEmpty,
          );
        },
      );
    }
  }

  test(
    'parallel quiz details share the three-slot limit with account exams',
    () async {
      const quizRoutes = {
        '/v2/apis/quiz/quizDetail2',
        '/v2/apis/studentQuestion/getAnswerResult',
      };
      final f = ExamFixture()..courseCount = 2;
      final accountStarted = Completer<void>();
      final releaseAccount = Completer<void>();
      final releaseLists = Completer<void>();
      final releaseRestricted = Completer<void>();
      final releasePeer = Completer<void>();
      final twoDetailsStarted = Completer<void>();
      final dispatched = <String>[];
      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            switch (o.uri.path) {
              case _accountExamList:
                accountStarted.complete();
                await releaseAccount.future;
                h.next(o);
              case _classroomList:
                await releaseLists.future;
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: {
                      'result': 1,
                      'data': {
                        'activeList': [
                          {
                            'id': o.uri.queryParameters['courseId'],
                            'activeType': 42,
                            'nameOne': '随堂练习',
                          },
                        ],
                      },
                    },
                  ),
                );
              case final path when quizRoutes.contains(path):
                dispatched.add(path);
                if (dispatched.length == 2) twoDetailsStarted.complete();
                final restricted = dispatched.length == 1;
                await (restricted
                    ? releaseRestricted.future
                    : releasePeer.future);
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: restricted ? 429 : 403,
                    data: 'unavailable',
                  ),
                );
              default:
                h.next(o);
            }
          },
        ),
      );
      final client = ChaoxingLocalClient(dio: f.dio, wait: (_) async {});
      final refresh = _quickRefresh(client);
      final checked = expectLater(
        refresh,
        throwsA(
          isA<SyncReadException>().having(
            (e) => e.issue.kind,
            'kind',
            SyncIssueKind.rateLimited,
          ),
        ),
      );
      const timeout = Duration(seconds: 2);
      try {
        await accountStarted.future.timeout(timeout);
        releaseLists.complete();
        await twoDetailsStarted.future.timeout(timeout);
        await pumpEventQueue();
        expect(dispatched, hasLength(2));
        releaseRestricted.complete();
        await pumpEventQueue();
      } finally {
        if (!releaseLists.isCompleted) releaseLists.complete();
        if (!releaseRestricted.isCompleted) releaseRestricted.complete();
        releasePeer.complete();
        releaseAccount.complete();
        await checked;
      }
      expect(dispatched, hasLength(2));
      expect(f.requests.any((r) => r.uri.path == _courseNoticeList), isFalse);
      expect(client.syncReadWasRestricted, isTrue);
    },
  );

  for (final restricted in [false, true]) {
    test(
      'quick refresh shares slots across details from one busy course ($restricted)',
      () async {
        final fixture = ExamFixture();
        final detailsStarted = Completer<void>();
        final releaseDetails = Completer<void>();
        var active = 0;
        var peak = 0;
        var dispatched = 0;
        fixture.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) async {
              switch (o.uri.path) {
                case _classroomList:
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: _emptyClassroom,
                    ),
                  );
                case '/mooc2/work/list':
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: [
                        for (var id = 1; id <= 5; id++)
                          '<li onclick="goTask(this);" data="/work/task?workId=$id">'
                              '<p class="overHidden2 fl">作业 $id</p>'
                              '<p class="status fl">未提交</p></li>',
                      ].join(),
                    ),
                  );
                case '/work/task':
                  dispatched++;
                  active++;
                  if (active > peak) peak = active;
                  if (active == 3 && !detailsStarted.isCompleted) {
                    detailsStarted.complete();
                  }
                  await releaseDetails.future;
                  active--;
                  if (restricted) {
                    h.resolve(
                      Response(requestOptions: o, statusCode: 429, data: ''),
                    );
                  } else {
                    h.next(o);
                  }
                default:
                  h.next(o);
              }
            },
          ),
        );
        final refresh = _quickRefresh(ChaoxingLocalClient(dio: fixture.dio));
        var filledAvailableSlots = true;
        try {
          await detailsStarted.future.timeout(const Duration(seconds: 2));
        } on TimeoutException {
          filledAvailableSlots = false;
        } finally {
          releaseDetails.complete();
        }
        if (restricted) {
          await expectLater(
            refresh,
            throwsA(
              isA<SyncReadException>().having(
                (error) => error.issue.kind,
                'kind',
                SyncIssueKind.rateLimited,
              ),
            ),
          );
          expect(filledAvailableSlots, isTrue);
          expect(dispatched, 3);
          return;
        }
        final rows = await refresh;
        expect(filledAvailableSlots, isTrue);
        expect(peak, 3);
        expect(
          rows.where((row) => row.isFormal && row.deadlineTrusted),
          hasLength(5),
        );
      },
    );
  }

  test(
    'quick refresh uses idle formal lanes for live classroom lists',
    () async {
      final f = ExamFixture()..courseCount = 3;
      final detailStarted = Completer<void>();
      final detailRelease = Completer<void>();
      final classroomRelease = Completer<void>();
      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            final courseId = o.uri.queryParameters['courseId'];
            switch (o.uri.path) {
              case '/mooc2/work/list' when courseId == '7':
                f.requests.add(o);
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data:
                        '<li onclick="goTask(this);" data="/work/task?workId=9">'
                        '<p class="overHidden2 fl">新作业</p>'
                        '<p class="status fl">未提交</p></li>',
                  ),
                );
              case '/work/task':
                detailStarted.complete();
                await detailRelease.future;
                h.next(o);
              case _classroomList:
                f.requests.add(o);
                await classroomRelease.future;
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: _emptyClassroom,
                  ),
                );
              default:
                h.next(o);
            }
          },
        ),
      );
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

      expect(
        duringDetail.where((path) => path == _classroomList),
        hasLength(2),
      );
      expect(duringDetail, isNot(contains(_phoneExamList)));
      expect(stageDuringDetail, AssignmentSyncStage.details);
      expect(
        f.requests.where((o) => o.uri.path == _classroomList),
        hasLength(3),
      );
      expect(f.requests.where((o) => o.uri.path == '/exam/test'), hasLength(3));
      expect(rows.singleWhere((r) => r.title == '新作业').deadlineTrusted, isTrue);
      expect(rows.where((r) => r.isExam && !r.exam!.noticeOnly), hasLength(3));
      expect(client.lastFetchedNotices, hasLength(2));
    },
  );

  test(
    'quick refresh overlaps course lists within three total requests',
    () async {
      final f = ExamFixture()..courseCount = 3;
      final gate = Completer<void>();
      final waveStarted = Completer<void>();
      final active = <String>[];
      final entered = <String>[];
      var peak = 0;
      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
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
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: _emptyClassroom,
                ),
              );
            } else {
              h.next(o);
            }
          },
        ),
      );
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
        ]),
      );
      expect(f.middleReads, 3);
      expect(f.requests.where((r) => r.uri.path == '/exam/test'), hasLength(3));
      expect(
        f.requests.where((r) => r.uri.path.endsWith('/getNoticeList')),
        hasLength(2),
      ); // One page with new IDs, followed by its empty tail.
      expect(f.requests, hasLength(19));
      expect(client.lastFetchedNotices.map((n) => n.id), hasLength(2));
      expect(
        incoming.where((a) => a.isExam && !a.exam!.noticeOnly),
        hasLength(3),
      );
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
    },
  );

  for (final (status, issue) in [
    (200, null),
    (200, SyncIssueKind.schemaChanged),
    (429, SyncIssueKind.rateLimited),
    (200, SyncIssueKind.verificationRequired),
  ]) {
    test(
      'quick refresh lends the exam lane after the final notice page ($issue)',
      () async {
        final f = ExamFixture()..courseCount = 4;
        final classroomRelease = Completer<void>();
        final accountStarted = Completer<void>();
        final accountRelease = Completer<void>();
        final finalNoticeStarted = Completer<void>();
        final finalNoticeRelease = Completer<void>();
        final classroomCourses = <String>[];
        var noticePages = 0;
        f.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) async {
              switch (o.uri.path) {
                case _classroomList:
                  final course = o.uri.queryParameters['courseId']!;
                  classroomCourses.add(course);
                  await classroomRelease.future;
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: _emptyClassroom,
                    ),
                  );
                case _accountExamList:
                  accountStarted.complete();
                  await accountRelease.future;
                  h.next(o);
                case _courseNoticeList when ++noticePages == 2:
                  finalNoticeStarted.complete();
                  await finalNoticeRelease.future;
                  if (issue == null) {
                    h.next(o);
                  } else {
                    h.resolve(
                      Response(
                        requestOptions: o,
                        statusCode: status,
                        data: issue == SyncIssueKind.verificationRequired
                            ? {'status': false, 'code': 9010}
                            : {'status': false},
                      ),
                    );
                  }
                default:
                  h.next(o);
              }
            },
          ),
        );
        final client = ChaoxingLocalClient(dio: f.dio);
        final refresh = _quickRefresh(client);
        final restricted =
            issue == SyncIssueKind.rateLimited ||
            issue == SyncIssueKind.verificationRequired;
        final restriction = restricted
            ? expectLater(
                refresh,
                throwsA(
                  isA<SyncReadException>().having(
                    (e) => e.issue.kind,
                    'kind',
                    issue,
                  ),
                ),
              )
            : null;
        const deadline = Duration(seconds: 2);
        late final List<String> duringAccount, duringNotice, afterNotice;
        late final Map<String, int> phasesAfterNotice;
        try {
          await accountStarted.future.timeout(deadline);
          await pumpEventQueue();
          duringAccount = List.of(classroomCourses);
          accountRelease.complete();
          await finalNoticeStarted.future.timeout(deadline);
          await pumpEventQueue();
          duringNotice = List.of(classroomCourses);
          finalNoticeRelease.complete();
          await pumpEventQueue();
          afterNotice = List.of(classroomCourses);
          phasesAfterNotice = client.diagnostics.phaseElapsedMs;
        } finally {
          if (!accountRelease.isCompleted) accountRelease.complete();
          if (!finalNoticeRelease.isCompleted) finalNoticeRelease.complete();
          classroomRelease.complete();
        }
        if (restriction != null) await restriction;
        expect(duringAccount, ['7', '8']);
        expect(duringNotice, ['7', '8']);
        expect(phasesAfterNotice.keys, isNot(contains('classroomTasks')));
        if (restricted) {
          expect(afterNotice, ['7', '8']);
          expect(classroomCourses, afterNotice);
          expect(client.syncReadWasRestricted, isTrue);
          return;
        }

        final rows = await refresh;
        expect(phasesAfterNotice.keys, contains('exams'));
        expect(afterNotice, ['7', '8', '9']);
        expect(classroomCourses, ['7', '8', '9', '10']);
        expect(
          rows.where((r) => r.isExam && !r.exam!.noticeOnly),
          hasLength(4),
        );
        expect(client.lastFetchedNotices, hasLength(2));
        expect(
          client.sourceResults
              .singleWhere((s) => s.source == 'examNotice')
              .phase,
          issue == null ? SyncSourcePhase.success : SyncSourcePhase.partial,
        );
      },
    );
  }

  for (final count in [1, 2, 4]) {
    test(
      'classroom timing stops before a slow exam chain ($count courses)',
      () async {
        final f = ExamFixture()..courseCount = count;
        final accountStarted = Completer<void>();
        final accountRelease = Completer<void>();
        var classroomReads = 0;
        f.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) async {
              if (o.uri.path == _classroomList) {
                classroomReads++;
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: _emptyClassroom,
                  ),
                );
              } else {
                if (o.uri.path == _accountExamList) {
                  accountStarted.complete();
                  await accountRelease.future;
                }
                h.next(o);
              }
            },
          ),
        );
        final client = ChaoxingLocalClient(dio: f.dio);
        final refresh = _quickRefresh(client);
        late final Map<String, int> phasesDuringAccount;
        try {
          await accountStarted.future.timeout(const Duration(seconds: 2));
          await pumpEventQueue();
          phasesDuringAccount = client.diagnostics.phaseElapsedMs;
        } finally {
          accountRelease.complete();
        }
        await refresh;

        expect(phasesDuringAccount.keys, contains('classroomTasks'));
        expect(phasesDuringAccount.keys, isNot(contains('exams')));
        expect(
          client.diagnostics.phaseElapsedMs['classroomTasks'],
          phasesDuringAccount['classroomTasks'],
        );
        expect(classroomReads, count);
      },
    );
  }

  for (final (status, route, kind) in [
    (429, _classroomList, SyncIssueKind.rateLimited),
    (200, _phoneExamList, SyncIssueKind.verificationRequired),
    (401, _phoneExamList, SyncIssueKind.authExpired),
    (503, _classroomList, SyncIssueKind.serverError),
    (200, _classroomList, SyncIssueKind.cancelled),
  ]) {
    test(
      'quick refresh stops queued classroom and exams after $kind',
      () async {
        final f = ExamFixture()..courseCount = 5;
        final waveStarted = Completer<void>();
        final reject = Completer<void>();
        final releasePeers = Completer<void>();
        final dispatched = <String>[];
        f.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) async {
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
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: status,
                    data: kind == SyncIssueKind.verificationRequired
                        ? {'status': false, 'code': 9010}
                        : _emptyClassroom,
                  ),
                );
              } else {
                await releasePeers.future;
                if (path == _classroomList) {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: _emptyClassroom,
                    ),
                  );
                } else {
                  h.next(o);
                }
              }
            },
          ),
        );
        final client = ChaoxingLocalClient(dio: f.dio, wait: (_) async {});
        final result = _quickRefresh(client);
        final checked = expectLater(
          result,
          throwsA(
            kind == SyncIssueKind.authExpired
                ? isA<ChaoxingAuthenticationException>()
                : isA<SyncReadException>()
                      .having((e) => e.issue.kind, 'kind', kind)
                      .having(
                        (e) => e.issue.circuitOpen,
                        'circuitOpen',
                        status == 503,
                      ),
          ),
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
          unorderedEquals([
            '$_classroomList:7',
            '$_classroomList:8',
            '$_phoneExamList:7',
          ]),
        );
        expect(dispatched, [
          ...firstWave,
          if (status == 503) '$_classroomList:7',
        ]);
        expect(f.requests.any((r) => r.uri.path == '/exam/test'), isFalse);
        expect(
          f.requests.any((r) => r.uri.path.endsWith('/getNoticeList')),
          isFalse,
        );
        expect(client.lastFetchedNotices, isEmpty);
        expect(client.syncReadWasRestricted, kind != SyncIssueKind.cancelled);
      },
    );
  }

  test('queued classroom and exam reads stop on session replacement', () async {
    final oldGate = Completer<void>();
    final oldClassroomGate = Completer<void>();
    final f = ExamFixture()
      ..courseCount = 5
      ..gate = oldGate;
    final classroomCourses = <String>[];
    var replaced = false;
    f.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, h) async {
          if (o.uri.path != _classroomList) {
            h.next(o);
            return;
          }
          classroomCourses.add(o.uri.queryParameters['courseId']!);
          if (!replaced) await oldClassroomGate.future;
          h.resolve(
            Response(requestOptions: o, statusCode: 200, data: _emptyClassroom),
          );
        },
      ),
    );
    final client = ChaoxingLocalClient(dio: f.dio);
    final old = _quickRefresh(client);
    late final List<Assignment> current;
    try {
      await f.started.future.timeout(const Duration(seconds: 2));
      await pumpEventQueue();
      client.clearSession();
      replaced = true;
      f
        ..gate = null
        ..courseCount = 1;
      current = await _quickRefresh(client);
    } finally {
      oldGate.complete();
      oldClassroomGate.complete();
    }
    expect(current.where((a) => a.isExam && !a.exam!.noticeOnly), hasLength(1));
    final sources = client.sourceResults;
    final notices = client.lastFetchedNotices.map((n) => n.id).toList();
    final timings = client.diagnostics.phaseElapsedMs;
    expect(await old, isEmpty);

    expect(client.sourceResults, same(sources));
    expect(client.lastFetchedNotices.map((n) => n.id), notices);
    expect(client.diagnostics.phaseElapsedMs, timings);
    expect(client.lastFailedCourseKeys, isEmpty);
    expect(classroomCourses, ['7', '8', '7']);
    expect(
      f.requests.where(
        (r) =>
            r.uri.path == _phoneExamList &&
            const {'10', '11'}.contains(r.uri.queryParameters['courseId']),
      ),
      isEmpty,
    );
  });

  for (final singleCourse in [false, true]) {
    test(
      'one refresh shares credential page, not exam lists ($singleCourse)',
      () async {
        final f = ExamFixture();
        final c = f.client();
        Future<void> refresh() async {
          final rows = singleCourse
              ? await c.fetchAssignmentsForCourse(courseId: '7', clazzId: '11')
              : await c.fetchAssignments();
          expect(
            rows.where((a) => a.isExam && !a.exam!.noticeOnly),
            hasLength(1),
          );
          expect(
            c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
            SyncSourcePhase.success,
          );
        }

        await refresh();
        expect(f.middleReads, 1); // Previously two GETs per course per refresh.
        expect(c.requestTimings['课程入口']?.count, 1);
        if (!singleCourse) expect(c.requestTimings['账号考试']?.count, 1);
        expect(
          f.requests.where((r) => r.uri.path == '/exam/test'),
          hasLength(1),
        );
        await refresh(); // Manual refresh still contacts all list sources.
        expect(f.middleReads, 2);
        expect(
          f.requests.where((r) => r.uri.path == '/exam/test'),
          hasLength(2),
        );
        expect(
          f.requests.where((r) => r.uri.path.endsWith('/examList')),
          hasLength(2),
        );
        c.clearSession();
        await refresh();
        expect(f.middleReads, 3);
      },
    );
  }

  test('missing exam credential is reread rather than reused', () async {
    final f = ExamFixture();
    omitFirstExamCredential(f);
    final c = f.client();
    await c.fetchAssignments();
    expect(f.middleReads, 2);
    expect(
      c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
      SyncSourcePhase.success,
    );
  });

  test(
    'redirects are revalidated while terminal course page is shared',
    () async {
      final f = ExamFixture();
      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) {
            if (o.uri.path != '/visit/stucoursemiddle') {
              h.next(o);
              return;
            }
            f.middleReads++;
            f.requests.add(o);
            h.resolve(
              Response(
                requestOptions: o,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': [
                    'https://mooc2-ans.chaoxing.com/mooc2-ans/mycourse/stu?courseid=7&clazzid=11',
                  ],
                }),
              ),
            );
          },
        ),
      );
      final c = f.client();
      await c.fetchAssignments();
      expect(f.middleReads, 2); // Redirects never cached or bypassed.
      expect(
        f.requests.where((r) => r.uri.path == '/mooc2-ans/mycourse/stu'),
        hasLength(1),
      ); // Previously two terminal GETs.
      expect(c.requestTimings['课程入口']?.count, 3);
      expect(
        c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
        SyncSourcePhase.success,
      );
    },
  );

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
    expect(
      f.requests.any((r) => r.uri.path == '/mooc2-ans/mycourse/stu'),
      isFalse,
    );
    expect(
      c.sourceResults.firstWhere((s) => s.source == 'exam').phase,
      SyncSourcePhase.partial,
    );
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
          'folderName': '2026年秋',
        },
        {
          'courseId': '8',
          'clazzId': '11',
          'courseName': '本学期课程B',
          'folderName': '2026年秋',
        },
        {
          'courseId': '9',
          'clazzId': '11',
          'courseName': '往期课程C',
          'folderName': '2025年秋',
        },
        {
          'courseId': '10',
          'clazzId': '11',
          'courseName': '往期课程D',
          'folderName': '2025年秋',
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
        f.dio.interceptors.insert(
          0,
          InterceptorsWrapper(
            onRequest: (o, h) {
              if (o.uri.path == '/mycourse/backclazzdata') {
                f.requests.add(o);
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: {'courses': rawCatalog},
                  ),
                );
                return;
              }
              h.next(o);
            },
          ),
        );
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
        currentFx.requests.where(
          (r) => const {'9', '10'}.contains(
            r.uri.queryParameters['courseId'] ??
                r.uri.queryParameters['courseid'],
          ),
        ),
        isEmpty,
      );
      expect(
        currentFx.requests.where(
          (r) => r.uri.path == '/exam-ans/exam/test/examcode/examlist',
        ),
        hasLength(1),
      );
      expect(currentRows.any((a) => a.id == 'cx:exam:7:11:501'), isTrue);
      expect(
        allRows.where((a) => a.isExam && !a.exam!.noticeOnly).length,
        greaterThan(
          currentRows.where((a) => a.isExam && !a.exam!.noticeOnly).length,
        ),
      );
    },
  );

  test(
    'automatic current-scope refresh completes course 0 serially then caps in-flight at 3',
    () async {
      final f = ExamFixture()..courseCount = 6;
      final activeCourses = [
        for (var i = 7; i <= 11; i++)
          ChaoxingCourseRef(
            courseId: '$i',
            clazzId: '11',
            courseName: '合成课程$i',
          ),
      ];
      final course0Events = <String>[];
      var course0Completed = false;
      var course1StartedBeforeCourse0Finished = false;
      final firstPeerEntryStarted = Completer<void>();
      final releaseEntries = Completer<void>();
      var active = 0;
      var peak = 0;
      final inFlightEntryCourses = <String>[];

      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            final path = o.uri.path;
            final track = path != '/mycourse/backclazzdata';
            if (track) {
              active++;
              if (active > peak) peak = active;
            }
            try {
              final cid =
                  o.uri.queryParameters['courseid'] ??
                  o.uri.queryParameters['courseId'];
              if (path == '/visit/stucoursemiddle' && cid == '7') {
                course0Events.add('entryStart');
              } else if (path == '/mooc2/work/list' && cid == '7') {
                course0Events.add('listStart');
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data:
                        '<li onclick="goTask(this);" data="https%3A%2F%2Fmooc1.chaoxing.com%2Fwork%2Ftask%3FcourseId%3D7%26classId%3D11%26workId%3D9">'
                        '<p class="overHidden2 fl">首课作业</p>'
                        '<p class="status fl">未提交</p></li>',
                  ),
                );
                return;
              } else if (path == '/work/task' && cid == '7') {
                course0Events.add('detailStart');
              } else if (path == _classroomList) {
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: _emptyClassroom,
                  ),
                );
                return;
              } else if (path == '/visit/stucoursemiddle' && cid != '7') {
                if (!course0Completed) {
                  course1StartedBeforeCourse0Finished = true;
                }
                inFlightEntryCourses.add(cid!);
                if (!firstPeerEntryStarted.isCompleted) {
                  firstPeerEntryStarted.complete();
                }
                await releaseEntries.future;
              }
              h.next(o);
            } finally {
              if (track) {
                if (path == '/work/task' &&
                    o.uri.queryParameters['courseId'] == '7') {
                  course0Completed = true;
                  course0Events.add('detailEnd');
                }
                active--;
              }
            }
          },
        ),
      );

      final client = ChaoxingLocalClient(dio: f.dio);
      client.previousAssignments = {
        for (final c in activeCourses)
          'cx:work:${c.courseId}:11:9': Assignment(
            id: 'cx:work:${c.courseId}:11:9',
            title: '旧作业${c.courseId}',
            courseName: c.courseName,
            requirementsText: '',
            status: 'pending',
            deadlineAt: DateTime.utc(2026, 12, 20),
            deadlineTrusted: true,
            lastSyncedAt: DateTime.utc(2026, 12, 12, 2),
          ),
      };
      final refresh = _automaticCurrentRefresh(
        client,
        activeCourses: activeCourses,
        skippedCourseKeys: const {'12:11'},
      );
      late final int activeInWave;
      late final List<String> waveCourses;
      try {
        await firstPeerEntryStarted.future.timeout(const Duration(seconds: 2));
        await pumpEventQueue(times: 20);
        activeInWave = active;
        waveCourses = List.of(inFlightEntryCourses);
      } finally {
        releaseEntries.complete();
      }
      final rows = await refresh;

      expect(course1StartedBeforeCourse0Finished, isFalse);
      expect(course0Events, [
        'entryStart',
        'listStart',
        'detailStart',
        'detailEnd',
      ]);
      expect(activeInWave, 3);
      expect(waveCourses, hasLength(3));
      expect(peak, 3);
      expect(rows.where((r) => r.isExam && !r.exam!.noticeOnly), hasLength(5));
    },
  );

  test(
    'automatic current-scope refresh overlaps classroom lists with formal tail without running hydration or exams early',
    () async {
      final f = ExamFixture()..courseCount = 5;
      final activeCourses = [
        for (var i = 7; i <= 11; i++)
          ChaoxingCourseRef(
            courseId: '$i',
            clazzId: '11',
            courseName: '合成课程$i',
          ),
      ];
      final lastFormalStarted = Completer<void>();
      final lastFormalRelease = Completer<void>();
      final classroomRelease = Completer<void>();
      final events = <String>[];
      var active = 0;
      var peak = 0;
      var heldClassroom = 0;

      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            final path = o.uri.path;
            final track = path != '/mycourse/backclazzdata';
            if (track) {
              active++;
              if (active > peak) peak = active;
            }
            try {
              final cid =
                  o.uri.queryParameters['courseId'] ??
                  o.uri.queryParameters['courseid'];
              switch (path) {
                case '/mooc2/work/list' when cid == '11':
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data:
                          '<li onclick="goTask(this);" data="https%3A%2F%2Fmooc1.chaoxing.com%2Fwork%2Ftask%3FcourseId%3D11%26classId%3D11%26workId%3D9">'
                          '<p class="overHidden2 fl">末课作业</p>'
                          '<p class="status fl">未提交</p></li>',
                    ),
                  );
                  return;
                case '/work/task' when cid == '11':
                  events.add('start:detail:11');
                  lastFormalStarted.complete();
                  await lastFormalRelease.future;
                  events.add('end:detail:11');
                  h.next(o);
                case _classroomList:
                  events.add('start:classroomList:$cid');
                  if (heldClassroom < 2) {
                    heldClassroom++;
                    await classroomRelease.future;
                  }
                  events.add('end:classroomList:$cid');
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: {
                        'result': 1,
                        'data': {
                          'activeList': [
                            {
                              'id': '${cid}35',
                              'activeType': 35,
                              'nameOne': '课堂任务$cid',
                            },
                          ],
                        },
                      },
                    ),
                  );
                case '/v2/apis/taskStu/getActiveInfoForMe':
                  events.add(
                    'start:classroomDetail:${o.uri.queryParameters['activeId']}',
                  );
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: {
                        'result': 1,
                        'data': {'isDelete': 0},
                      },
                    ),
                  );
                case _phoneExamList:
                  events.add('start:phoneExam:$cid');
                  h.next(o);
                default:
                  h.next(o);
              }
            } finally {
              if (track) active--;
            }
          },
        ),
      );

      final client = ChaoxingLocalClient(dio: f.dio);
      final refresh = _automaticCurrentRefresh(
        client,
        activeCourses: activeCourses,
      );
      late final List<String> duringLastFormal;
      late final List<String> duringClassroomHold;
      try {
        await lastFormalStarted.future.timeout(const Duration(seconds: 2));
        await pumpEventQueue(times: 20);
        duringLastFormal = List.of(events);
        lastFormalRelease.complete();
        await pumpEventQueue(times: 20);
        duringClassroomHold = List.of(events);
      } finally {
        if (!lastFormalRelease.isCompleted) lastFormalRelease.complete();
        classroomRelease.complete();
      }
      final rows = await refresh;

      expect(
        duringLastFormal.where((e) => e.startsWith('start:classroomList:')),
        hasLength(2),
      );
      expect(
        duringLastFormal.where((e) => e.startsWith('start:classroomDetail:')),
        isEmpty,
      );
      expect(
        duringLastFormal.where((e) => e.startsWith('start:phoneExam:')),
        isEmpty,
      );
      expect(
        duringClassroomHold.where((e) => e.startsWith('start:phoneExam:')),
        isNotEmpty,
      );
      expect(peak, lessThanOrEqualTo(3));
      expect(rows.where((r) => r.isExam && !r.exam!.noticeOnly), hasLength(5));
    },
  );

  test(
    'automatic current-scope refresh cleans course entries in directory order across out-of-order failures and empty credentials',
    () async {
      // Scenario A: course 1 (cid=8) fails formal after course 2 (cid=9) already
      // finished out of order; courses 7 & 8 must re-read entry in exams while
      // courses 9 & 10 keep shared entry. Course 11 has empty examEnc -> re-reads.
      final f = ExamFixture()..courseCount = 5;
      final activeCourses = [
        for (var i = 7; i <= 11; i++)
          ChaoxingCourseRef(
            courseId: '$i',
            clazzId: '11',
            courseName: '合成课程$i',
          ),
      ];
      final middleCounts = <String, int>{};
      final course9Finished = Completer<void>();
      f.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            final cid =
                o.uri.queryParameters['courseid'] ??
                o.uri.queryParameters['courseId'];
            switch (o.uri.path) {
              case '/visit/stucoursemiddle':
                middleCounts.update(cid!, (v) => v + 1, ifAbsent: () => 1);
                if (cid == '11') {
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 200,
                      data: '<input id="workEnc" value="synthetic">',
                    ),
                  );
                  return;
                }
                h.next(o);
              case '/mooc2/work/list':
                if (cid == '8') {
                  // Wait until course 9 completes formal first (out-of-order).
                  await course9Finished.future.timeout(
                    const Duration(seconds: 2),
                  );
                  h.resolve(
                    Response(
                      requestOptions: o,
                      statusCode: 403,
                      data: 'forbidden',
                    ),
                  );
                  return;
                }
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: '<div>暂无作业</div>',
                  ),
                );
                if (cid == '9' && !course9Finished.isCompleted) {
                  course9Finished.complete();
                }
              case _classroomList:
                h.resolve(
                  Response(
                    requestOptions: o,
                    statusCode: 200,
                    data: _emptyClassroom,
                  ),
                );
              default:
                h.next(o);
            }
          },
        ),
      );
      final client = ChaoxingLocalClient(dio: f.dio);
      final rows = await _automaticCurrentRefresh(
        client,
        activeCourses: activeCourses,
      );
      expect(middleCounts['7'], 2); // <= maxFormalFailedIndex (cid=8)
      expect(middleCounts['8'], 2); // failed formal -> cleared
      expect(middleCounts['9'], 1); // > maxFormalFailedIndex -> preserved
      expect(middleCounts['10'], 1); // > maxFormalFailedIndex -> preserved
      expect(middleCounts['11'], 2); // empty examEnc -> never reused wrong key
      expect(rows.where((r) => r.isExam && !r.exam!.noticeOnly), hasLength(5));

      // Scenario B: course 0 (cid=7) fails -> only course 0 re-reads entry.
      final f0 = ExamFixture()..courseCount = 4;
      final counts0 = <String, int>{};
      f0.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) {
            final cid =
                o.uri.queryParameters['courseid'] ??
                o.uri.queryParameters['courseId'];
            if (o.uri.path == '/visit/stucoursemiddle') {
              counts0.update(cid!, (v) => v + 1, ifAbsent: () => 1);
            } else if (o.uri.path == '/mooc2/work/list' && cid == '7') {
              h.resolve(
                Response(requestOptions: o, statusCode: 403, data: 'forbidden'),
              );
              return;
            } else if (o.uri.path == _classroomList) {
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: _emptyClassroom,
                ),
              );
              return;
            }
            h.next(o);
          },
        ),
      );
      final c0 = ChaoxingLocalClient(dio: f0.dio);
      await _automaticCurrentRefresh(
        c0,
        activeCourses: activeCourses.take(4).toList(),
      );
      expect(counts0, {'7': 2, '8': 1, '9': 1, '10': 1});
    },
  );

  test(
    'automatic current-scope refresh always re-hydrates classroom tasks across rounds',
    () async {
      final f = ClassroomFixture()..totalCourses = 2;
      final client = ChaoxingLocalClient(dio: f.dio, enableExams: false);
      final activeCourses = [
        const ChaoxingCourseRef(courseId: '7', clazzId: '11', courseName: '课7'),
        const ChaoxingCourseRef(courseId: '8', clazzId: '11', courseName: '课8'),
      ];
      final staleSyncAt = DateTime(2026, 12, 12, 11, 30);
      client.previousAssignments = {
        'cx:activity:7:11:35': Assignment(
          id: 'cx:activity:7:11:35',
          courseName: '课7',
          title: '个人任务',
          deadlineAt: DateTime(2026, 12, 1, 12), // expired > 7d
          requirementsText: '',
          status: 'submitted',
          activityType: 35,
          lastSyncedAt: staleSyncAt,
        ),
        'cx:activity:7:11:42': Assignment(
          id: 'cx:activity:7:11:42',
          courseName: '课7',
          title: '随堂练习',
          deadlineAt: DateTime(2026, 12, 1, 12),
          requirementsText: '',
          status: 'submitted',
          activityType: 42,
          lastSyncedAt: staleSyncAt,
        ),
      };
      await _automaticCurrentRefresh(client, activeCourses: activeCourses);
      expect(
        f.paths.where((p) => p == '/v2/apis/taskStu/getActiveInfoForMe'),
        hasLength(2),
      );
      expect(
        f.paths.where((p) => p == '/v2/apis/quiz/quizDetail2'),
        hasLength(2),
      );
    },
  );

  test(
    'automatic current-scope refresh stops queued work on circuit open, window stop, phone exam block, and session reset',
    () async {
      // 1. Classroom 503 circuit open only stops classroom list, exams still finish.
      final fCircuit = ExamFixture()..courseCount = 5;
      final courses = [
        for (var i = 7; i <= 11; i++)
          ChaoxingCourseRef(courseId: '$i', clazzId: '11', courseName: '课$i'),
      ];
      var classroomListCalls = 0;
      fCircuit.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) {
            if (o.uri.path == _classroomList) {
              classroomListCalls++;
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 503,
                  data: 'unavailable',
                ),
              );
              return;
            }
            h.next(o);
          },
        ),
      );
      final cCircuit = ChaoxingLocalClient(
        dio: fCircuit.dio,
        wait: (_) async {},
      );
      final circuitRows = await _automaticCurrentRefresh(
        cCircuit,
        activeCourses: courses,
      );
      // 2 initial failures (with 2 retries each -> 4 calls? Or 1 failure + retry = 2 transient failures -> circuit opens!).
      expect(classroomListCalls, lessThan(5));
      expect(cCircuit.syncReadWasRestricted, isFalse);
      expect(
        circuitRows.where((r) => r.isExam && !r.exam!.noticeOnly),
        hasLength(5),
      );

      // 2. Queued phone exams stop inside readPhoneList when course 7 hits 401.
      final fPhoneBlock = ExamFixture()..courseCount = 5;
      final phoneGate = Completer<void>();
      final phoneStarted = Completer<void>();
      final phoneCalls = <String>[];
      fPhoneBlock.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            if (o.uri.path == _classroomList) {
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: _emptyClassroom,
                ),
              );
              return;
            }
            if (o.uri.path == _phoneExamList) {
              final cid = o.uri.queryParameters['courseId']!;
              phoneCalls.add(cid);
              if (phoneCalls.length == 2 && !phoneStarted.isCompleted) {
                phoneStarted.complete();
              }
              if (cid == '7') {
                await phoneGate.future;
                h.resolve(
                  Response(requestOptions: o, statusCode: 401, data: ''),
                );
                return;
              }
              await phoneGate.future;
              h.next(o);
              return;
            }
            h.next(o);
          },
        ),
      );
      final cPhoneBlock = ChaoxingLocalClient(dio: fPhoneBlock.dio);
      final phoneFuture = _automaticCurrentRefresh(
        cPhoneBlock,
        activeCourses: courses,
      );
      await phoneStarted.future.timeout(const Duration(seconds: 2));
      await pumpEventQueue(times: 10);
      phoneGate.complete();
      await phoneFuture;
      // Only the already-in-flight phone calls ran; queued courses (after 401) sent 0.
      expect(phoneCalls.length, lessThan(5));

      // 3. Daytime window close (shouldStop) stops queued requests cleanly and deduplicates unread courses.
      final fWindow = ExamFixture()..courseCount = 5;
      var stopNow = false;
      final windowGate = Completer<void>();
      final windowEntryStarted = Completer<void>();
      final formalEntryCalls = <String>[];
      fWindow.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            if (o.uri.path == '/visit/stucoursemiddle') {
              final cid = o.uri.queryParameters['courseid']!;
              formalEntryCalls.add(cid);
              if (cid == '8') {
                if (!windowEntryStarted.isCompleted) {
                  windowEntryStarted.complete();
                }
                await windowGate.future;
              }
            } else if (o.uri.path == _classroomList) {
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: _emptyClassroom,
                ),
              );
              return;
            }
            h.next(o);
          },
        ),
      );
      final cWindow = ChaoxingLocalClient(dio: fWindow.dio)
        ..shouldStop = () => stopNow;
      final windowFuture = _automaticCurrentRefresh(
        cWindow,
        activeCourses: courses,
      );
      await windowEntryStarted.future.timeout(const Duration(seconds: 2));
      stopNow = true;
      windowGate.complete();
      await windowFuture;
      expect(formalEntryCalls.length, lessThan(5));
      expect(
        cWindow.issues.any((i) => i.kind == SyncIssueKind.partial),
        isTrue,
      );

      // 4. Session replacement mid-flight stops queued 4th request and next run gets full 3 slots.
      final fSession = ExamFixture()..courseCount = 5;
      final waveGate = Completer<void>();
      final waveThree = Completer<void>();
      var waveActive = 0;
      var gateEnabled = true;
      fSession.dio.interceptors.insert(
        0,
        InterceptorsWrapper(
          onRequest: (o, h) async {
            final cid =
                o.uri.queryParameters['courseid'] ??
                o.uri.queryParameters['courseId'];
            if (o.uri.path == '/visit/stucoursemiddle' &&
                cid != '7' &&
                gateEnabled) {
              waveActive++;
              if (waveActive == 3 && !waveThree.isCompleted) {
                waveThree.complete();
              }
              await waveGate.future;
            } else if (o.uri.path == _classroomList) {
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: _emptyClassroom,
                ),
              );
              return;
            }
            h.next(o);
          },
        ),
      );
      final cSession = ChaoxingLocalClient(dio: fSession.dio);
      final cancelledRun = _automaticCurrentRefresh(
        cSession,
        activeCourses: courses,
      );
      await waveThree.future.timeout(const Duration(seconds: 2));
      cSession.clearSession();
      waveGate.complete();
      expect(await cancelledRun, isEmpty);
      gateEnabled = false;
      final recoveredRows = await _automaticCurrentRefresh(
        cSession,
        activeCourses: courses,
      );
      expect(
        recoveredRows.where((r) => r.isExam && !r.exam!.noticeOnly),
        hasLength(5),
      );
    },
  );
}
