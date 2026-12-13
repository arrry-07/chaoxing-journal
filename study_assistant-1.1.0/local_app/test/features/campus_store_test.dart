import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_theme.dart';
import 'package:study_assistant_mobile/src/features/campus_screen.dart';
import 'package:campus_client/campus_client.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_campus_cache_repository.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:journal_core/journal_core.dart';
import '../support/test_assembler.dart';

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

class _PausedCredentials extends CampusCredentialStore {
  _PausedCredentials(this.value);
  final CampusCredentials? value;
  final Completer<void> entered = Completer<void>();
  final Completer<void> resume = Completer<void>();

  @override
  Future<CampusCredentials?> read() async {
    entered.complete();
    await resume.future;
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 5, 4);
  final upcoming = CampusEntry(
    id: _id,
    title: '教务考试',
    startAt: now.add(const Duration(hours: 6)),
    endAt: now.add(const Duration(hours: 8)),
    eventKind: CampusEventKind.exam,
  );
  test(
    'weekly schedule aligns the Sunday term anchor with local weekdays',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      final schedule = CampusDataset(
        firstDay: DateTime.utc(2026, 9, 5, 16),
        meetings: const [
          CampusMeeting(
            title: '周日课',
            weekday: 7,
            weeks: {1},
            firstPeriod: 1,
            lastPeriod: 1,
          ),
          CampusMeeting(
            title: '周一课',
            weekday: 1,
            weeks: {1},
            firstPeriod: 1,
            lastPeriod: 1,
          ),
          CampusMeeting(
            title: '第二周周日课',
            weekday: 7,
            weeks: {2},
            firstPeriod: 1,
            lastPeriod: 1,
          ),
        ],
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.schedule: (
              at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              data: schedule,
            ),
          },
        ),
      );
      final store = createLocalCampusController(credentials: credentials);
      addTearDown(store.dispose);
      await store.restore();
      expect(store.nextClass(DateTime.utc(2026, 9, 5, 23))?.$1.title, '周日课');
      expect(store.nextClass(DateTime.utc(2026, 9, 6, 23))?.$1.title, '周一课');
      expect(
        store.nextClass(DateTime.utc(2026, 9, 12, 23))?.$1.title,
        '第二周周日课',
      );
    },
  );
  final prior = CampusEntry(
    id: 'a' * 32,
    title: '逾期测验',
    endAt: now.subtract(const Duration(hours: 1)),
    eventKind: CampusEventKind.mooc,
  );

  test(
    'in-progress experiments stay in recent results outside the exam filter',
    () {
      final active = CampusEntry(
        id: _id,
        title: '实验进行中',
        eventKind: CampusEventKind.phy,
        startAt: now.subtract(const Duration(minutes: 20)),
        endAt: now.add(const Duration(minutes: 40)),
      );
      List<CampusEntry> filter(AssignmentTypeFilter type) =>
          HomeManualTimeline.filterCampusEvents(
            [active],
            now: now,
            query: '',
            deadline: AssignmentDeadlineFilter.next7Days,
            type: type,
          );
      expect(filter(AssignmentTypeFilter.all), [active]);
      expect(filter(AssignmentTypeFilter.exam), isEmpty);
      expect(
        HomeDueSummary.from([], now: now, campusEntries: [active]).dueToday,
        1,
      );
    },
  );

  test(
    'account-scoped grade details are available from cache after restart',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      const grade = CampusEntry(id: _id, title: '测试课程');
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          gradeDetails: {
            _id: const {'期末': '88'},
          },
          datasets: {
            CampusSource.grades: (
              at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              data: const CampusDataset(entries: [grade]),
            ),
          },
        ),
      );
      final store = createLocalCampusController(
        credentials: credentials,
        createHttp: () => throw StateError('Cache should not open the network'),
      );
      addTearDown(store.dispose);
      await store.restore();
      expect(await store.gradeDetail(_id), {'期末': '88'});
      expect(await store.gradeDetail('another-grade'), isEmpty);
    },
  );

  test(
    'campus events count and stay in the trailing overdue tier in both time orders',
    () {
      for (final ordering in [
        HomeSortOrder.deadlineAsc,
        HomeSortOrder.deadlineDesc,
      ]) {
        final rows = HomeManualTimeline.mergeAndSort(
          assignments: const [],
          manualEntries: const [],
          order: ordering,
          now: now,
          campusEvents: [prior, upcoming],
        );
        expect(rows.map((row) => row.title), ['教务考试', '逾期测验']);
        expect(rows.last.bucketAt(now), AssignmentDeadlineBucket.overdue);
      }
      final summary = HomeDueSummary.from(
        const [],
        now: now,
        campusEntries: [prior, upcoming],
      );
      expect(summary.dueToday, 1);
      expect(summary.dueIn3Days, 1);
      expect(
        AppDeepLinks.campusNotificationLocation(
          'c:exam:$_id',
          contains: (_) => true,
        ),
        '/campus/exams?event=$_id',
      );
      expect(
        AppDeepLinks.campusNotificationLocation(
          'c:exam:../../settings',
          contains: (_) => true,
        ),
        isNull,
      );
    },
  );

  test(
    'interrupted unbind hides local data and resumes only campus alert cleanup on cold start',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 4,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.exams: (
              at: now,
              data: CampusDataset(entries: [upcoming]),
            ),
          },
        ),
      );
      final first = createLocalCampusController(
        credentials: credentials,
        writeNotifications: (_, {required clearVisible}) async =>
            throw StateError('fixture cancellation failed'),
      );
      await first.restore();
      expect(first.events.single.title, upcoming.title);
      await expectLater(first.unbind(), throwsStateError);
      expect(first.events, isEmpty);
      expect(first.unbindingPending, isTrue);
      first.dispose();
      final observed = Completer<void>();
      final restarted = createLocalCampusController(
        credentials: credentials,
        writeNotifications: (events, {required clearVisible}) async {
          expect(events, isEmpty);
          expect(clearVisible, isTrue);
          observed.complete();
        },
      );
      addTearDown(restarted.dispose);
      await restarted.restore();
      await observed.future;
      expect(restarted.isBound, isFalse);
      expect(restarted.unbindingPending, isFalse);
      expect(restarted.campusBindingEpoch, 5);
      expect(credentials.value, isNull);
      expect(restarted.events, isEmpty);
    },
  );

  test(
    'cold-start dormitory building lookup renews CAS once before retrying',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
        ),
      );
      var authed = false;
      var casLoginAttempts = 0;
      final accessHeader =
          'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
      final chargeHeader =
          'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
      final adapter = FixtureDioAdapter.request((request) {
        if (request.uri.host == CampusHttp.vpnHost) {
          if (request.uri.path == '/enclient/api/users/info') {
            return ResponseBody.fromString('{"code":0}', 200);
          }
          if (request.uri.path ==
              '/enclient/api/users/admin/custom/page/login/sso/cas') {
            casLoginAttempts++;
            authed = true;
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [
                  'https://vpn.csust.edu.cn/enclient/#accessToken=fresh',
                ],
              },
            );
          }
          if (request.uri.path ==
              '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu') {
            if (!authed) {
              return ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': [
                    CampusVpnSite.auth.uri('/authserver/login').toString(),
                  ],
                },
              );
            }
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [
                  '${CampusVpnSite.card.root}/plat/?ticket=ST-fixture',
                ],
              },
            );
          }
          if (request.uri.path == '${CampusVpnSite.card.root}/plat/') {
            return ResponseBody.fromString('ok', 200);
          }
          return ResponseBody.fromString('ok', 200);
        }
        switch (request.uri.path) {
          case '/charge-app/':
            return ResponseBody.fromString(
              '<script src="./static/js/app.1c82.js"></script>',
              200,
            );
          case '/charge-app/static/js/app.1c82.js':
            return ResponseBody.fromString(
              '"pay"===Uo?(e.headers.Authorization="$chargeHeader","getThirdData")',
              200,
            );
          case '/plat/':
            return ResponseBody.fromString(
              '<script src="/plat/js/app.c311.js"></script>',
              200,
            );
          case '/plat/js/app.c311.js':
            return ResponseBody.fromString(
              '"/berserker-auth/oauth/token" Authorization:"$accessHeader"',
              200,
            );
          case '/berserker-auth/oauth/token':
            return ResponseBody.fromString('{"access_token":"card-tok"}', 200);
          case '/charge/feeitem/getThirdData':
            return ResponseBody.fromString(
              '{"code":200,"map":{"data":[{"name":"16栋A区","value":"471&16栋A区"}]}}',
              200,
            );
        }
        throw StateError('unexpected request: ${request.uri}');
      });
      final store = createLocalCampusController(
        credentials: credentials,
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(store.dispose);
      await store.restore();
      expect(await store.buildings(CampusCardSite.yuntang), [
        (id: '471&16栋A区', label: '16栋A区'),
      ]);
      expect(casLoginAttempts, 1);

      await store.unbind();
      await expectLater(
        store.buildings(CampusCardSite.yuntang),
        throwsA(
          isA<CampusAuthException>().having(
            (e) => e.issue,
            'issue',
            CampusAuthIssue.expired,
          ),
        ),
      );
    },
  );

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
      final summary = HomeDueSummary.from(
        const [],
        now: now,
        campusEntries: [quiz],
      );
      expect(summary.dueToday, 0);
      expect(summary.dueIn3Days, 0);
    },
  );

  test(
    'cold-start schedule refresh and semester switch unwrap parallel expired auth',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
        ),
      );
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
      final adapter = FixtureDioAdapter.request((request) {
        if (request.uri.path ==
            '/enclient/api/users/admin/custom/page/login/sso/cas') {
          renewals++;
          authed = true;
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [
                'https://vpn.csust.edu.cn/enclient/#accessToken=fresh',
              ],
            },
          );
        }
        if (request.uri.path == '/enclient/api/users/info') {
          return ResponseBody.fromString(
            authed ? '{"code":0}' : '{"code":"3010"}',
            200,
          );
        }
        if (request.uri.path.endsWith('/authserver/login')) {
          if (!authed) return ResponseBody.fromString('<html>cas</html>', 200);
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
            },
          );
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
      final store = createLocalCampusController(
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
    },
  );

  test(
    'grade refresh evicts cached breakdown only when a course score changes',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      String gradeRow(String code, String name, String score) =>
          '<tr><td>1</td><td>2026-2027-1</td><td>$code</td><td>$name</td>'
          '<td>必修</td><td>$score</td><td>正常</td><td>初修</td><td>4.0</td>'
          '<td>64</td><td>3.8</td><td>2026-2027-1</td><td>0</td><td>无</td>'
          '<td>无</td><td>正常</td><td></td></tr>';
      var updatedScore = '85';
      final adapter = FixtureDioAdapter.request((request) {
        if (request.uri.path.endsWith('/authserver/login')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
            },
          );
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
      final store = createLocalCampusController(
        credentials: credentials,
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(store.dispose);
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
        ),
      );
      await store.restore();
      expect(await store.refresh(CampusSource.grades), isTrue);
      final entries = store.data(CampusSource.grades)!.entries;
      final mathId = entries.first.id;
      final linearId = entries.last.id;
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          gradeDetails: {
            mathId: const {'期末': '85'},
            linearId: const {'期末': '90'},
          },
          datasets: {
            CampusSource.grades: (
              at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              data: store.data(CampusSource.grades)!,
            ),
          },
        ),
      );
      final reopened = createLocalCampusController(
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
    },
  );

  test(
    'stale concurrent gradeDetail reply does not overwrite after a newer grade refresh',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      String gradeRow(String score) =>
          '<tr><td>1</td><td>2026-2027-1</td><td>C1</td><td>高等数学</td>'
          '<td>必修</td><td><a href="javascript:openWindow(\'/jsxsd/kscj/pscj_list.do?id=1\',700,500)">$score</a></td>'
          '<td>正常</td><td>初修</td><td>4.0</td><td>64</td><td>3.8</td>'
          '<td>2026-2027-1</td><td>0</td><td>无</td><td>无</td><td>正常</td><td></td></tr>';
      var score = '85';
      final detailGate = Completer<void>();
      final adapter = FixtureDioAdapter.request((request) async {
        if (request.uri.path.endsWith('/authserver/login')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [CampusVpnSite.education.uri('/sso.jsp').toString()],
            },
          );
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
      final store = createLocalCampusController(
        credentials: credentials,
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(store.dispose);
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
        ),
      );
      await store.restore();
      expect(await store.refresh(CampusSource.grades), isTrue);
      final mathId = store.data(CampusSource.grades)!.entries.single.id;

      final pendingDetail = store.gradeDetail(mathId);
      score = '95';
      expect(await store.refresh(CampusSource.grades), isTrue);
      detailGate.complete();
      expect(await pendingDetail, isEmpty);
    },
  );

  test(
    'malformed MOOC null/empty total counts preserve previous cached records',
    () async {
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      final existing = CampusDataset(
        entries: [
          CampusEntry(
            id: _id,
            title: '已有网课作业',
            subtitle: '高等数学',
            eventKind: CampusEventKind.mooc,
            endAt: now.add(const Duration(days: 1)),
            details: const {'类别': '作业'},
          ),
        ],
      );
      for (final badPayload in [
        '{"datas":{"hwtList":null,"pageInfo":{"totalCount":3},"courseId":"162"}}',
        '{"datas":{"pageInfo":{"totalCount":null},"courseId":"162"}}',
        '{"datas":{"pageInfo":{"totalCount":""},"courseId":"162"}}',
      ]) {
        await TestStorageSeeder.seedThroughRepositories(
          campusSnapshot: CampusLocalSnapshot(
            epoch: 0,
            owner: AccountIdentity.hash(_student),
            unbindingPending: false,
            showSchedule: true,
            datasets: {
              CampusSource.mooc: (
                at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
                data: existing,
              ),
            },
          ),
        );
        final adapter = FixtureDioAdapter.request((request) {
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
        final store = createLocalCampusController(
          credentials: credentials,
          createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        addTearDown(store.dispose);
        await store.restore();
        expect(await store.refresh(CampusSource.mooc), isFalse);
        expect(store.data(CampusSource.mooc)?.entries.single.title, '已有网课作业');
        expect(store.error(CampusSource.mooc), '校园页面格式异常，已保留上次记录');
      }
    },
  );

  testWidgets('unbound campus routes offer binding in narrow large text', (
    tester,
  ) async {
    TestStorageSeeder.empty();
    final campus = createLocalCampusController(credentials: _Credentials(null));
    addTearDown(campus.dispose);
    await campus.restore();
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      for (final source in [null, ...CampusScreen.paths.keys]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.8)),
              child: child!,
            ),
            home: CampusScreen(controller: campus, source: source),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('绑定校园账号'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
    'bound campus overview renders hero electricity meter and 6 service tiles while schedule renders week grid and bottom sheet',
    (tester) async {
      final scheduleData = CampusDataset(
        semester: '2026-2027-1',
        semesters: const ['2026-2027-1', '2025-2026-2'],
        firstDay: DateTime.utc(
          2026,
          9,
          6,
          16,
        ), // 2026-09-07 Monday 00:00 Beijing
        meetings: const [
          CampusMeeting(
            title: '大学物理B（下）',
            weekday: 2,
            weeks: {1, 2, 13, 14, 15, 16},
            firstPeriod: 1,
            lastPeriod: 2,
            room: '金6-206',
            teacher: '陈老师',
          ),
          CampusMeeting(
            title: '离散结构',
            weekday: 2,
            weeks: {1, 2, 13, 14, 15, 16},
            firstPeriod: 5,
            lastPeriod: 6,
            room: '金1A-401',
            teacher: '李老师',
          ),
        ],
        notes: const ['实验周次以实验室通知为准'],
      );
      const powerData = CampusDataset(
        entries: [
          CampusEntry(id: 'elec-1', title: '东苑15栋 509', subtitle: '288.79 度'),
        ],
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.schedule: (
              at: DateTime.utc(2026, 12, 6, 12, 8),
              data: scheduleData,
            ),
            CampusSource.electricity: (
              at: DateTime.utc(2026, 12, 6, 12, 12),
              data: powerData,
            ),
          },
        ),
      );
      final campus = createLocalCampusController(
        credentials: _Credentials(
          const CampusCredentials(studentId: _student, password: 'fixture'),
        ),
      );
      addTearDown(campus.dispose);
      await campus.restore();

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1. Overview renders hero electricity meter & 6 service tiles.
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(controller: campus),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('东苑15栋 509'), findsOneWidget);
      expect(find.text('288.79'), findsOneWidget);
      expect(find.text('电量充足'), findsOneWidget);
      for (final label in ['课表', '成绩', '考试', '大物实验', '校内网课', '空教室']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);

      // 2. Schedule renders Monday-first week grid with time axis and opens bottom sheet on tap.
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(
            controller: campus,
            source: CampusSource.schedule,
            clock: () =>
                DateTime.utc(2026, 12, 8, 2), // Week 14 Tuesday Beijing
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('周一'), findsOneWidget);
      expect(find.text('周五'), findsOneWidget);
      expect(find.text('08:00'), findsOneWidget);
      expect(find.text('14:00'), findsOneWidget);
      expect(find.text('大学物理B（下）'), findsOneWidget);
      expect(find.text('@金6-206'), findsOneWidget);

      await tester.tap(find.text('大学物理B（下）'));
      await tester.pumpAndSettle();
      expect(find.text('陈老师'), findsOneWidget);
      expect(find.text('金6-206'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'week grid lays out overlapping courses and experiments side-by-side and renders periods 13-14',
    (tester) async {
      final scheduleData = CampusDataset(
        semester: '2026-2027-1',
        semesters: const ['2026-2027-1'],
        firstDay: DateTime.utc(
          2026,
          9,
          6,
          16,
        ), // 2026-09-07 Monday 00:00 Beijing
        meetings: const [
          CampusMeeting(
            title: '重叠课程甲',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'A101',
            teacher: '甲老师',
          ),
          CampusMeeting(
            title: '重叠课程乙',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'B202',
            teacher: '乙老师',
          ),
          CampusMeeting(
            title: '晚间十四节研讨',
            weekday: 3,
            weeks: {14},
            firstPeriod: 13,
            lastPeriod: 14,
            room: 'C303',
            teacher: '丙老师',
          ),
        ],
      );
      final labData = CampusDataset(
        entries: [
          CampusEntry(
            id: 'phy-overlap',
            title: '重叠物理实验',
            subtitle: '实验楼402',
            eventKind: CampusEventKind.phy,
            // Week 14 Tuesday 08:00-09:40 Beijing == 2026-12-08 00:00-01:40 UTC
            startAt: DateTime.utc(2026, 12, 8, 0, 0),
            endAt: DateTime.utc(2026, 12, 8, 1, 40),
          ),
        ],
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.schedule: (
              at: DateTime.utc(2026, 12, 6, 12),
              data: scheduleData,
            ),
            CampusSource.physics: (
              at: DateTime.utc(2026, 12, 6, 12),
              data: labData,
            ),
          },
        ),
      );
      final campus = createLocalCampusController(
        credentials: _Credentials(
          const CampusCredentials(studentId: _student, password: 'fixture'),
        ),
      );
      addTearDown(campus.dispose);
      await campus.restore();

      await tester.binding.setSurfaceSize(const Size(420, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(
            controller: campus,
            source: CampusSource.schedule,
            clock: () => DateTime.utc(2026, 12, 8, 2),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // All three overlapping Tuesday period 1-2 blocks render side-by-side with distinct horizontal bounds.
      final rectA = tester.getRect(find.text('重叠课程甲'));
      final rectB = tester.getRect(find.text('重叠课程乙'));
      final rectLab = tester.getRect(find.text('重叠物理实验'));
      expect(rectA.overlaps(rectB), isFalse);
      expect(rectA.overlaps(rectLab), isFalse);
      expect(rectB.overlaps(rectLab), isFalse);

      // Period 13-14 course is rendered visibly and tappable.
      await tester.scrollUntilVisible(
        find.text('晚间十四节研讨'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('晚间十四节研讨'), findsOneWidget);
      expect(find.text('14'), findsOneWidget);
      await tester.tap(find.text('晚间十四节研讨'));
      await tester.pumpAndSettle();
      expect(find.text('丙老师'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unbound dorm electricity error is shown even before any dorm or cache exists',
    (tester) async {
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
        ),
      );
      final adapter = FixtureDioAdapter.request((request) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        );
      });
      final campus = createLocalCampusController(
        credentials: _Credentials(
          const CampusCredentials(studentId: _student, password: 'fixture'),
        ),
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(campus.dispose);
      await campus.restore();
      expect(await campus.refresh(CampusSource.electricity), isFalse);
      expect(campus.error(CampusSource.electricity), isNotNull);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(controller: campus),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选择宿舍查看电量'), findsOneWidget);
      expect(
        find.text(campus.error(CampusSource.electricity)!),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow 360dp 7-day grid folds 4 overlapping records into a full-width picker so all 4 stay accessible',
    (tester) async {
      final scheduleData = CampusDataset(
        semester: '2026-2027-1',
        semesters: const ['2026-2027-1'],
        firstDay: DateTime.utc(2026, 9, 6, 16),
        meetings: const [
          CampusMeeting(
            title: '窄屏重叠一',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'R1',
            teacher: '王老师',
          ),
          CampusMeeting(
            title: '窄屏重叠二',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'R2',
            teacher: '赵老师',
          ),
          CampusMeeting(
            title: '窄屏重叠三',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'R3',
            teacher: '孙老师',
          ),
          CampusMeeting(
            title: '窄屏重叠四',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: 'R4',
            teacher: '周老师',
          ),
          // Weekend course ensures 7-day mode is active by default.
          CampusMeeting(
            title: '周末选修课',
            weekday: 6,
            weeks: {14},
            firstPeriod: 3,
            lastPeriod: 4,
            room: 'W1',
          ),
        ],
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.schedule: (
              at: DateTime.utc(2026, 12, 6, 12),
              data: scheduleData,
            ),
          },
        ),
      );
      final campus = createLocalCampusController(
        credentials: _Credentials(
          const CampusCredentials(studentId: _student, password: 'fixture'),
        ),
      );
      addTearDown(campus.dispose);
      await campus.restore();

      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(
            controller: campus,
            source: CampusSource.schedule,
            clock: () => DateTime.utc(2026, 12, 8, 2),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('共4项'), findsOneWidget);
      await tester.tap(find.text('共4项'));
      await tester.pumpAndSettle();
      expect(find.text('窄屏重叠一'), findsWidgets);
      expect(find.text('窄屏重叠二'), findsOneWidget);
      expect(find.text('窄屏重叠三'), findsOneWidget);
      expect(find.text('窄屏重叠四'), findsOneWidget);

      await tester.tap(find.text('窄屏重叠四'));
      await tester.pumpAndSettle();
      expect(find.text('周老师'), findsOneWidget);
      expect(find.text('R4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy Sunday-anchored cache migrates weekdays once and week grid aligns Monday 12/7 header & Sunday-first toggle',
    (tester) async {
      // Legacy v2.2/v2.3 payload: no weekdaySchema, Sunday firstDay (2026-09-06),
      // and Monday/Friday courses stored as weekday 2 and 6.
      final legacyPayload = <String, Object?>{
        'entries': const <Object?>[],
        'meetings': [
          const CampusMeeting(
            title: '大学物理B（下）',
            weekday: 2,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: '金6-206',
          ).toJson(),
          const CampusMeeting(
            title: '算法设计与分析实验',
            weekday: 6,
            weeks: {14},
            firstPeriod: 1,
            lastPeriod: 2,
            room: '金12-115',
          ).toJson(),
        ],
        'firstDay': DateTime.utc(2026, 9, 5, 16).millisecondsSinceEpoch,
        'notes': const <String>[],
        'semesters': const ['2026-2027-1'],
        'semester': '2026-2027-1',
      };
      TestStorageSeeder.seedRaw({
        _storage: jsonEncode({
          'owner': AccountIdentity.hash(_student),
          'showSchedule': true,
          'data': {
            'schedule': {
              'at': DateTime.utc(2026, 12, 6, 12, 8).millisecondsSinceEpoch,
              'payload': legacyPayload,
            },
          },
        }),
      });
      final campus = createLocalCampusController(
        credentials: _Credentials(
          const CampusCredentials(studentId: _student, password: 'fixture'),
        ),
      );
      addTearDown(campus.dispose);
      await campus.restore();

      final migrated = campus.data(CampusSource.schedule)!;
      expect(migrated.weekdaySchema, CampusDataset.currentWeekdaySchema);
      expect(
        {for (final m in migrated.meetings) m.title: m.weekday},
        {'大学物理B（下）': DateTime.monday, '算法设计与分析实验': DateTime.friday},
      );
      // Re-decoding serialized v2 payload must NOT shift weekdays a second time.
      final redecoded = CampusDataset.fromJson(
        jsonDecode(jsonEncode(migrated.toJson())) as Map<String, dynamic>,
      );
      expect(
        {for (final m in redecoded.meetings) m.title: m.weekday},
        {'大学物理B（下）': DateTime.monday, '算法设计与分析实验': DateTime.friday},
      );
      // Home nextClass on Monday 2026-12-07 07:30 Beijing finds Monday's 08:00 course.
      expect(
        campus.nextClass(DateTime.utc(2026, 12, 6, 23, 30))?.$1.title,
        '大学物理B（下）',
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(
            controller: campus,
            source: CampusSource.schedule,
            // 2026-12-07 00:26 Beijing (Monday, Week 14)
            clock: () => DateTime.utc(2026, 12, 6, 16, 26),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default Mon-Fri view (no weekend classes after migration): Monday is 12/7 (NOT 12/6).
      expect(find.text('周一–周五'), findsOneWidget);
      expect(find.text('周一'), findsOneWidget);
      expect(find.text('12/7'), findsOneWidget);
      expect(find.text('12/6'), findsNothing);
      expect(find.text('12/11'), findsOneWidget);
      final monLabel = tester.widget<Text>(find.text('周一'));
      final tueLabel = tester.widget<Text>(find.text('周二'));
      expect(
        monLabel.style?.color,
        StudyAssistantTheme.light.extension<JournalPalette>()!.accent,
      );
      expect(
        tueLabel.style?.color,
        StudyAssistantTheme.light.extension<JournalPalette>()!.ink,
      );

      // Toggling weekend shows Sunday-first monotonic dates 12/6..12/12.
      await tester.tap(find.text('周一–周五'));
      await tester.pumpAndSettle();
      expect(find.text('周日–周六'), findsOneWidget);
      expect(find.text('12/6'), findsOneWidget);
      expect(find.text('12/7'), findsOneWidget);
      expect(find.text('12/12'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('12/6')).dx,
        lessThan(tester.getTopLeft(find.text('12/7')).dx),
      );
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'restore decodes datasets only from the authorized header-captured snapshot',
    () async {
      CampusLocalSnapshot buildCampusSnapshot(String account) =>
          CampusLocalSnapshot(
            epoch: 1,
            owner: AccountIdentity.hash(account),
            unbindingPending: false,
            showSchedule: true,
            datasets: <CampusSource, ({DateTime at, CampusDataset data})>{
              CampusSource.grades: (
                at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
                data: CampusDataset(
                  entries: <CampusEntry>[
                    CampusEntry(id: 'test-grade', title: account),
                  ],
                ),
              ),
            },
          );

      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: buildCampusSnapshot('syntheticA'),
      );
      final creds = _PausedCredentials(
        const CampusCredentials(studentId: 'syntheticA', password: 'fixture'),
      );
      final store = createLocalCampusController(credentials: creds);
      addTearDown(store.dispose);

      final restoration = store.restore();
      await creds.entered.future;
      await const SharedPrefsCampusCacheRepository().saveCampusLocalSnapshot(
        buildCampusSnapshot('syntheticB'),
      );
      creds.resume.complete();
      await restoration;

      expect(store.isBound, isTrue);
      expect(
        store.data(CampusSource.grades)?.entries.single.title,
        'syntheticA',
      );
    },
  );

  test(
    'FB-020 cold-start electricity and a late physics probe share one gateway renewal',
    () async {
      final dorm = (
        site: CampusCardSite.yuntang,
        building: (id: 'fixture-building&测试楼', label: '测试楼'),
        room: (id: 'fixture-room&样本室', label: '样本室'),
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 1,
          owner: AccountIdentity.hash(_student),
          unbindingPending: false,
          showSchedule: true,
          dorm: dorm,
          datasets: {
            CampusSource.electricity: (
              at: DateTime.utc(2026, 12, 11, 12, 1),
              data: const CampusDataset(
                entries: [
                  CampusEntry(
                    id: _id,
                    title: '测试楼 样本室',
                    subtitle: '12.00 度',
                    details: {'校区': '云塘'},
                  ),
                ],
              ),
            ),
          },
        ),
      );
      final accessHeader =
          'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
      final chargeHeader =
          'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
      final proxyCas = CampusVpnSite.auth.uri('/authserver/login', {
        'service':
            'https://vpn.csust.edu.cn:443/enclient/api/users/auth/cas/callback',
      });
      final cardLoginPath =
          '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu';
      final ssoRequests = <RequestOptions>[];
      final physicsProbeStarted = Completer<void>();
      final physicsProbeReply = Completer<ResponseBody>();
      final captchaCheckStarted = Completer<void>();
      final captchaCheckReply = Completer<ResponseBody>();
      var casPosts = 0;
      var gatewayProbes = 0;
      final adapter = FixtureDioAdapter.request((request) async {
        final cookie = (request.headers['cookie'] as String?) ?? '';
        if (request.uri.host == CampusHttp.cardHost) {
          switch (request.uri.path) {
            case '/plat/':
              return ResponseBody.fromString(
                '<script src="/plat/js/app.a123.js"></script>',
                200,
              );
            case '/plat/js/app.a123.js':
              return ResponseBody.fromString(
                '"/berserker-auth/oauth/token" Authorization:"$accessHeader"',
                200,
              );
            case '/charge-app/':
              return ResponseBody.fromString(
                '<script src="./static/js/app.99ff.js"></script>',
                200,
              );
            case '/charge-app/static/js/app.99ff.js':
              return ResponseBody.fromString(
                '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
                '"getThirdData"!==t[t.length-1])',
                200,
              );
            case '/berserker-auth/oauth/token':
              return ResponseBody.fromString(
                '{"access_token":"card-tok-1"}',
                200,
              );
            case '/charge/feeitem/getThirdData':
              return ResponseBody.fromString(
                '{"code":200,"map":{"data":{"allAmp":"35.00","usedAmp":"7.25"}}}',
                200,
              );
          }
        }
        if (request.uri.host == CampusHttp.vpnHost) {
          if (request.uri.path == cardLoginPath) {
            if (!cookie.contains('access_token=fresh-gw')) {
              return ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': [
                    'https://vpn.csust.edu.cn/enclient/api/users/sso/login?redirectUrl=card&gate=1',
                  ],
                  'set-cookie': ['GUESTSESSIONID=dirty-guest; Path=/'],
                },
              );
            }
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [
                  '${CampusVpnSite.card.root}/plat/?name=loginTransit&ticket=ST-ok',
                ],
              },
            );
          }
          if (request.uri.path == '/enclient/api/users/sso/login') {
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['https://vpn.csust.edu.cn/enclient/'],
                'set-cookie': [
                  'rurl=https://vpn.csust.edu.cn$cardLoginPath; Path=/',
                  'gate=https://vpn.csust.edu.cn; Path=/',
                ],
              },
            );
          }
          if (request.uri.path == '/enclient/') {
            return ResponseBody.fromString('<html>enclient</html>', 200);
          }
          if (request.uri.path == '${CampusVpnSite.card.root}/plat/') {
            return ResponseBody.fromString('<html>plat</html>', 200);
          }
          if (request.uri.path ==
              '/enclient/api/users/admin/custom/page/login/sso/cas') {
            ssoRequests.add(request);
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [proxyCas.toString()],
              },
            );
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'GET') {
            return ResponseBody.fromString(
              '<form id="pwdFromId"><input name="execution" value="exec-cold">'
              '<input id="pwdEncryptSalt" value="0123456789abcdef"></form>',
              200,
              headers: {
                'set-cookie': ['GUESTSESSIONID=fresh-cas; Path=/'],
              },
            );
          }
          if (request.uri.path ==
              '${CampusVpnSite.auth.root}/authserver/checkNeedCaptcha.htl') {
            captchaCheckStarted.complete();
            return captchaCheckReply.future;
          }
          if (request.uri.path ==
                  '${CampusVpnSite.auth.root}/authserver/login' &&
              request.method == 'POST') {
            casPosts++;
            // The fixture requires the guest session issued for this CAS form.
            if (cookie.contains('rurl=') ||
                cookie.contains('gate=') ||
                !cookie.contains('GUESTSESSIONID=fresh-cas')) {
              return ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': ['https://vpn.csust.edu.cn$cardLoginPath'],
                },
              );
            }
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [
                  'https://vpn.csust.edu.cn/enclient/#/login/wxLoginLoading?accessToken=fresh-gw',
                ],
              },
            );
          }
          if (request.uri.path == '/enclient/api/users/info') {
            if (gatewayProbes++ == 0) {
              physicsProbeStarted.complete();
              return physicsProbeReply.future;
            }
            return ResponseBody.fromString('{"code":0}', 200);
          }
          if (request.uri.path.startsWith('${CampusVpnSite.physics.root}/')) {
            expect(cookie, contains('physics_fixture=keep'));
            final body = switch (request.uri.pathSegments.last) {
              'Index.aspx' => '<html>实验主页</html>',
              'login.aspx' => 'true|',
              'myalltasklist.aspx' =>
                '<table id="gvList"><tr><th>编号</th></tr><tr><td>1</td>'
                    '<td>样本实验</td><td>1</td><td>教师</td><td>地点</td>'
                    '<td>2026-12-11 15:45 - 18:00</td><td>2</td><td>7周</td>'
                    '</tr></table>',
              'GeneralCourseScore.aspx' =>
                '<table id="gvList"><tr><th>编号</th></tr>'
                    '<tr><td>暂无记录</td></tr></table>',
              'choosecourse.aspx' =>
                '<table class="grid"><tr><th>项目名称</th></tr>'
                    '<tr><td>暂无记录</td></tr></table>',
              _ => throw StateError('unexpected physics fixture endpoint'),
            };
            return ResponseBody.fromString(body, 200);
          }
        }
        throw StateError(
          'unexpected request: ${request.method} ${request.uri}',
        );
      });
      final credentials = _Credentials(
        const CampusCredentials(studentId: _student, password: 'fixture'),
      );
      final store = createLocalCampusController(
        credentials: credentials,
        createHttp: () => CampusHttp(dio: Dio()..httpClientAdapter = adapter),
      );
      addTearDown(store.dispose);
      await store.restore();
      expect(store.isBound, isTrue);
      expect(store.dorm, dorm);

      final physics = store.refresh(CampusSource.physics);
      await physicsProbeStarted.future;
      final electricity = store.refresh(CampusSource.electricity);
      await captchaCheckStarted.future;
      physicsProbeReply.complete(
        ResponseBody.fromString(
          '{"code":"3010"}',
          200,
          headers: {
            'set-cookie': [
              'GUESTSESSIONID=late-guest; Path=/',
              'rurl=late-redirect; Path=/',
              'physics_fixture=keep; Path=${CampusVpnSite.physics.root}',
            ],
          },
        ),
      );
      // Drain the released probe and let physics reach the shared flight.
      await Future<void>.delayed(Duration.zero);
      captchaCheckReply.complete(
        ResponseBody.fromString('{"isNeed":false}', 200),
      );
      final ok = await electricity;
      expect(
        ok,
        isTrue,
        reason: 'error=${store.error(CampusSource.electricity)}',
      );
      expect(store.error(CampusSource.electricity), isNull);
      expect(
        store.data(CampusSource.electricity)?.entries.single.subtitle,
        '27.75 度',
      );
      expect(
        await physics,
        isTrue,
        reason: '${store.error(CampusSource.physics)}',
      );
      expect(store.data(CampusSource.physics)?.entries.single.title, '样本实验');
      expect(casPosts, 1);
      expect(ssoRequests, hasLength(1));
      final ssoCookie = (ssoRequests.single.headers['cookie'] as String?) ?? '';
      expect(ssoCookie, isNot(contains('GUESTSESSIONID=dirty-guest')));
      expect(ssoCookie, isNot(contains('rurl=')));
      expect(ssoCookie, isNot(contains('gate=')));
    },
  );
}
