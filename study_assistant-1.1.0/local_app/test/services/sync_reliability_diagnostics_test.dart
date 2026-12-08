// Formal-source fixtures intentionally isolate the existing formal request flow.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/platform/generated/permissions_and_links.g.dart';
import 'package:study_assistant_mobile/src/services/external_link_service.dart';
import 'package:journal_core/journal_core.dart';

import '../support/pigeon_test_helper.dart';

const _deadlineBody = '作答时间：2026-12-30 09:00 至 2027-01-02 12:00';
const _allowedCategories = {'课程列表', '课程入口', '课程导航', '作业列表', '作业详情', '其他'};

class _Reply {
  const _Reply(this.status, this.data, {this.headers = const {}});

  final int status;
  final dynamic data;
  final Map<String, List<String>> headers;
}

Response<dynamic> _response(RequestOptions request, _Reply reply) =>
    Response<dynamic>(
      requestOptions: request,
      statusCode: reply.status,
      data: reply.data,
      headers: Headers.fromMap(reply.headers),
    );

Dio _dioFor(
  FutureOr<_Reply> Function(RequestOptions request) handler,
  List<RequestOptions> log,
) {
  final dio = Dio(BaseOptions(validateStatus: (_) => true));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, h) async {
        log.add(request);
        try {
          h.resolve(_response(request, await handler(request)));
        } on DioException catch (error) {
          h.reject(error);
        }
      },
    ),
  );
  return dio;
}

Map<String, dynamic> _course(
  String id, {
  String clazzId = '2',
  String name = '课',
}) => {'courseId': id, 'clazzId': clazzId, 'courseName': name};

_Reply _courseList(List<Map<String, dynamic>> courses) =>
    _Reply(200, {'courses': courses});

_Reply _v3Middle() =>
    const _Reply(200, '<script src="/mooc2-ans-vue/js/fanyav3.js"></script>');

_Reply _v3Navigation() =>
    const _Reply(200, {'status': true, 'navigationList': []});

_Reply _workPage(int total, List<Map<String, dynamic>> rows) =>
    _Reply(200, {'status': true, 'total': total, 'data': rows});

Map<String, dynamic> _workRow(
  int id, {
  String courseId = '1',
  String clazzId = '2',
  int? endTime,
}) => {
  'title': '题$id',
  'stuStatus': 0,
  'endTime': endTime ?? 0,
  'taskUrl':
      'https://mooc1.chaoxing.com/work/task?workId=$id&courseId=$courseId&classId=$clazzId',
};

Dio _v3Dio(
  List<List<Map<String, dynamic>>> pages,
  int total,
  List<RequestOptions> log,
) => _dioFor((request) async {
  switch (request.uri.path) {
    case '/mycourse/backclazzdata':
      return _courseList([_course('1')]);
    case '/visit/stucoursemiddle':
      return _v3Middle();
    case '/mooc2-ans/coursemanagev3/stu-base-info':
      return _v3Navigation();
    case '/mooc-ans/work/api/task':
      final page = int.parse(request.uri.queryParameters['pageNum']!);
      final rows = page <= pages.length
          ? pages[page - 1]
          : const <Map<String, dynamic>>[];
      return _workPage(total, rows);
    default:
      throw StateError('unexpected endpoint ${request.uri.path}');
  }
}, log);

DioException _timeout(RequestOptions request) => DioException(
  requestOptions: request,
  type: DioExceptionType.connectionTimeout,
);

void main() {
  test(
    'quick refresh shares the first Vue probe and uses a recent account hint',
    () async {
      final now = DateTime.utc(2026, 12, 4);
      final requests = <RequestOptions>[];
      var signedFallback = false;
      final dio = _dioFor((request) {
        final params = request.uri.queryParameters;
        final course = params['courseId'] ?? params['courseid'];
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1'), _course('2'), _course('3')]);
          case '/visit/stucoursemiddle':
            return signedFallback && course == '2'
                ? const _Reply(200, '<input id="workEnc" value="fixture">')
                : _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return signedFallback && course == '2'
                ? const _Reply(200, {'status': true, 'data': 'changed schema'})
                : _workPage(0, []);
          case '/mooc2/work/list':
            return const _Reply(200, '<div class="noData">暂无作业</div>');
        }
        throw StateError('Unexpected route ${request.uri.path}');
      }, requests);
      ChaoxingLocalClient client() => ChaoxingLocalClient(
        dio: dio,
        clock: () => now,
        enableExams: false,
        enableClassroomTasks: false,
      );
      Future<void> quick(
        ChaoxingLocalClient client,
        SyncWatermarkState watermarks, {
        bool force = false,
      }) async {
        await client.fetchAssignmentsForSync(
          automatic: false,
          forceDetailRevalidation: force,
          quickManual: true,
          collectCourseNotices: false,
          enableTaskEngineProbe: false,
          preferIncrementalDetails: true,
          watermarks: watermarks,
        );
      }

      Iterable<RequestOptions> byPath(String path) =>
          requests.where((request) => request.uri.path == path);
      final first = client();
      await quick(first, const SyncWatermarkState.empty());
      expect(byPath('/visit/stucoursemiddle'), hasLength(1));
      expect(byPath('/mooc2-ans/coursemanagev3/stu-base-info'), hasLength(1));
      expect(byPath('/mooc-ans/work/api/task'), hasLength(3));
      final hint = SyncWatermarkState.decode(
        first.syncWatermarkUpdates.encode(),
      );
      expect(hint.v3FormalConfirmedAtUtc, now);

      requests.clear();
      await quick(client(), hint);
      expect(byPath('/mycourse/backclazzdata'), hasLength(1));
      expect(byPath('/visit/stucoursemiddle'), isEmpty);
      expect(byPath('/mooc-ans/work/api/task'), hasLength(3));

      requests.clear();
      signedFallback = true;
      final changed = client();
      await quick(changed, hint);
      expect(
        byPath('/visit/stucoursemiddle').single.uri.queryParameters['courseid'],
        '2',
      );
      expect(byPath('/mooc2/work/list'), hasLength(1));
      expect(changed.syncWatermarkUpdates.v3FormalHintUpdated, isTrue);
      expect(changed.syncWatermarkUpdates.v3FormalConfirmedAtUtc, isNull);

      requests.clear();
      signedFallback = false;
      await quick(first, hint, force: true);
      expect(byPath('/mycourse/backclazzdata'), hasLength(1));
      expect(byPath('/visit/stucoursemiddle'), hasLength(3));
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'course list diagnostics preserve response shape and omit private data',
    () async {
      const privateKey = 'syntheticCourseABC';
      const privateValue = '合成私密课程 984321345';
      const privateUrl = 'https://example.invalid/private-account';
      final replies = [
        const _Reply(
          200,
          {
            privateKey: privateValue,
            'channelList': [
              false,
              {'classId': '984321345', 'name': privateValue},
              {'courseId': '984321345', 'classId': '9876543'},
            ],
            'message': privateValue,
          },
          headers: {
            'content-type': ['application/json; boundary=private-boundary'],
            'set-cookie': ['private-cookie=private-value'],
          },
        ),
        const _Reply(
          302,
          '<html>$privateValue</html>',
          headers: {
            'content-type': ['text/html; charset=utf-8'],
            'location': [privateUrl],
          },
        ),
      ];
      final client = ChaoxingLocalClient(
        dio: _dioFor((_) => replies.removeAt(0), []),
        enableExams: false,
        enableClassroomTasks: false,
      );

      Future<Map<String, dynamic>> export(int status) async {
        final future = client.fetchAssignments();
        final matcher = isA<SyncReadException>().having(
          (e) => e.issue.httpStatus,
          'HTTP status',
          status,
        );
        await expectLater(future, throwsA(matcher));
        final report = SyncReport.fromJson(
          SyncReport(
            phase: SyncPhase.failed,
            courseListShape: client.courseListShape,
          ).toJson(),
        );
        final json = ChaoxingSyncDiagnosticsExporter.exportJson(
          appVersion: 'test',
          report: report,
          phaseElapsedMs: const {},
          requestTimings: client.requestTimings,
        );
        for (final secret in [
          privateKey,
          privateValue,
          '984321345',
          privateUrl,
          'private-cookie',
          'private-boundary',
        ]) {
          expect(json, isNot(contains(secret)));
        }
        return (jsonDecode(json) as Map)['courseListShape']
            as Map<String, dynamic>;
      }

      expect(await export(200), {
        'httpStatus': 200,
        'contentType': 'application/json',
        'isRedirect': false,
        'payloadType': 'map',
        'topLevelKeys': ['channelList', 'message'],
        'rawListLength': 3,
        'parsedCount': 0,
        'rejectedCount': 3,
        'rejectReasons': {
          'invalidRow': 1,
          'missingCourseId': 1,
          'missingCourseName': 1,
        },
      });
      expect(await export(302), {
        'httpStatus': 302,
        'contentType': 'text/html',
        'isRedirect': true,
        'payloadType': 'html',
        'topLevelKeys': [],
        'rawListLength': null,
        'parsedCount': 0,
        'rejectedCount': 0,
        'rejectReasons': {},
      });
    },
  );

  for (final useV3 in [false, true]) {
    test(
      'work detail reuse obeys TTL, raw list changes and force refresh (V3=$useV3)',
      () async {
        var now = DateTime.utc(2026, 11, 29, 2);
        var detailReads = 0;
        var statusChanged = false;
        Object rawEnd = 0;
        var signedCutoff = '2027-01-02 12:00';
        var deadline = _deadlineBody;
        final client = ChaoxingLocalClient(
          dio: _dioFor((request) {
            switch (request.uri.path) {
              case '/mycourse/backclazzdata':
                return _courseList([_course('1')]);
              case '/visit/stucoursemiddle':
                return useV3
                    ? _v3Middle()
                    : const _Reply(200, '<input id="workEnc" value="signed">');
              case '/mooc2-ans/coursemanagev3/stu-base-info':
                return _v3Navigation();
              case '/mooc-ans/work/api/task':
                return _workPage(1, [
                  {
                    ..._workRow(9),
                    'endTime': rawEnd,
                    'stuStatus': statusChanged ? 5 : 0,
                  },
                ]);
              case '/mooc2/work/list':
                return _Reply(
                  200,
                  '<li onclick="goTask(this);" data="/work/task?workId=9">'
                  '<p class="overHidden2 fl">作业</p>'
                  '<p class="status fl">${statusChanged ? '已提交' : '未提交'}</p>'
                  '<p>截止时间：$signedCutoff</p></li>',
                );
              case '/work/task':
                detailReads++;
                return _Reply(200, deadline);
              default:
                throw StateError('unexpected endpoint ${request.uri.path}');
            }
          }, []),
          enableClassroomTasks: false,
          enableExams: false,
          clock: () => now,
        );
        var watermarks = const SyncWatermarkState.empty();
        Future<Assignment> sync({bool incremental = true}) async {
          final rows = await client.fetchAssignmentsWithOptions(
            preferIncrementalDetails: incremental,
            watermarks: watermarks,
          );
          watermarks = SyncWatermarkState.decode(
            client.syncWatermarkUpdates.encode(),
          );
          client.previousAssignments = {for (final row in rows) row.id: row};
          return rows.single;
        }

        final baseline = await sync(incremental: false);
        final baselineAt = now;
        expect(detailReads, 1);
        expect(baseline.deadlineTrusted, isTrue);
        deadline = '截止时间：2027-01-04 11:30';

        now = baselineAt.add(const Duration(hours: 5, minutes: 59));
        expect((await sync()).deadlineAt, baseline.deadlineAt);
        expect(client.reusedWorkDetails, 1);
        expect(detailReads, 1);
        expect(watermarks.courses['1:2']?.lastSyncedAtUtc, baselineAt);

        now = baselineAt.add(const Duration(hours: 6));
        final rechecked = await sync();
        expect(rechecked.deadlineAt!.toUtc(), DateTime.utc(2027, 1, 4, 3, 30));
        expect(client.reusedWorkDetails, 0);
        expect(detailReads, 2);

        statusChanged = true;
        expect((await sync()).status, isNot(baseline.status));
        expect(detailReads, 3);
        rawEnd = 'not set';
        signedCutoff = '2027-01-04 11:30';
        await sync();
        expect(detailReads, 4);

        final priorReads = detailReads;
        await sync(incremental: false);
        expect(detailReads, priorReads + 1);
        expect(client.reusedWorkDetails, 0);
      },
    );

    test(
      '304 needs same resource and an intact cached work list (V3=$useV3)',
      () async {
        const modified = 'Sun, 29 Nov 2026 02:00:00 GMT';
        var allow304 = false;
        var unexpected304 = false;
        var sawValidators = false;
        var detailReads = 0;
        var version = 'signed';
        final client = ChaoxingLocalClient(
          dio: _dioFor((request) {
            switch (request.uri.path) {
              case '/mycourse/backclazzdata':
                return _courseList([_course('1')]);
              case '/visit/stucoursemiddle':
                return useV3
                    ? _v3Middle()
                    : _Reply(200, '<input id="workEnc" value="$version">');
              case '/mooc2-ans/coursemanagev3/stu-base-info':
                return _v3Navigation();
              case '/mooc-ans/work/api/task':
              case '/mooc2/work/list':
                sawValidators = request.headers['If-None-Match'] == '"list-v1"';
                if (sawValidators) {
                  expect(request.headers['If-Modified-Since'], modified);
                }
                if (unexpected304 || (allow304 && sawValidators)) {
                  return const _Reply(304, '');
                }
                final body = useV3
                    ? _workPage(1, [_workRow(9)]).data
                    : '<li onclick="goTask(this);" data="/work/task?workId=9">'
                          '<p class="overHidden2 fl">作业</p><p class="status fl">未提交</p></li>';
                return _Reply(
                  200,
                  body,
                  headers: const {
                    'etag': ['"list-v1"'],
                    'last-modified': [modified],
                  },
                );
              case '/work/task':
                detailReads++;
                return const _Reply(200, _deadlineBody);
              default:
                throw StateError('unexpected endpoint ${request.uri.path}');
            }
          }, []),
          enableClassroomTasks: false,
          enableExams: false,
          clock: () => DateTime.utc(2026, 11, 29, 3),
        );
        final baseline = (await client.fetchAssignmentsWithOptions()).single;
        final watermarks = SyncWatermarkState.decode(
          client.syncWatermarkUpdates.encode(),
        );
        client.previousAssignments = {baseline.id: baseline};
        allow304 = true;
        final reused = await client.fetchAssignmentsWithOptions(
          preferIncrementalDetails: true,
          watermarks: watermarks,
        );
        expect(sawValidators, isTrue);
        expect(reused.single.id, baseline.id);
        expect(reused.single.deadlineAt, baseline.deadlineAt);
        expect(client.reusedWorkLists, 1);
        expect(client.reusedWorkDetails, 1);
        expect(detailReads, 1);

        if (!useV3) {
          version = 'different';
          await client.fetchAssignmentsWithOptions(
            preferIncrementalDetails: true,
            watermarks: watermarks,
          );
          expect(sawValidators, isFalse);
          expect(client.reusedWorkLists, 0);
        }

        client.previousAssignments = {};
        await client.fetchAssignmentsWithOptions(
          preferIncrementalDetails: true,
          watermarks: watermarks,
        );
        expect(sawValidators, isFalse);
        expect(client.reusedWorkLists, 0);
        expect(detailReads, 2);

        client.previousAssignments = {baseline.id: baseline};
        await client.fetchAssignmentsWithOptions(watermarks: watermarks);
        expect(sawValidators, isFalse);
        expect(client.reusedWorkLists, 0);
        expect(detailReads, 3);

        unexpected304 = true;
        await expectLater(
          client.fetchAssignmentsWithOptions(watermarks: watermarks),
          throwsA(
            isA<SyncReadException>().having(
              (e) => e.issue.httpStatus,
              'HTTP status',
              304,
            ),
          ),
        );
        expect(client.syncWatermarkUpdates.courses, isEmpty);
      },
    );
  }

  for (final blockedStage in ['workList', 'detail', 'classroom']) {
    test(
      'verification in $blockedStage stops later sources and keeps the first probe',
      () async {
        const courseId = '987654321';
        const clazzId = '112233';
        const title = '秘密课程名称';
        final requests = <RequestOptions>[];
        const challenge = _Reply(200, '<html><p>请完成安全验证</p></html>');
        final dio = _dioFor((request) {
          switch (request.uri.path) {
            case '/mycourse/backclazzdata':
              return _courseList([
                _course(courseId, clazzId: clazzId, name: title),
              ]);
            case '/visit/stucoursemiddle':
              return _v3Middle();
            case '/mooc2-ans/coursemanagev3/stu-base-info':
              return _v3Navigation();
            case '/mooc-ans/work/api/task':
              if (blockedStage == 'workList') return challenge;
              if (blockedStage == 'detail') {
                return _workPage(1, [
                  _workRow(33, courseId: courseId, clazzId: clazzId),
                ]);
              }
              return _workPage(0, []);
            case '/work/task':
            case '/v2/apis/active/student/activelist':
              return challenge;
            default:
              return challenge;
          }
        }, requests);
        final client = ChaoxingLocalClient(
          dio: dio,
          wait: (_) async {},
          sessionVerifier: ExternalLinkService.verifySession,
        );
        final sync = client.fetchAssignmentsWithOptions(
          collectCourseNotices: true,
          enableTaskEngineProbe: true,
        );
        if (blockedStage == 'workList') {
          await expectLater(sync, throwsA(isA<SyncReadException>()));
        } else {
          final rows = await sync;
          expect(rows, hasLength(blockedStage == 'detail' ? 1 : 0));
        }
        expect(
          requests.where(
            (r) =>
                r.uri.path.contains('/exam') ||
                r.uri.path.contains('/notice') ||
                r.uri.path.endsWith('/getData'),
          ),
          isEmpty,
        );
        if (blockedStage != 'classroom') {
          expect(
            requests.where((r) => r.uri.path.endsWith('/activelist')),
            isEmpty,
          );
        }
        final paused = client.sourceResults.where(
          (s) => s.reasonCodes.contains('verificationPaused'),
        );
        expect(
          paused.map((s) => s.source),
          containsAll([
            'exam',
            'examAccount',
            'examNotice',
            'courseNotice',
            'taskEnginePlan',
            if (blockedStage != 'classroom') 'classroomActivity:35',
          ]),
        );
        expect(
          paused
              .where((s) => s.source != 'courseWork')
              .every((s) => s.phase == SyncSourcePhase.failed),
          isTrue,
        );
        if (blockedStage == 'detail') {
          expect(
            paused.singleWhere((s) => s.source == 'courseWork').phase,
            SyncSourcePhase.partial,
          );
        }

        PigeonMockRegistry.mockExternalLinks((method, args) {
          expect(method, 'verifySession');
          final probe = Uri.parse(args[0]! as String);
          expect(probe.path, '/visit/stucoursemiddle');
          expect(probe.queryParameters['courseid'], courseId);
          return null;
        });
        addTearDown(() => PigeonMockRegistry.mockExternalLinks(null));
        expect(await client.verifyInBrowser(), isFalse);
        final evidence = client.evidenceProbes.toJson();
        expect(evidence['catalog'], containsPair('container', 'courses'));
        expect(evidence['catalog'], containsPair('rows', 1));
        expect(evidence['verify9010'], containsPair('stage', blockedStage));
        expect(evidence['verify9010'], containsPair('signal', 'htmlText'));
        expect(evidence['verify9010'], containsPair('browser', 'cancel'));

        final encoded = ChaoxingSyncDiagnosticsExporter.exportJson(
          appVersion: 'fixture',
          report: SyncReport(
            issues: [
              ...client.issues,
              for (final delay in [1, 3])
                SyncIssue(
                  SyncIssueKind.rateLimited,
                  'secret URL',
                  stage: 'exam',
                  courseKey: '$courseId:$clazzId',
                  retryAfter: 'raw header',
                  retryAfterSeconds: delay,
                  circuitOpen: delay == 3,
                ),
            ],
          ),
          phaseElapsedMs: client.diagnostics.phaseElapsedMs,
          requestTimings: client.requestTimings,
          probes: client.evidenceProbes,
        );
        final decoded = jsonDecode(encoded) as Map;
        expect(decoded['verificationRequiredStage'], blockedStage);
        final groups = (decoded['issueGroups'] as List<Object?>)
            .cast<Map<Object?, Object?>>();
        final exam = groups.singleWhere((g) => g['stage'] == 'exam');
        expect(exam['circuitOpen'], isTrue);
        expect(exam['maxRetryAfterSeconds'], 3);
        expect(groups.first['circuitOpen'], isFalse);
        for (final secret in [
          courseId,
          clazzId,
          title,
          'stucoursemiddle',
          'https://',
          'secret URL',
          'raw header',
          'cookie',
        ]) {
          expect(encoded, isNot(contains(secret)));
        }
        PigeonMockRegistry.mockExternalLinks(
          (_, _) => VerificationSessionResultDto(
            origins: [
              VerificationOriginCookiesDto(
                url: 'https://chaoxing.com/',
                cookies: '',
              ),
              VerificationOriginCookiesDto(
                url: 'https://mooc1.chaoxing.com/',
                cookies: '',
              ),
            ],
          ),
        );
        expect(await client.verifyInBrowser(), isTrue);
        final retry = client.fetchAssignmentsWithOptions(
          collectCourseNotices: true,
          enableTaskEngineProbe: true,
        );
        if (blockedStage == 'workList') {
          await expectLater(retry, throwsA(isA<SyncReadException>()));
        } else {
          await retry;
        }
        client.recordVerificationRetry(VerificationRetryOutcome.verifyAgain);
        final retried = client.evidenceProbes.toJson()['verify9010'];
        expect(retried, containsPair('browser', 'ok'));
        expect(retried, containsPair('rootRows', 1));
        expect(retried, containsPair('subRows', 1));
        expect(retried, containsPair('retry', 'verifyAgain'));
        client.clearSession();
        expect(client.evidenceProbes.isEmpty, isTrue);
      },
    );
  }

  test(
    'task engine verification retains typed issue and reports remaining courses',
    () async {
      final requests = <RequestOptions>[];
      final dio = _dioFor((request) {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1'), _course('2')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(0, []);
          case '/v2/apis/active/student/activelist':
            return const _Reply(200, {
              'result': 1,
              'data': {'activeList': []},
            });
          case '/v2/apis/active/getData':
            return const _Reply(200, '<html><p>请完成安全验证</p></html>');
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        dio: dio,
        wait: (_) async {},
        enableExams: false,
      );
      await client.fetchAssignmentsWithOptions(enableTaskEngineProbe: true);
      expect(
        requests.where((r) => r.uri.path.endsWith('/getData')),
        hasLength(1),
      );
      final issue = client.issues.singleWhere(
        (i) => i.kind == SyncIssueKind.verificationRequired,
      );
      expect(issue.stage, 'taskEnginePlan');
      final probe = client.sourceResults.singleWhere(
        (s) => s.source == 'taskEnginePlan',
      );
      expect(probe.failedCourses, 2);
      expect(probe.reasonCodes, contains('verificationPaused'));
      expect(client.lastSyncWarning, contains('人工验证'));
    },
  );

  test(
    'detail timeouts retry once, open the detail circuit, and reset next sync',
    () async {
      final requests = <RequestOptions>[];
      var failDetails = true;
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(3, [for (var id = 1; id <= 3; id++) _workRow(id)]);
          case '/work/task':
            if (failDetails) throw _timeout(request);
            return const _Reply(200, _deadlineBody);
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final waits = <Duration>[];
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      final rows = await client.fetchAssignments();

      expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(2));
      expect(waits, [const Duration(milliseconds: 500)]);
      expect(rows, hasLength(3));
      expect(rows.every((a) => a.deadlineReadFailed), isTrue);
      final details = client.diagnostics.requests['作业详情']!;
      expect(details.count, 2);
      expect(details.failures, 2);
      expect(details.parseCount, 0);
      expect(details.averageHttpMs, greaterThanOrEqualTo(0));
      expect(details.p50HttpMs, greaterThanOrEqualTo(0));
      expect(details.p95HttpMs, greaterThanOrEqualTo(0));
      expect(details.maxHttpMs, greaterThanOrEqualTo(0));
      expect(client.issues.where((issue) => issue.circuitOpen), hasLength(2));
      expect(client.diagnostics.fullSyncElapsedMs, isNotNull);

      failDetails = false;
      final recovered = await client.fetchAssignments();

      expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(5));
      expect(waits, hasLength(1));
      expect(recovered.every((a) => a.deadlineTrusted), isTrue);
      expect(recovered.every((a) => !a.deadlineReadFailed), isTrue);
      expect(client.diagnostics.requests['作业详情']!.count, 3);
      expect(client.diagnostics.requests['作业详情']!.failures, 0);
      expect(client.issues, isEmpty);
    },
  );

  test('detail 403 is classified once and never retried', () async {
    final requests = <RequestOptions>[];
    final waits = <Duration>[];
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _courseList([_course('1')]);
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _v3Navigation();
        case '/mooc-ans/work/api/task':
          return _workPage(1, [_workRow(1)]);
        case '/work/task':
          return const _Reply(403, '拒绝访问');
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (delay) async => waits.add(delay),
    );

    final rows = await client.fetchAssignments();

    expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(1));
    expect(waits, isEmpty);
    expect(rows.single.deadlineReadFailed, isTrue);
    final issue = client.issues.firstWhere(
      (issue) => issue.kind == SyncIssueKind.forbidden,
    );
    expect(issue.httpStatus, 403);
    expect(issue.stage, 'detail');
    expect(client.diagnostics.requests['作业详情']!.count, 1);
    expect(client.diagnostics.requests['作业详情']!.failures, 1);
  });

  test('detail 404 preserves the status and is never retried', () async {
    final requests = <RequestOptions>[];
    final waits = <Duration>[];
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _courseList([_course('1')]);
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _v3Navigation();
        case '/mooc-ans/work/api/task':
          return _workPage(1, [_workRow(1)]);
        case '/work/task':
          return const _Reply(404, 'not found');
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (delay) async => waits.add(delay),
    );

    final rows = await client.fetchAssignments();

    expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(1));
    expect(waits, isEmpty);
    expect(rows.single.deadlineReadFailed, isTrue);
    final issue = client.issues.firstWhere(
      (issue) => issue.kind == SyncIssueKind.notFound,
    );
    expect(issue.httpStatus, 404);
    expect(client.diagnostics.requests['作业详情']!.count, 1);
    expect(client.diagnostics.requests['作业详情']!.failures, 1);
  });

  test(
    'course directory accepts numeric zero with an empty channelList',
    () async {
      final requests = <RequestOptions>[];
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: _dioFor(
          (_) => const _Reply(200, {'status': 0, 'channelList': []}),
          requests,
        ),
      );

      expect(await client.fetchAssignments(), isEmpty);
      expect(client.hasCourseResponse, isTrue);
      expect(client.issues, isEmpty);
      expect(requests, hasLength(1));
    },
  );

  test('numeric zero retains explicit course directory errors', () async {
    for (final (payload, expected) in [
      (
        {'status': 0, 'channelList': [], 'message': '接口调用失败'},
        SyncIssueKind.schemaChanged,
      ),
      (
        {'status': 0, 'channelList': [], 'errorMsg': '库存不可用'},
        SyncIssueKind.schemaChanged,
      ),
      (
        {'status': 0, 'channelList': [], 'message': '请先登录'},
        SyncIssueKind.authExpired,
      ),
      ({'status': 0}, SyncIssueKind.schemaChanged),
      ({'status': false, 'channelList': []}, SyncIssueKind.schemaChanged),
    ]) {
      final requests = <RequestOptions>[];
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: _dioFor((_) => _Reply(200, payload), requests),
      );
      await expectLater(
        client.fetchAssignments(),
        throwsA(
          expected == SyncIssueKind.authExpired
              ? isA<ChaoxingAuthenticationException>()
              : isA<SyncReadException>().having(
                  (e) => e.issue.kind,
                  'kind',
                  expected,
                ),
        ),
      );
      expect(requests, hasLength(1));
    }
  });

  test('429 follows a bounded Retry-After exactly and then succeeds', () async {
    final requests = <RequestOptions>[];
    final waits = <Duration>[];
    var details = 0;
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _courseList([_course('1')]);
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _v3Navigation();
        case '/mooc-ans/work/api/task':
          return _workPage(1, [_workRow(1)]);
        case '/work/task':
          details++;
          if (details == 1) {
            return const _Reply(
              429,
              'too many requests',
              headers: {
                'retry-after': ['1'],
              },
            );
          }
          return const _Reply(200, _deadlineBody);
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (delay) async => waits.add(delay),
    );

    final rows = await client.fetchAssignments();

    expect(details, 2);
    expect(waits, [const Duration(seconds: 1)]);
    expect(rows.single.deadlineReadFailed, isFalse);
    expect(client.issues, isEmpty);
    final diagnostics = client.diagnostics.requests['作业详情']!;
    expect(diagnostics.count, 2);
    expect(diagnostics.failures, 1);
  });

  for (final retryAfter in [null, 'invalid-date']) {
    test(
      '429 without a valid Retry-After ($retryAfter) is not retried',
      () async {
        final requests = <RequestOptions>[];
        final waits = <Duration>[];
        final dio = _dioFor((request) async {
          switch (request.uri.path) {
            case '/mycourse/backclazzdata':
              return _courseList([_course('1')]);
            case '/visit/stucoursemiddle':
              return _v3Middle();
            case '/mooc2-ans/coursemanagev3/stu-base-info':
              return _v3Navigation();
            case '/mooc-ans/work/api/task':
              return _workPage(1, [_workRow(1)]);
            case '/work/task':
              return _Reply(
                429,
                'too many requests',
                headers: {
                  if (retryAfter != null) 'retry-after': [retryAfter],
                },
              );
            default:
              throw StateError('unexpected endpoint ${request.uri.path}');
          }
        }, requests);
        final client = ChaoxingLocalClient(
          enableExams: false,
          enableClassroomTasks: false,
          dio: dio,
          wait: (delay) async => waits.add(delay),
        );

        final rows = await client.fetchAssignments();

        expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(1));
        expect(waits, isEmpty);
        expect(rows.single.deadlineReadFailed, isTrue);
        final issue = client.issues.firstWhere(
          (issue) => issue.kind == SyncIssueKind.rateLimited,
        );
        expect(issue.httpStatus, 429);
        expect(issue.retryAfter, retryAfter);
        expect(issue.retryAfterSeconds, isNull);
        expect(client.diagnostics.requests['作业详情']!.count, 1);
        expect(client.diagnostics.requests['作业详情']!.failures, 1);
      },
    );
  }

  test(
    '429 Retry-After beyond two seconds is preserved but not awaited',
    () async {
      final requests = <RequestOptions>[];
      final waits = <Duration>[];
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(1, [_workRow(1)]);
          case '/work/task':
            return const _Reply(
              429,
              'too many requests',
              headers: {
                'retry-after': ['3'],
              },
            );
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      final rows = await client.fetchAssignments();

      expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(1));
      expect(waits, isEmpty);
      expect(rows.single.deadlineReadFailed, isTrue);
      final issue = client.issues.firstWhere(
        (issue) => issue.kind == SyncIssueKind.rateLimited,
      );
      expect(issue.retryAfter, '3');
      expect(issue.retryAfterSeconds, 3);
      expect(issue.httpStatus, 429);
    },
  );

  test(
    '429 accepts an HTTP-date Retry-After when it is within the cap',
    () async {
      final requests = <RequestOptions>[];
      final waits = <Duration>[];
      var details = 0;
      final target = HttpDate.format(
        DateTime.now().toUtc().add(const Duration(seconds: 1)),
      );
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(1, [_workRow(1)]);
          case '/work/task':
            details++;
            if (details == 1) {
              return _Reply(
                429,
                'too many requests',
                headers: {
                  'retry-after': [target],
                },
              );
            }
            return const _Reply(200, _deadlineBody);
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      final rows = await client.fetchAssignments();

      expect(details, 2);
      expect(waits, hasLength(1));
      // HttpDate has one-second resolution, so the remaining delay can be shorter
      // than a full second by the time the header is parsed.
      expect(waits.single, lessThanOrEqualTo(const Duration(seconds: 2)));
      expect(rows.single.deadlineReadFailed, isFalse);
    },
  );

  test(
    '5xx retries once and then opens the detail circuit with its status',
    () async {
      final requests = <RequestOptions>[];
      final waits = <Duration>[];
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(2, [_workRow(1), _workRow(2)]);
          case '/work/task':
            return const _Reply(503, 'unavailable');
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      final rows = await client.fetchAssignments();

      expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(2));
      expect(waits, [const Duration(milliseconds: 500)]);
      expect(rows.every((a) => a.deadlineReadFailed), isTrue);
      final failed = client.issues.firstWhere(
        (issue) =>
            issue.kind == SyncIssueKind.serverError && !issue.circuitOpen,
      );
      expect(failed.httpStatus, 503);
      expect(client.issues.any((issue) => issue.circuitOpen), isTrue);
      final diagnostics = client.diagnostics.requests['作业详情']!;
      expect(diagnostics.count, 2);
      expect(diagnostics.failures, 2);
    },
  );

  test('the per-sync retry budget stops the third automatic retry', () async {
    final requests = <RequestOptions>[];
    final waits = <Duration>[];
    final attempts = <String, int>{};
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _courseList([_course('1')]);
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _v3Navigation();
        case '/mooc-ans/work/api/task':
          return _workPage(3, [_workRow(1), _workRow(2), _workRow(3)]);
        case '/work/task':
          final id = request.uri.queryParameters['workId']!;
          final attempt = attempts[id] = (attempts[id] ?? 0) + 1;
          if (id != '3') {
            if (attempt == 1) throw _timeout(request);
            return const _Reply(200, _deadlineBody);
          }
          if (attempt == 1) {
            return const _Reply(
              429,
              'too many requests',
              headers: {
                'retry-after': ['1'],
              },
            );
          }
          return const _Reply(200, _deadlineBody);
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (delay) async => waits.add(delay),
    );

    final rows = await client.fetchAssignments();

    expect(attempts, {'1': 2, '2': 2, '3': 1});
    expect(waits, [
      const Duration(milliseconds: 500),
      const Duration(milliseconds: 500),
    ]);
    expect(rows, hasLength(3));
    final third = rows.firstWhere((a) => a.id.endsWith(':3'));
    expect(third.deadlineReadFailed, isTrue);
    final issue = client.issues.firstWhere(
      (issue) => issue.kind == SyncIssueKind.rateLimited,
    );
    expect(issue.retryAfter, '1');
    expect(issue.retryAfterSeconds, 1);
    final diagnostics = client.diagnostics.requests['作业详情']!;
    expect(diagnostics.count, 5);
    expect(diagnostics.failures, 3);
  });

  test('5xx honors a short Retry-After before its single retry', () async {
    final requests = <RequestOptions>[];
    final waits = <Duration>[];
    var detailAttempts = 0;
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _courseList([_course('1')]);
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _v3Navigation();
        case '/mooc-ans/work/api/task':
          return _workPage(1, [_workRow(1)]);
        case '/work/task':
          detailAttempts++;
          if (detailAttempts == 1) {
            return const _Reply(
              503,
              'temporarily unavailable',
              headers: {
                'retry-after': ['1'],
              },
            );
          }
          return const _Reply(200, _deadlineBody);
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (delay) async => waits.add(delay),
    );

    final rows = await client.fetchAssignments();

    expect(detailAttempts, 2);
    expect(waits, [const Duration(seconds: 1)]);
    expect(rows.single.deadlineTrusted, isTrue);
    expect(client.issues, isEmpty);
  });

  test(
    'multi-course sync keeps successful work and classifies each failure',
    () async {
      final requests = <RequestOptions>[];
      final waits = <Duration>[];
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([
              _course('1', name: '课程一'),
              _course('2', name: '课程二'),
              _course('3', name: '课程三'),
            ]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            final courseId = request.uri.queryParameters['courseId'];
            if (courseId == '1') {
              return _workPage(2, [
                _workRow(1, courseId: '1'),
                _workRow(2, courseId: '1'),
              ]);
            }
            if (courseId == '2') return const _Reply(403, '拒绝访问');
            return _workPage(0, const []);
          case '/work/task':
            final workId = request.uri.queryParameters['workId'];
            if (workId == '2') return const _Reply(403, '拒绝访问');
            return const _Reply(200, _deadlineBody);
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      final rows = await client.fetchAssignments();

      expect(waits, isEmpty);
      expect(rows, hasLength(2));
      expect(rows.first.deadlineReadFailed, isFalse);
      expect(rows.last.deadlineReadFailed, isTrue);
      expect(client.succeededCourses, 2);
      expect(client.failedCourses, 1);
      expect(client.detailUnconfirmedCount, 1);
      expect(client.lastSyncWarning, contains('1 门待重试'));
      final formal = client.sourceResults.singleWhere(
        (source) => source.source == 'courseWork',
      );
      expect(formal.phase, SyncSourcePhase.partial);
      expect(formal.failedCourses, 1);
      expect(formal.detailUnconfirmedCount, 1);
      expect(
        requests.where((r) => r.uri.path == '/mooc-ans/work/api/task').length,
        3,
      );
      expect(requests.where((r) => r.uri.path == '/work/task'), hasLength(2));
      final workList = client.diagnostics.requests['作业列表']!;
      expect(workList.count, 3);
      expect(workList.failures, 1);
      final details = client.diagnostics.requests['作业详情']!;
      expect(details.count, 2);
      expect(details.failures, 1);
      expect(
        client.issues
            .where((issue) => issue.kind == SyncIssueKind.forbidden)
            .length,
        2,
      );
      final detailIssue = client.issues
          .where((issue) => issue.stage == 'detail')
          .single;
      expect(detailIssue.kind, SyncIssueKind.forbidden);
      expect(detailIssue.assignmentId, rows.last.id);
      expect(detailIssue.courseKey, rows.last.courseKey);
    },
  );

  test('V3 multi-page success requests each page exactly once', () async {
    final requests = <RequestOptions>[];
    final deadline = DateTime.utc(2027, 1, 2).millisecondsSinceEpoch;
    final dio = _v3Dio(
      [
        [_workRow(1, endTime: deadline)],
        [_workRow(2, endTime: deadline)],
      ],
      2,
      requests,
    );

    final rows = await ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
    ).fetchAssignments();

    expect(rows, hasLength(2));
    final workPages = requests
        .where((r) => r.uri.path == '/mooc-ans/work/api/task')
        .map((r) => r.uri.queryParameters['pageNum'])
        .toList();
    expect(workPages, ['1', '2']);
  });

  test(
    'V3 empty page is a schema failure after the exact page count',
    () async {
      final requests = <RequestOptions>[];
      final dio = _v3Dio(
        [
          [_workRow(1)],
          [],
        ],
        2,
        requests,
      );
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (_) async {},
      );

      await expectLater(
        client.fetchAssignments(),
        throwsA(
          isA<SyncReadException>().having(
            (e) => e.issue.kind,
            'kind',
            SyncIssueKind.schemaChanged,
          ),
        ),
      );

      expect(
        requests.where((r) => r.uri.path == '/mooc-ans/work/api/task').length,
        2,
      );
      expect(client.diagnostics.requests['作业列表']!.count, 2);
      expect(client.diagnostics.requests['作业列表']!.parseFailures, 1);
    },
  );

  test('V3 duplicate page is rejected after the exact page count', () async {
    final requests = <RequestOptions>[];
    final dio = _v3Dio(
      [
        [_workRow(1)],
        [_workRow(1)],
      ],
      2,
      requests,
    );
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (_) async {},
    );

    await expectLater(
      client.fetchAssignments(),
      throwsA(
        isA<SyncReadException>().having(
          (e) => e.issue.kind,
          'kind',
          SyncIssueKind.schemaChanged,
        ),
      ),
    );

    expect(
      requests.where((r) => r.uri.path == '/mooc-ans/work/api/task').length,
      2,
    );
    expect(client.diagnostics.requests['作业列表']!.count, 2);
    expect(client.diagnostics.requests['作业列表']!.parseFailures, greaterThan(0));
  });

  test('V3 total mismatch is rejected after the exact page count', () async {
    final requests = <RequestOptions>[];
    final dio = _v3Dio(
      [
        [_workRow(1)],
        [_workRow(2)],
        [],
      ],
      3,
      requests,
    );
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (_) async {},
    );

    await expectLater(
      client.fetchAssignments(),
      throwsA(
        isA<SyncReadException>().having(
          (e) => e.issue.kind,
          'kind',
          SyncIssueKind.schemaChanged,
        ),
      ),
    );

    expect(
      requests.where((r) => r.uri.path == '/mooc-ans/work/api/task').length,
      3,
    );
    expect(client.diagnostics.requests['作业列表']!.count, 3);
  });

  test('network time and local parsing time are measured separately', () async {
    final requests = <RequestOptions>[];
    final deadline = DateTime.utc(2027, 1, 2).millisecondsSinceEpoch;
    final dio = _dioFor((request) async {
      switch (request.uri.path) {
        case '/mycourse/backclazzdata':
          return _Reply(
            200,
            jsonEncode({
              'courses': [_course('1')],
            }),
          );
        case '/visit/stucoursemiddle':
          return _v3Middle();
        case '/mooc2-ans/coursemanagev3/stu-base-info':
          return _Reply(
            200,
            jsonEncode({'status': true, 'navigationList': []}),
          );
        case '/mooc-ans/work/api/task':
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return _Reply(
            200,
            jsonEncode({
              'status': true,
              'total': 1,
              'data': [_workRow(1, endTime: deadline)],
            }),
          );
        default:
          throw StateError('unexpected endpoint ${request.uri.path}');
      }
    }, requests);
    final client = ChaoxingLocalClient(
      enableExams: false,
      enableClassroomTasks: false,
      dio: dio,
      wait: (_) async {},
    );

    final rows = await client.fetchAssignments();

    expect(rows, hasLength(1));
    expect(requests.every((r) => r.responseType == ResponseType.plain), isTrue);
    final workList = client.diagnostics.requests['作业列表']!;
    expect(workList.count, 1);
    expect(workList.averageHttpMs, greaterThanOrEqualTo(20));
    expect(workList.parseCount, greaterThan(0));
    expect(workList.averageParseMs, lessThan(workList.averageHttpMs));
    expect(workList.p50HttpMs, greaterThanOrEqualTo(20));
    expect(workList.maxHttpMs, greaterThanOrEqualTo(20));
    expect(client.diagnostics.fullSyncElapsedMs, greaterThanOrEqualTo(25));
    expect(
      client.diagnostics.phaseElapsedMs.keys,
      containsAll(['courseList', 'formalWork', 'classroomTasks', 'exams']),
    );
    expect(
      client.diagnostics.phaseElapsedMs['formalWork'],
      greaterThanOrEqualTo(20),
    );
    expect(
      client.diagnostics.phaseElapsedMs.values.every((value) => value >= 0),
      isTrue,
    );
    expect(
      client.requestTimings['作业列表']!.elapsedMs,
      greaterThanOrEqualTo(workList.averageHttpMs),
    );
  });

  test(
    'diagnostics retain no account, course, work or query identifiers',
    () async {
      final requests = <RequestOptions>[];
      const courseId = '987654321';
      const clazzId = '112233';
      const workId = '445566';
      const courseName = '课程机密';
      const title = '作业机密';
      final deadline = DateTime.utc(2027, 1, 2).millisecondsSinceEpoch;
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([
              _course(courseId, clazzId: clazzId, name: courseName),
            ]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(1, [
              {
                'title': title,
                'stuStatus': 0,
                'endTime': deadline,
                'taskUrl':
                    'https://mooc1.chaoxing.com/work/task?workId=$workId&courseId=$courseId&classId=$clazzId&token=SECRET_TOKEN',
              },
            ]);
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (_) async {},
      );

      final rows = await client.fetchAssignments();
      expect(rows.single.title, title);
      final encoded = jsonEncode(client.diagnostics.toJson());
      for (final secret in [
        courseId,
        clazzId,
        workId,
        courseName,
        title,
        'SECRET_TOKEN',
      ]) {
        expect(encoded, isNot(contains(secret)));
      }
      expect(
        _allowedCategories.containsAll(client.diagnostics.requests.keys),
        isTrue,
      );
      expect(
        _allowedCategories.containsAll(client.requestTimings.keys),
        isTrue,
      );
    },
  );

  test(
    'session reset clears diagnostics, request samples and retry state',
    () async {
      final requests = <RequestOptions>[];
      final deadline = DateTime.utc(2027, 1, 2).millisecondsSinceEpoch;
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return _workPage(1, [_workRow(1, endTime: deadline)]);
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (_) async {},
      );

      await client.fetchAssignments();
      expect(client.diagnostics.requests, isNotEmpty);
      expect(client.diagnostics.fullSyncElapsedMs, isNotNull);
      expect(client.requestTimings, isNotEmpty);

      client.clearSession();

      expect(client.diagnostics.requests, isEmpty);
      expect(client.diagnostics.fullSyncElapsedMs, isNull);
      expect(client.requestTimings, isEmpty);
    },
  );

  test(
    'all courses failing keeps a typed issue instead of StateError',
    () async {
      final requests = <RequestOptions>[];
      final waits = <Duration>[];
      final dio = _dioFor((request) async {
        switch (request.uri.path) {
          case '/mycourse/backclazzdata':
            return _courseList([_course('1')]);
          case '/visit/stucoursemiddle':
            return _v3Middle();
          case '/mooc2-ans/coursemanagev3/stu-base-info':
            return _v3Navigation();
          case '/mooc-ans/work/api/task':
            return const _Reply(403, '拒绝访问');
          default:
            throw StateError('unexpected endpoint ${request.uri.path}');
        }
      }, requests);
      final client = ChaoxingLocalClient(
        enableExams: false,
        enableClassroomTasks: false,
        dio: dio,
        wait: (delay) async => waits.add(delay),
      );

      await expectLater(
        client.fetchAssignments(),
        throwsA(
          isA<SyncReadException>()
              .having((e) => e.issue.kind, 'kind', SyncIssueKind.forbidden)
              .having((e) => e.issue.httpStatus, 'status', 403),
        ),
      );

      expect(
        requests.where((r) => r.uri.path == '/mooc-ans/work/api/task').length,
        1,
      );
      expect(waits, isEmpty);
      expect(client.issues.single.kind, SyncIssueKind.forbidden);
      expect(client.diagnostics.requests['作业列表']!.count, 1);
      expect(client.diagnostics.requests['作业列表']!.failures, 1);
      expect(client.succeededCourses, 0);
    },
  );
}
