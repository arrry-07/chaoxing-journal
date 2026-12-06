import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_theme.dart';
import 'package:study_assistant_mobile/src/features/campus_screen.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_auth.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_credential_store.dart';
import 'package:study_assistant_mobile/src/local/campus/campus_http.dart';
import 'package:study_assistant_mobile/src/models/account_identity.dart';
import 'package:study_assistant_mobile/src/models/app_deep_links.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/campus/campus_data.dart';
import 'package:study_assistant_mobile/src/models/home_filters.dart';
import 'package:study_assistant_mobile/src/services/campus_store.dart';
import 'package:study_assistant_mobile/src/services/home_manual_timeline.dart';
import 'package:study_assistant_mobile/src/services/home_sync_presentation.dart';
import 'package:study_assistant_mobile/src/services/assignment_query.dart';

const _storage = 'csust_campus_local_v1';
const _student = 'fixture01';
const _id = '11223344556677889900112233445566';

class _Credentials extends CampusCredentialStore {
  _Credentials(this.value);
  CampusCredentials? value;
  @override
  Future<CampusCredentials?> read() async => value;
  @override
  Future<void> clear() async => value = null;
}

class _RoutingHttpAdapter implements HttpClientAdapter {
  _RoutingHttpAdapter(this.reply);
  final FutureOr<ResponseBody> Function(RequestOptions) reply;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    return await reply(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 5, 4);
  final upcoming = CampusEntry(
      id: _id,
      title: '教务考试',
      startAt: now.add(const Duration(hours: 6)),
      endAt: now.add(const Duration(hours: 8)),
      eventKind: CampusEventKind.exam);
  test('weekly schedule aligns the Sunday term anchor with local weekdays',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    final schedule = CampusDataset(
      firstDay: DateTime.utc(2026, 9, 5, 16),
      meetings: const [
        CampusMeeting(
            title: '周日课',
            weekday: 7,
            weeks: {1},
            firstPeriod: 1,
            lastPeriod: 1),
        CampusMeeting(
            title: '周一课',
            weekday: 1,
            weeks: {1},
            firstPeriod: 1,
            lastPeriod: 1),
        CampusMeeting(
            title: '第二周周日课',
            weekday: 7,
            weeks: {2},
            firstPeriod: 1,
            lastPeriod: 1),
      ],
    );
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({
        'owner': AccountIdentity.hash(_student),
        'data': {
          'schedule': {'at': 0, 'payload': schedule.toJson()},
        },
      }),
    });
    final store = CampusStore(credentials: credentials);
    addTearDown(store.dispose);
    await store.restore();
    expect(store.nextClass(DateTime.utc(2026, 9, 5, 23))?.$1.title, '周日课');
    expect(store.nextClass(DateTime.utc(2026, 9, 6, 23))?.$1.title, '周一课');
    expect(store.nextClass(DateTime.utc(2026, 9, 12, 23))?.$1.title, '第二周周日课');
  });
  final prior = CampusEntry(
      id: 'a' * 32,
      title: '逾期测验',
      endAt: now.subtract(const Duration(hours: 1)),
      eventKind: CampusEventKind.mooc);

  test('in-progress experiments stay in recent results outside the exam filter',
      () {
    final active = CampusEntry(
      id: _id,
      title: '实验进行中',
      eventKind: CampusEventKind.phy,
      startAt: now.subtract(const Duration(minutes: 20)),
      endAt: now.add(const Duration(minutes: 40)),
    );
    List<CampusEntry> filter(AssignmentTypeFilter type) =>
        HomeManualTimeline.filterCampusEvents([active],
            now: now,
            query: '',
            deadline: AssignmentDeadlineFilter.next7Days,
            type: type);
    expect(filter(AssignmentTypeFilter.all), [active]);
    expect(filter(AssignmentTypeFilter.exam), isEmpty);
    expect(
        HomeDueSummary.from([], now: now, campusEntries: [active]).dueToday, 1);
  });

  test('account-scoped grade details are available from cache after restart',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    const grade = CampusEntry(id: _id, title: '测试课程');
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({
        'owner': AccountIdentity.hash(_student),
        'gradeDetails': {
          _id: {'期末': '88'}
        },
        'data': {
          'grades': {
            'at': 0,
            'payload': const CampusDataset(entries: [grade]).toJson(),
          },
        },
      }),
    });
    final store = CampusStore(
      credentials: credentials,
      createHttp: () => throw StateError('Cache should not open the network'),
    );
    addTearDown(store.dispose);
    await store.restore();
    expect(await store.gradeDetail(_id), {'期末': '88'});
    expect(await store.gradeDetail('another-grade'), isEmpty);
  });

  test(
      'campus events count and stay in the trailing overdue tier in both time orders',
      () {
    for (final ordering in [
      HomeSortOrder.deadlineAsc,
      HomeSortOrder.deadlineDesc
    ]) {
      final rows = HomeManualTimeline.mergeAndSort(
          assignments: const [],
          manualEntries: const [],
          order: ordering,
          now: now,
          campusEvents: [prior, upcoming]);
      expect(rows.map((row) => row.title), ['教务考试', '逾期测验']);
      expect(rows.last.bucketAt(now), AssignmentDeadlineBucket.overdue);
    }
    final summary = HomeDueSummary.from(const [],
        now: now, campusEntries: [prior, upcoming]);
    expect(summary.dueToday, 1);
    expect(summary.dueIn3Days, 1);
    expect(
        AppDeepLinks.campusNotificationLocation('c:exam:$_id',
            contains: (_) => true),
        '/campus/exams?event=$_id');
    expect(
        AppDeepLinks.campusNotificationLocation('c:exam:../../settings',
            contains: (_) => true),
        isNull);
  });

  test(
      'interrupted unbind hides local data and resumes only campus alert cleanup on cold start',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({
        'epoch': 4,
        'owner': AccountIdentity.hash(_student),
        'data': {
          'exams': {
            'at': now.millisecondsSinceEpoch,
            'payload': CampusDataset(entries: [upcoming]).toJson()
          }
        },
      }),
    });
    final first = CampusStore(
        credentials: credentials,
        writeNotifications: (_, {required clearVisible}) async =>
            throw StateError('fixture cancellation failed'));
    await first.restore();
    expect(first.events.single.title, upcoming.title);
    await expectLater(first.unbind(), throwsStateError);
    expect(first.events, isEmpty);
    expect(first.unbindingPending, isTrue);
    first.dispose();
    final observed = Completer<void>();
    final restarted = CampusStore(
        credentials: credentials,
        writeNotifications: (events, {required clearVisible}) async {
          expect(events, isEmpty);
          expect(clearVisible, isTrue);
          observed.complete();
        });
    addTearDown(restarted.dispose);
    await restarted.restore();
    await observed.future;
    expect(restarted.isBound, isFalse);
    expect(restarted.unbindingPending, isFalse);
    expect(restarted.campusBindingEpoch, 5);
    expect(credentials.value, isNull);
    expect(restarted.events, isEmpty);
  });

  test('cold-start dormitory building lookup renews CAS once before retrying',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({'owner': AccountIdentity.hash(_student)}),
    });
    var authed = false;
    var casLoginAttempts = 0;
    final accessHeader = 'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
    final chargeHeader =
        'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
    final adapter = _RoutingHttpAdapter((request) {
      if (request.uri.host == CampusHttp.vpnHost) {
        if (request.uri.path == '/enclient/api/users/info') {
          return ResponseBody.fromString('{"code":0}', 200);
        }
        if (request.uri.path ==
            '/enclient/api/users/admin/custom/page/login/sso/cas') {
          casLoginAttempts++;
          authed = true;
          return ResponseBody.fromString('', 302, headers: {
            'location': [
              'https://vpn.csust.edu.cn/enclient/#accessToken=fresh'
            ],
          });
        }
        if (request.uri.path ==
            '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu') {
          if (!authed) {
            return ResponseBody.fromString('', 302, headers: {
              'location': [
                CampusVpnSite.auth.uri('/authserver/login').toString(),
              ],
            });
          }
          return ResponseBody.fromString('', 302, headers: {
            'location': ['${CampusVpnSite.card.root}/plat/?ticket=ST-fixture'],
          });
        }
        if (request.uri.path == '${CampusVpnSite.card.root}/plat/') {
          return ResponseBody.fromString('ok', 200);
        }
        return ResponseBody.fromString('ok', 200);
      }
      switch (request.uri.path) {
        case '/charge-app/':
          return ResponseBody.fromString(
              '<script src="./static/js/app.1c82.js"></script>', 200);
        case '/charge-app/static/js/app.1c82.js':
          return ResponseBody.fromString(
              '"pay"===Uo?(e.headers.Authorization="$chargeHeader","getThirdData")',
              200);
        case '/plat/':
          return ResponseBody.fromString(
              '<script src="/plat/js/app.c311.js"></script>', 200);
        case '/plat/js/app.c311.js':
          return ResponseBody.fromString(
              '"/berserker-auth/oauth/token" Authorization:"$accessHeader"',
              200);
        case '/berserker-auth/oauth/token':
          return ResponseBody.fromString('{"access_token":"card-tok"}', 200);
        case '/charge/feeitem/getThirdData':
          return ResponseBody.fromString(
              '{"code":200,"map":{"data":[{"name":"16栋A区","value":"471&16栋A区"}]}}',
              200);
      }
      throw StateError('unexpected request: ${request.uri}');
    });
    final store = CampusStore(
      credentials: credentials,
      createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
    );
    addTearDown(store.dispose);
    await store.restore();
    expect(await store.buildings(CampusCardSite.yuntang),
        [(id: '471&16栋A区', label: '16栋A区')]);
    expect(casLoginAttempts, 1);

    await store.unbind();
    await expectLater(
      store.buildings(CampusCardSite.yuntang),
      throwsA(isA<CampusAuthException>()
          .having((e) => e.issue, 'issue', CampusAuthIssue.expired)),
    );
  });

  test(
      'open MOOC quiz due in 7 days is not counted as due today and still matches exam',
      () {
    final quiz = CampusEntry(
      id: _id,
      title: '第七天截止的测验',
      eventKind: CampusEventKind.mooc,
      startAt: now.subtract(const Duration(hours: 2)),
      endAt: now.add(const Duration(days: 7)),
      details: const {'类别': '测验'},
    );
    expect(quiz.isExam, isTrue);
    expect(quiz.isInProgressAt(now), isFalse);
    final merged = HomeManualTimeline.mergeAndSort(
      assignments: const [],
      manualEntries: const [],
      order: HomeSortOrder.deadlineAsc,
      now: now,
      campusEvents: [quiz],
    );
    expect(merged.single.isExam, isTrue);
    final summary =
        HomeDueSummary.from(const [], now: now, campusEntries: [quiz]);
    expect(summary.dueToday, 0);
    expect(summary.dueIn3Days, 0);
  });

  test(
      'cold-start schedule refresh and semester switch unwrap parallel expired auth',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({'owner': AccountIdentity.hash(_student)}),
    });
    var authed = false;
    var renewals = 0;
    const timetableHtml = '''
      <select id="xnxq01id">
        <option value="2026-2027-1" selected>2026-2027-1</option>
        <option value="2025-2026-2">2025-2026-2</option>
      </select>
      <table id="kbtable"><tr><th>星期</th></tr><tr>
      <td><div class="kbcontent">高等数学<br><font title="周次(节次)">1-4(周)[01-02节]</font>
      <font title="教室">A101</font></div></td>
      <td></td><td></td><td></td><td></td><td></td><td></td></tr></table>''';
    const calendarHtml = '''
      <table id="kbtable"><tr><th>周</th></tr><tr><td>一</td></tr>
      <tr><td>二</td><td title="2026年09月13"></td></tr></table>''';
    final adapter = _RoutingHttpAdapter((request) {
      if (request.uri.path ==
          '/enclient/api/users/admin/custom/page/login/sso/cas') {
        renewals++;
        authed = true;
        return ResponseBody.fromString('', 302, headers: {
          'location': ['https://vpn.csust.edu.cn/enclient/#accessToken=fresh'],
        });
      }
      if (request.uri.path == '/enclient/api/users/info') {
        return ResponseBody.fromString('{"code":0}', 200);
      }
      if (request.uri.path.endsWith('/authserver/login')) {
        if (!authed) return ResponseBody.fromString('<html>cas</html>', 200);
        return ResponseBody.fromString('', 302, headers: {
          'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
        });
      }
      if (request.uri.path.endsWith('/sso.jsp')) {
        return ResponseBody.fromString('ok', 200);
      }
      if (request.uri.path.endsWith('/xskb_list.do')) {
        if (!authed) return ResponseBody.fromString('', 401);
        return ResponseBody.fromString(timetableHtml, 200);
      }
      if (request.uri.path.endsWith('/jxzl_query')) {
        if (!authed) return ResponseBody.fromString('', 401);
        return ResponseBody.fromString(calendarHtml, 200);
      }
      return ResponseBody.fromString('ok', 200);
    });
    final store = CampusStore(
      credentials: credentials,
      createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
    );
    addTearDown(store.dispose);
    await store.restore();
    expect(await store.refresh(CampusSource.schedule), isTrue);
    expect(renewals, 1);
    expect(store.data(CampusSource.schedule)?.meetings.single.title, '高等数学');

    authed = false;
    final previous = await store.scheduleForSemester('2025-2026-2');
    expect(previous?.meetings.single.title, '高等数学');
    expect(renewals, 2);
  });

  test('grade refresh evicts cached breakdown only when a course score changes',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    String gradeRow(String code, String name, String score) =>
        '<tr><td>1</td><td>2026-2027-1</td><td>$code</td><td>$name</td>'
        '<td>必修</td><td>$score</td><td>正常</td><td>初修</td><td>4.0</td>'
        '<td>64</td><td>3.8</td><td>2026-2027-1</td><td>0</td><td>无</td>'
        '<td>无</td><td>正常</td><td></td></tr>';
    var updatedScore = '85';
    final adapter = _RoutingHttpAdapter((request) {
      if (request.uri.path.endsWith('/authserver/login')) {
        return ResponseBody.fromString('', 302, headers: {
          'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
        });
      }
      if (request.uri.path.endsWith('/cjcx_list')) {
        return ResponseBody.fromString(
          '<table id="dataList"><tr><th>序号</th></tr>'
          '${gradeRow('C1', '高等数学', updatedScore)}'
          '${gradeRow('C2', '线性代数', '90')}</table>',
          200,
        );
      }
      return ResponseBody.fromString('ok', 200);
    });
    final store = CampusStore(
      credentials: credentials,
      createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
    );
    addTearDown(store.dispose);
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({'owner': AccountIdentity.hash(_student)}),
    });
    await store.restore();
    expect(await store.refresh(CampusSource.grades), isTrue);
    final entries = store.data(CampusSource.grades)!.entries;
    final mathId = entries.first.id;
    final linearId = entries.last.id;
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({
        'owner': AccountIdentity.hash(_student),
        'gradeDetails': {
          mathId: {'期末': '85'},
          linearId: {'期末': '90'},
        },
        'data': {
          'grades': {
            'at': 0,
            'payload': store.data(CampusSource.grades)!.toJson(),
          },
        },
      }),
    });
    final reopened = CampusStore(
      credentials: credentials,
      createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
    );
    addTearDown(reopened.dispose);
    await reopened.restore();
    expect(await reopened.gradeDetail(mathId), {'期末': '85'});
    expect(await reopened.gradeDetail(linearId), {'期末': '90'});

    updatedScore = '92';
    expect(await reopened.refresh(CampusSource.grades), isTrue);
    expect(await reopened.gradeDetail(linearId), {'期末': '90'});
    expect(await reopened.gradeDetail(mathId), isEmpty);
  });

  test(
      'stale concurrent gradeDetail reply does not overwrite after a newer grade refresh',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    String gradeRow(String score) =>
        '<tr><td>1</td><td>2026-2027-1</td><td>C1</td><td>高等数学</td>'
        '<td>必修</td><td><a href="javascript:openWindow(\'/jsxsd/kscj/pscj_list.do?id=1\',700,500)">$score</a></td>'
        '<td>正常</td><td>初修</td><td>4.0</td><td>64</td><td>3.8</td>'
        '<td>2026-2027-1</td><td>0</td><td>无</td><td>无</td><td>正常</td><td></td></tr>';
    var score = '85';
    final detailGate = Completer<void>();
    final adapter = _RoutingHttpAdapter((request) async {
      if (request.uri.path.endsWith('/authserver/login')) {
        return ResponseBody.fromString('', 302, headers: {
          'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
        });
      }
      if (request.uri.path.endsWith('/cjcx_list')) {
        return ResponseBody.fromString(
          '<table id="dataList"><tr><th>序号</th></tr>${gradeRow(score)}</table>',
          200,
        );
      }
      if (request.uri.path.endsWith('/pscj_list.do')) {
        await detailGate.future;
        return ResponseBody.fromString(
          '<table id="dataList"><tr><th>序号</th><th>平时</th><th>期末</th><th>总评</th></tr>'
          '<tr><td>1</td><td>80</td><td>85</td><td>85</td></tr></table>',
          200,
        );
      }
      return ResponseBody.fromString('ok', 200);
    });
    final store = CampusStore(
      credentials: credentials,
      createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
    );
    addTearDown(store.dispose);
    SharedPreferences.setMockInitialValues({
      _storage: jsonEncode({'owner': AccountIdentity.hash(_student)}),
    });
    await store.restore();
    expect(await store.refresh(CampusSource.grades), isTrue);
    final mathId = store.data(CampusSource.grades)!.entries.single.id;

    final pendingDetail = store.gradeDetail(mathId);
    score = '95';
    expect(await store.refresh(CampusSource.grades), isTrue);
    detailGate.complete();
    expect(await pendingDetail, isEmpty);
  });

  test(
      'malformed MOOC null/empty total counts preserve previous cached records',
      () async {
    final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'));
    final existing = CampusDataset(entries: [
      CampusEntry(
        id: _id,
        title: '已有网课作业',
        subtitle: '高等数学',
        eventKind: CampusEventKind.mooc,
        endAt: now.add(const Duration(days: 1)),
        details: const {'类别': '作业'},
      ),
    ]);
    for (final badPayload in [
      '{"datas":{"hwtList":null,"pageInfo":{"totalCount":3},"courseId":"162"}}',
      '{"datas":{"pageInfo":{"totalCount":null},"courseId":"162"}}',
      '{"datas":{"pageInfo":{"totalCount":""},"courseId":"162"}}',
    ]) {
      SharedPreferences.setMockInitialValues({
        _storage: jsonEncode({
          'owner': AccountIdentity.hash(_student),
          'data': {
            'mooc': {'at': 0, 'payload': existing.toJson()},
          },
        }),
      });
      final adapter = _RoutingHttpAdapter((request) {
        if (request.uri.path.endsWith('/sso_login.jsp')) {
          return ResponseBody.fromString('ok', 200);
        }
        if (request.uri.path.endsWith('/blen.student.lesson.list.jsp')) {
          return ResponseBody.fromString(
            '<table id="table2"><tr><th>课号</th></tr>'
            '<tr><td>01</td><td><a href="courseId=162">高等数学</a></td><td>院</td><td>师</td></tr></table>',
            200,
          );
        }
        if (request.uri.path.endsWith('/hwStuHwtList.do')) {
          return ResponseBody.fromString(badPayload, 200);
        }
        if (request.uri.path.endsWith('/list.jsp')) {
          return ResponseBody.fromString(
            '<table class="valuelist"><tr><th>测验</th></tr></table>',
            200,
          );
        }
        return ResponseBody.fromString('ok', 200);
      });
      final store = CampusStore(
        credentials: credentials,
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(store.dispose);
      await store.restore();
      expect(await store.refresh(CampusSource.mooc), isFalse);
      expect(store.data(CampusSource.mooc)?.entries.single.title, '已有网课作业');
      expect(store.error(CampusSource.mooc), '校园页面格式异常，已保留上次记录');
    }
  });

  testWidgets('unbound campus routes offer binding in narrow large text',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final campus = CampusStore(credentials: _Credentials(null));
    addTearDown(campus.dispose);
    await campus.restore();
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      for (final source in [null, ...CampusScreen.paths.keys]) {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.8)),
            child: child!,
          ),
          home: CampusScreen(store: campus, source: source),
        ));
        await tester.pumpAndSettle();
        expect(find.text('绑定校园账号'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });
}
