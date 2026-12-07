import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campus_client/campus_client.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;
import 'package:journal_core/journal_core.dart';
import 'package:test/test.dart';

File _csustFixture(String filename) {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    final direct = File('${dir.path}/test/fixtures/csust/$filename');
    if (direct.existsSync()) return direct;
    final fromWs = File(
      '${dir.path}/packages/campus_client/test/fixtures/csust/$filename',
    );
    if (fromWs.existsSync()) return fromWs;
    final fromRepo = File(
      '${dir.path}/study_assistant-1.1.0/packages/campus_client/test/fixtures/csust/$filename',
    );
    if (fromRepo.existsSync()) return fromRepo;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Unable to locate CSUST fixture $filename from ${Directory.current.path}',
  );
}

String _readFixture(String filename) =>
    _csustFixture(filename).readAsStringSync();

class _FixtureRoutingAdapter implements HttpClientAdapter {
  _FixtureRoutingAdapter(this._handler);
  final ResponseBody Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => _handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CSUST sanitized offline fixtures', () {
    test(
      'Monday-start calendar and timetable parse weekdays, multi-course cells, semesters, and notes',
      () {
        final timetable = html.parse(
          _readFixture('timetable_monday_start.html'),
        );
        final calendar = html.parse(_readFixture('calendar_monday_start.html'));
        final dataset = CampusEducationApi.readSchedule(timetable, calendar);

        // First day is 2026-09-07 00:00+08:00 (Monday) -> 2026-09-06T16:00:00Z.
        expect(dataset.firstDay, DateTime.utc(2026, 9, 6, 16));
        expect(
          BeijingTime.wallClock(dataset.firstDay!).weekday,
          DateTime.monday,
        );
        expect(dataset.semester, '2026-2027-1');
        expect(dataset.semesters, containsAll(['2025-2026-2', '2026-2027-1']));
        expect(dataset.notes, ['国庆调课按教务处通知执行', '实验课另行排期']);

        final byTitle = {for (final m in dataset.meetings) m.title: m};
        expect(byTitle.keys, {'高等数学A(上)', '算法竞赛专题', '数据结构与算法', '周日工程研讨'});
        expect(byTitle['高等数学A(上)']!.weekday, DateTime.monday);
        expect(byTitle['高等数学A(上)']!.weeks, {for (var w = 1; w <= 16; w++) w});
        expect(byTitle['高等数学A(上)']!.teacher, '王样例');
        expect(byTitle['高等数学A(上)']!.room, '云塘综教A101');
        expect(byTitle['算法竞赛专题']!.weekday, DateTime.monday);
        expect(byTitle['算法竞赛专题']!.weeks, {2, 4, 6, 8});
        expect(byTitle['数据结构与算法']!.weekday, DateTime.wednesday);
        expect(byTitle['数据结构与算法']!.firstPeriod, 1);
        expect(byTitle['数据结构与算法']!.lastPeriod, 4);
        expect(byTitle['数据结构与算法']!.weeks, {1, 3, 5, 7, 9, 11, 13, 15});
        expect(byTitle['周日工程研讨']!.weekday, DateTime.sunday);
        expect(byTitle['周日工程研讨']!.weeks, {3, 5, 7});
        expect(byTitle['周日工程研讨']!.firstPeriod, 9);
        expect(byTitle['周日工程研讨']!.lastPeriod, 10);
      },
    );

    test(
      'Sunday-start calendar and timetable anchor 1be8fa89 anti-shift contract with and without header row',
      () {
        final timetableHtml = _readFixture('timetable_sunday_start.html');
        final calendar = html.parse(_readFixture('calendar_sunday_start.html'));
        final dataset = CampusEducationApi.readSchedule(
          html.parse(timetableHtml),
          calendar,
        );

        // First day is 2026-09-06 00:00+08:00 (Sunday) -> 2026-09-05T16:00:00Z.
        expect(dataset.firstDay, DateTime.utc(2026, 9, 5, 16));
        expect(
          BeijingTime.wallClock(dataset.firstDay!).weekday,
          DateTime.sunday,
        );
        expect(dataset.notes, ['周日首列与校历首日一致', '双周课程第2周起开课']);

        final expectedWeekdays = {
          '周日通识选修': DateTime.sunday,
          '大学物理B(二)': DateTime.monday,
          '离散数学': DateTime.wednesday,
          '计算机组成原理': DateTime.friday,
          '晚间创新实践': DateTime.saturday,
        };
        expect({
          for (final m in dataset.meetings) m.title: m.weekday,
        }, expectedWeekdays);
        final evening = dataset.meetings.singleWhere(
          (m) => m.title == '晚间创新实践',
        );
        expect(evening.firstPeriod, 11);
        expect(evening.lastPeriod, 12);

        // Fallback when weekday header labels are stripped: Sunday-start calendar
        // must still keep Sunday in column 0 without shifting by 1 day.
        final headerlessDoc = html.parse(timetableHtml);
        headerlessDoc.querySelector('#kbtable tr')?.remove();
        final fallbackDataset = CampusEducationApi.readSchedule(
          headerlessDoc,
          calendar,
        );
        expect({
          for (final m in fallbackDataset.meetings) m.title: m.weekday,
        }, expectedWeekdays);
      },
    );

    test(
      'grades list and usual-score detail fixtures parse end-to-end offline',
      () async {
        final gradesHtml = _readFixture('grades_list.html');
        final detailHtml = _readFixture('grade_usual_detail.html');
        final eduRoot = CampusVpnSite.education.root;
        final adapter = _FixtureRoutingAdapter((request) {
          if (request.uri.path ==
              '${CampusVpnSite.auth.root}/authserver/login') {
            return ResponseBody.fromString(
              'ok',
              302,
              headers: {
                'location': [
                  CampusVpnSite.education.uri('/sso.jsp').toString(),
                ],
              },
            );
          }
          if (request.uri.path == '$eduRoot/sso.jsp') {
            return ResponseBody.fromString('ok', 200);
          }
          if (request.uri.path == '$eduRoot/jsxsd/kscj/cjcx_list') {
            return ResponseBody.fromString(gradesHtml, 200);
          }
          if (request.uri.path == '$eduRoot/jsxsd/kscj/pscj_list.do') {
            expect(request.uri.queryParameters['jx0404id'], 'SYNTH001');
            expect(request.uri.queryParameters['cj0708id'], '101');
            return ResponseBody.fromString(detailHtml, 200);
          }
          throw StateError('Unexpected education request: ${request.uri}');
        });

        final api = CampusEducationApi(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        final grades = await api.grades(semester: '2025-2026-2');
        expect(grades.entries, hasLength(2));

        final ds = grades.entries.first;
        expect(ds.title, '数据结构');
        expect(ds.subtitle, '92');
        expect(ds.details, {
          '学期': '2025-2026-2',
          '学分': '4.0',
          '绩点': '4.2',
          '成绩类型': '正常考试',
        });
        expect(api.hasGradeDetailLink(ds.id), isTrue);

        final pe = grades.entries[1];
        expect(pe.title, '大学体育(二)');
        expect(pe.subtitle, '良好');
        expect(api.hasGradeDetailLink(pe.id), isFalse);
        expect(await api.gradeDetail(pe.id), isEmpty);

        final usualDetail = await api.gradeDetail(ds.id);
        expect(usualDetail, {
          '平时成绩': '96',
          '平时成绩比例': '30%',
          '期中成绩': '88',
          '期中成绩比例': '10%',
          '期末成绩': '91',
          '期末成绩比例': '60%',
          '总成绩': '92',
        });
      },
    );

    test(
      'physics lab schedule, scores, and readonly choices fixtures parse offline',
      () async {
        final scheduleHtml = _readFixture('physics_schedule.html');
        final scoresHtml = _readFixture('physics_scores.html');
        final choicesHtml = _readFixture('physics_choices.html');

        final adapter = _FixtureRoutingAdapter((request) {
          final last = request.uri.pathSegments.last;
          final body = switch (last) {
            'info' => '{"code":0,"data":{"name":"fixture"}}',
            'Index.aspx' => '<html>实验主页</html>',
            'login.aspx' => 'true|',
            'myalltasklist.aspx' => scheduleHtml,
            'GeneralCourseScore.aspx' => scoresHtml,
            'choosecourse.aspx' => choicesHtml,
            _ => throw StateError('Unexpected physics request: ${request.uri}'),
          };
          return ResponseBody.fromString(body, 200);
        });

        final api = CampusPhysicsApi(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        final dataset = await api.read(
          const CampusCredentials(studentId: 'fixture01', password: 'fixture'),
          reconnectGateway: () async => fail('unexpected gateway reconnect'),
        );

        expect(dataset.notes, ['当前课程应选：6 已选：4']);
        final schedules = dataset.entries
            .where((e) => e.details['类别'] == '实验安排')
            .toList();
        final scores = dataset.entries
            .where((e) => e.details['类别'] == '实验成绩')
            .toList();
        final choices = dataset.entries
            .where((e) => e.details['类别'] == '可选项目')
            .toList();

        expect(schedules.map((e) => e.title), ['声速测量', '迈克耳孙干涉仪']);
        expect(schedules.first.startAt, DateTime.utc(2026, 10, 14, 6));
        expect(schedules.first.endAt, DateTime.utc(2026, 10, 14, 8));
        expect(schedules[1].startAt, DateTime.utc(2026, 10, 21, 7, 45));
        expect(schedules[1].endAt, DateTime.utc(2026, 10, 21, 10));

        expect(scores, hasLength(1));
        expect(scores.single.title, '惠斯通电桥测电阻');
        expect(scores.single.subtitle, '88');
        expect(scores.single.details['报告'], '36');

        expect(choices.map((e) => e.title), ['光电效应测普朗克常量', '密立根油滴实验']);
        expect(choices.first.subtitle, '2 · 余量 8');
      },
    );

    test(
      'electricity buildings and balance JSON fixtures parse cleanly offline',
      () async {
        final balanceJson =
            jsonDecode(_readFixture('electricity_balance.json'))
                as Map<String, dynamic>;
        expect(
          CampusCardApi.readElectricity(balanceJson),
          closeTo(86.25, .001),
        );

        final buildingsRaw = _readFixture('electricity_buildings.json');
        final balanceRaw = _readFixture('electricity_balance.json');
        final accessHeader =
            'Basic ${base64Encode(utf8.encode('fixture-oauth'))}';
        final chargeHeader =
            'Basic ${base64Encode(utf8.encode('fixture-electricity'))}';
        final adapter = _FixtureRoutingAdapter((request) {
          if (request.uri.host == CampusHttp.vpnHost &&
              request.uri.path ==
                  '${CampusVpnSite.card.root}/berserker-auth/cas/login/wisedu') {
            return ResponseBody.fromString(
              'ok',
              302,
              headers: {
                'location': [
                  '${CampusVpnSite.card.root}/plat/?ticket=ST-synth',
                ],
              },
            );
          }
          if (request.uri.host == CampusHttp.vpnHost &&
              request.uri.path == '${CampusVpnSite.card.root}/plat/') {
            return ResponseBody.fromString('ok', 200);
          }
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
                '<script src="./static/js/app.1c8252c4.js"></script>',
                200,
              );
            case '/charge-app/static/js/app.1c8252c4.js':
              return ResponseBody.fromString(
                '"pay"===Uo?(e.headers.Authorization="$chargeHeader",'
                '"getThirdData"!==t[t.length-1])',
                200,
              );
            case '/berserker-auth/oauth/token':
              return ResponseBody.fromString(
                '{"access_token":"synth-tok"}',
                200,
              );
            case '/charge/feeitem/getThirdData':
              final form = request.data as Map;
              if (form['level'] == '1') {
                return ResponseBody.fromString(buildingsRaw, 200);
              }
              return ResponseBody.fromString(balanceRaw, 200);
          }
          throw StateError('Unexpected card request: ${request.uri}');
        });

        final card = CampusCardApi(
          CampusHttp(dio: Dio()..httpClientAdapter = adapter),
        );
        final buildings = await card.buildings(CampusCardSite.yuntang);
        expect(buildings, [
          (id: '471&16栋A区', label: '云塘16栋A区'),
          (id: '472&17栋B区', label: '云塘17栋B区'),
        ]);
        final dataset = await card.electricity((
          site: CampusCardSite.yuntang,
          building: buildings.first,
          room: (id: '40010&A201', label: 'A201'),
        ));
        expect(dataset.entries.single.title, '云塘16栋A区 A201');
        expect(dataset.entries.single.subtitle, '86.25 度');
      },
    );
  });
}
