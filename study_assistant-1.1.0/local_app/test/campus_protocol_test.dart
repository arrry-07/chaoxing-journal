import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:campus_client/campus_client.dart';
import 'package:journal_core/journal_core.dart';

void main() {
  test(
    'timetable expands odd weeks and derives term start from school calendar',
    () {
      final schedule = parse('''
      <table id="kbtable"><tr><th>星期</th></tr><tr>
      <td><div class="kbcontent">离散数学<br><font title="周次(节次)">1-6(单周)[01-02-03-04节]</font>
      <font title="教室">云塘 A101</font></div></td>
      <td></td><td></td><td></td><td></td><td></td><td></td></tr>
      <tr><th>备注</th><td>期末调课；实验另行通知</td></tr></table>''');
      final calendar = parse('''
      <table id="kbtable"><tr><th>周</th></tr><tr><td>一</td></tr>
      <tr><td>二</td><td title="2026年09月13"></td></tr></table>''');
      final dataset = CampusEducationApi.readSchedule(schedule, calendar);
      expect(dataset.firstDay, DateTime.utc(2026, 9, 5, 16));
      expect(dataset.meetings.single.weeks, {1, 3, 5});
      expect(dataset.meetings.single.lastPeriod, 4);
      expect(dataset.notes, ['期末调课', '实验另行通知']);
    },
  );

  test(
    'timetable maps weekday columns from table headers for both Sunday-first and Monday-first grids',
    () {
      final sundayCalendar = parse('''
      <table id="kbtable"><tr><th>周</th></tr><tr><td>一</td></tr>
      <tr><td>二</td><td title="2026年09月13"></td></tr></table>''');
      final sundayTimetable = parse('''
      <table id="kbtable">
        <tr><th>节次</th><th>星期日</th><th>星期一</th><th>星期二</th><th>星期三</th><th>星期四</th><th>星期五</th><th>星期六</th></tr>
        <tr>
          <th>第一大节</th>
          <td><div class="kbcontent">周日选修<br><font title="周次(节次)">14(周)[01-02节]</font></div></td>
          <td><div class="kbcontent">大学物理B<br><font title="周次(节次)">14(周)[01-02节]</font></div></td>
          <td></td>
          <td></td>
          <td></td>
          <td><div class="kbcontent">算法实验<br><font title="周次(节次)">14(周)[01-02节]</font></div></td>
          <td></td>
        </tr>
      </table>''');
      final sunDataset = CampusEducationApi.readSchedule(
        sundayTimetable,
        sundayCalendar,
      );
      expect(
        {for (final m in sunDataset.meetings) m.title: m.weekday},
        {
          '周日选修': DateTime.sunday,
          '大学物理B': DateTime.monday,
          '算法实验': DateTime.friday,
        },
      );

      final mondayCalendar = parse('''
      <table id="kbtable"><tr><th>周</th></tr><tr><td>一</td></tr>
      <tr><td>二</td><td title="2026年09月14"></td></tr></table>''');
      final mondayTimetable = parse('''
      <table id="kbtable">
        <tr><th>节次</th><th>星期一</th><th>星期二</th><th>星期三</th><th>星期四</th><th>星期五</th><th>星期六</th><th>星期日</th></tr>
        <tr>
          <th>第一大节</th>
          <td><div class="kbcontent">周一高数<br><font title="周次(节次)">14(周)[01-02节]</font></div></td>
          <td></td><td></td><td></td><td></td><td></td>
          <td><div class="kbcontent">周日研讨<br><font title="周次(节次)">14(周)[01-02节]</font></div></td>
        </tr>
      </table>''');
      final monDataset = CampusEducationApi.readSchedule(
        mondayTimetable,
        mondayCalendar,
      );
      expect(
        {for (final m in monDataset.meetings) m.title: m.weekday},
        {'周一高数': DateTime.monday, '周日研讨': DateTime.sunday},
      );
    },
  );

  test('exam times use Beijing time and reject malformed table rows', () {
    const exam = '''
      <table id="dataList"><tr><th>序号</th></tr>
      <tr><td>1</td><td>云塘</td><td>期末</td><td>ABC</td><td>高等数学</td><td>教师</td>
      <td>2026-12-12 09:00~11:00</td><td>A101</td><td>12</td><td>sample</td><td></td></tr></table>''';
    final result = CampusEducationApi.readExams(
      parse(exam),
      '2026-2027-1',
    ).entries.single;
    expect(result.startAt, DateTime.utc(2026, 12, 12, 1));
    expect(result.endAt, DateTime.utc(2026, 12, 12, 3));
    expect(result.deepLinkId, matches(r'^c:exam:[0-9a-f]{32}$'));
    expect(
      () => CampusEducationApi.readExams(
        parse(exam.replaceFirst('<td>12</td>', '')),
        '2026-2027-1',
      ),
      throwsA(isA<CampusRequestException>()),
    );
  });

  test('GBK course list reads only numeric IDs from rewritten JavaScript', () {
    const source = '''<script id="vpn_rewrite_js">fixture</script>
      <table id="table2"><tr><th>课号</th></tr>
      <tr><td>01</td><td><a onclick="vpn_rewrite_js('courseId=162')">高等数学</a></td>
      <td>理学院</td><td>教师</td></tr></table>''';
    final page = CampusHttpPage(
      Uri.https(CampusHttp.vpnHost),
      200,
      Uint8List.fromList(gbk.encode(source)),
    );
    final document = campusDocument(page, gbkPage: true);
    expect(document.querySelector('script'), isNull);
    expect(CampusMoocApi.readCourses(document), {'162': '高等数学'});
    final broken = CampusHttpPage(page.uri, 200, Uint8List.fromList([0x81]));
    expect(campusText(broken, gbkPage: true), contains('�'));
  });

  test(
    'campus MOOC preserves separate due and start times and submitted status',
    () {
      final homework = CampusMoocApi.readAssignments(
        {
          'datas': {
            'hwtList': [
              {
                'id': 11,
                'title': '课后作业',
                'deadLine': '2026-12-06 23:59',
                'startDateTime': '2026-12-03 08:20',
                'answerStatus': 'submitted',
              },
            ],
          },
        },
        '162',
        '高等数学',
      ).single;
      expect(homework.completed, isTrue);
      expect(homework.alertAt, DateTime.utc(2026, 12, 6, 15, 59));
      expect(homework.startAt, DateTime.utc(2026, 12, 3, 0, 20));
    },
  );

  test('MOOC open homework is pending without a deadline', () {
    for (final state in [0, '0', false, null]) {
      final item = CampusMoocApi.readAssignments(
        {
          'datas': {
            'hwtList': [
              {
                'id': 11,
                'title': '开放作业',
                'startDateTime': '2026-12-03 08:20',
                'answerStatus': state,
              },
            ],
          },
        },
        '162',
        '高等数学',
      ).single;
      expect(item.alertAt, isNull);
      expect(item.completed, isFalse);
    }
  });

  test(
    'MOOC treats omitted hwtList on empty pageInfo as empty and rejects positive total without list',
    () {
      expect(
        CampusMoocApi.readAssignments(
          {
            'datas': {
              'pageInfo': {'totalCount': 0},
              'courseId': '72839',
            },
          },
          '72839',
          '空作业课',
        ),
        isEmpty,
      );
      expect(
        CampusMoocApi.readAssignments(
          {
            'datas': {'pageInfo': <String, dynamic>{}, 'courseId': '72839'},
          },
          '72839',
          '空作业课',
        ),
        isEmpty,
      );
      for (final malformed in [
        {
          'datas': {
            'pageInfo': {'totalCount': 3},
            'courseId': '72839',
          },
        },
        {
          'datas': {
            'hwtList': null,
            'pageInfo': {'totalCount': 3},
            'courseId': '72839',
          },
        },
        {
          'datas': {
            'pageInfo': {'totalCount': -1},
            'courseId': '72839',
          },
        },
        {
          'datas': {
            'pageInfo': {'totalCount': 'invalid'},
            'courseId': '72839',
          },
        },
        {
          'datas': {
            'pageInfo': {'totalCount': null},
            'courseId': '72839',
          },
        },
        {
          'datas': {
            'pageInfo': {'totalCount': ''},
            'courseId': '72839',
          },
        },
      ]) {
        expect(
          () => CampusMoocApi.readAssignments(malformed, '72839', '异常课'),
          throwsA(isA<CampusRequestException>()),
        );
      }
    },
  );

  test(
    'experiment sections keep their schedule, grade and readonly choices',
    () {
      final data = CampusPhysicsApi.makeDataset(
        [
          [
            '12',
            '声速测量',
            '2',
            '教师',
            '实训楼',
            '2026-12-08 13:00~2026-12-08 15:00',
            '2',
            '第14周',
          ],
        ],
        [
          ['01', '大学物理实验', '电桥', '20', '30', '35', '85'],
        ],
        [
          ['1', '光电效应', '余量 6'],
        ],
      );
      expect(data.entries.first.alertAt, DateTime.utc(2026, 12, 8, 5));
      expect(data.entries[1].details['报告'], '35');
      expect(data.entries[2].subtitle, '余量 6');
    },
  );

  test('electricity subtracts meter use and rejects a nonfinite reading', () {
    Map<String, dynamic> fixture(String total) => {
      'map': {
        'data': {'allAmp': total, 'usedAmp': '14.2'},
      },
    };
    expect(CampusCardApi.readElectricity(fixture('40.5')), closeTo(26.3, .001));
    expect(
      CampusCardApi.readClientAuthorization(
        'const unrelated="Basic Zml4dHVyZQ=="; const endpoint="/berserker-auth/oauth/token";'
        ' const headers={Authorization:"Basic Zml4dHVyZS1jbGllbnQ="};',
      ),
      'Basic Zml4dHVyZS1jbGllbnQ=',
    );
    expect(
      CampusCardApi.readChargeAuthorization(
        '"pay"===Uo?(e.headers.Authorization="Basic Zml4dHVyZS1jaGFyZ2U=",'
        'e.headers["synjones-auth"]="bearer "+s,"getThirdData"!==t[t.length-1]'
        '||(e.headers["Content-Type"]="application/x-www-form-urlencoded"))'
        ':"attendance"===Uo?(e.headers.Authorization="Basic dW5yZWxhdGVkLWF1dGg=")'
        ':"mobile-app"===Uo?(e.headers.Authorization="Basic Zml4dHVyZS1jaGFyZ2U=",'
        'e.headers.Authorization="Basic dW5yZWxhdGVkLWF1dGg=")',
      ),
      'Basic Zml4dHVyZS1jaGFyZ2U=',
    );
    expect(
      () => CampusCardApi.readChargeAuthorization(
        '"attendance"===Uo?(e.headers.Authorization="Basic dW5yZWxhdGVkLWF1dGg=")',
      ),
      throwsA(
        isA<CampusRequestException>().having(
          (e) => e.code,
          'code',
          CampusRequestFailure.configuration,
        ),
      ),
    );
    expect(
      () => CampusCardApi.readChargeAuthorization(
        '"pay"===Uo?(e.headers.Authorization="Basic Zml4dHVyZTE=",'
        'e.headers.Authorization="Basic Zml4dHVyZTI=","getThirdData")',
      ),
      throwsA(
        isA<CampusRequestException>().having(
          (e) => e.code,
          'code',
          CampusRequestFailure.malformed,
        ),
      ),
    );
    expect(
      () => CampusCardApi.readElectricity(fixture('NaN')),
      throwsA(isA<CampusRequestException>()),
    );
  });

  test(
    'campus diagnostic protects URL parameters, Location and auth headers',
    () {
      final text = PrivacyRedactor.redactText(
        'Location: /enclient/#accessToken=fixture-nonce\n'
        'Set-Cookie: access_token=fixture-cookie\n'
        'Authorization: Basic fixture-auth\n'
        'https://authserver.csust.edu.cn/authserver/login?ticket=fixture-ticket',
      );
      expect(text, isNot(contains('fixture-')));
    },
  );
}
