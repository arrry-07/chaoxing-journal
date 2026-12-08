import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'package:journal_core/journal_core.dart';
import 'campus_auth.dart';
import 'campus_http.dart';
import 'campus_markup.dart';
import 'campus_time.dart';

class CampusEducationApi {
  CampusEducationApi(this.http);
  final CampusHttp http;
  static const _site = CampusVpnSite.education;
  static const _malformed = CampusRequestException(
    CampusRequestFailure.malformed,
  );
  final _gradeDetails = <String, Uri>{};
  Future<void>? _session;

  bool hasGradeDetailLink(String id) => _gradeDetails.containsKey(id);

  Future<void> _connect() => _session ??= () async {
    try {
      await http.request(_site.uri('/sso.jsp'));
      final page = await http.request(
        CampusVpnSite.auth.uri('/authserver/login', {
          'service': 'http://xk.csust.edu.cn/sso.jsp',
        }),
      );
      if (page.uri.host != CampusHttp.vpnHost ||
          !page.uri.path.startsWith('${_site.root}/') ||
          page.status >= 400) {
        throw const CampusAuthException(CampusAuthIssue.expired);
      }
    } catch (_) {
      _session = null;
      rethrow;
    }
  }();

  Future<Document> _document(String path, {Map<String, String>? form}) async {
    await _connect();
    final page = await http.request(_site.uri(path), form: form);
    if (page.uri.host != CampusHttp.vpnHost ||
        !page.uri.path.startsWith('${_site.root}/') ||
        page.status == 401 ||
        page.status == 403) {
      _session = null;
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    return campusDocument(page);
  }

  Future<CampusDataset> schedule({String semester = ''}) async {
    final results = await campusWaitBoth(
      _document('/jsxsd/xskb/xskb_list.do', form: {'xnxq01id': semester}),
      _document('/jsxsd/jxzl/jxzl_query', form: {'xnxq01id': semester}),
    );
    return readSchedule(results.$1, results.$2);
  }

  static CampusDataset readSchedule(Document timetable, Document calendar) {
    final table = timetable.querySelector('#kbtable');
    final calendarRows = calendar
        .querySelector('#kbtable')
        ?.querySelectorAll('tr');
    if (table == null || calendarRows == null || calendarRows.length < 3) {
      throw _malformed;
    }
    final calendarCells = calendarRows[2].querySelectorAll('td');
    final secondWeek = calendarCells.length > 1
        ? calendarCells[1].attributes['title']
        : null;
    if (secondWeek == null) throw _malformed;
    final firstDay = campusInstant(
      secondWeek,
    ).subtract(const Duration(days: 7));
    final calendarStartsSunday =
        BeijingTime.wallClock(firstDay).weekday == DateTime.sunday;
    final columnWeekdays = _timetableColumnWeekdays(
      table,
      calendarStartsSunday: calendarStartsSunday,
    );
    final items = <CampusMeeting>[];
    final notes = <String>[];
    final format = RegExp(
      r'^([\d,，\-–\s]+)\s*[(（](周|单周|双周)[)）]\s*\[?(\d+(?:-\d+)*)(?:节\]?|\]节?)?$',
    );
    for (final row in table.querySelectorAll('tr')) {
      final cells = row.children
          .where((node) => node.localName == 'td')
          .toList();
      if (row.querySelector('th')?.text.contains('备注') ?? false) {
        notes.addAll(
          cells
              .expand((cell) => cell.text.split(RegExp('[；;]')))
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty),
        );
        continue;
      }
      if (cells.isEmpty) continue;
      if (cells.length != 7) throw _malformed;
      for (var column = 0; column < 7; column++) {
        final weekday = columnWeekdays[column];
        final block = cells[column].querySelector('.kbcontent');
        if (block == null || block.text.trim().isEmpty) continue;
        for (final markup in block.innerHtml.split(RegExp(r'-{10,}'))) {
          final section = html.parseFragment(markup);
          final time = section.querySelector('[title="周次(节次)"]')?.text.trim();
          final parsed = time == null ? null : format.firstMatch(time);
          final name = section.nodes
              .whereType<Text>()
              .map((node) => node.text.trim())
              .where((text) => text.isNotEmpty)
              .firstOrNull;
          if (name == null &&
              time == null &&
              section.text?.trim().isEmpty != false) {
            continue;
          }
          if (name == null || parsed == null) throw _malformed;
          final periods = parsed[3]!.split('-').map(int.parse).toList();
          final start = periods.first;
          final end = periods.last;
          if (start < 1 ||
              end > 16 ||
              List.generate(
                periods.length - 1,
                (i) => i,
              ).any((i) => periods[i] >= periods[i + 1])) {
            throw _malformed;
          }
          items.add(
            CampusMeeting(
              title: name,
              weekday: weekday,
              weeks: campusWeeks(parsed[1]!, parity: parsed[2]!),
              firstPeriod: start,
              lastPeriod: end,
              room: section.querySelector('[title="教室"]')?.text.trim() ?? '',
              teacher: section.querySelector('[title="老师"]')?.text.trim() ?? '',
            ),
          );
        }
      }
    }
    final options = timetable.querySelectorAll('#xnxq01id option');
    String semesterValue(Element option) =>
        (option.attributes['value'] ?? option.text).trim();
    final validSemester = RegExp(r'^\d{4}-\d{4}-[123]$');
    final semesters = options.map(semesterValue).where(validSemester.hasMatch);
    final selected = options
        .where((option) => option.attributes.containsKey('selected'))
        .map(semesterValue)
        .where(validSemester.hasMatch)
        .firstOrNull;
    return CampusDataset(
      meetings: items,
      firstDay: firstDay,
      notes: notes,
      semesters: semesters.toSet().toList(),
      semester: selected,
    );
  }

  Future<CampusDataset> exams({String? semester}) async {
    if (semester == null) {
      final selector = (await _document(
        '/jsxsd/xsks/xsksap_query',
      )).querySelector('#xnxqid option[selected]');
      semester = selector?.attributes['value'] ?? selector?.text.trim();
      if (semester == null || semester.isEmpty) throw _malformed;
    }
    final document = await _document(
      '/jsxsd/xsks/xsksap_list',
      form: {'xnxqid': semester, 'xqlbmc': '', 'xqlb': ''},
    );
    return readExams(document, semester);
  }

  static CampusDataset readExams(Document document, String semester) {
    final entries = <CampusEntry>[];
    final seen = <String>{};
    for (final row in campusTable(document, '#dataList', columns: 11)) {
      final values = row.map((element) => element.text.trim()).toList();
      final time = campusInterval(values[6]);
      final id = _id([
        semester,
        values[2],
        values[3],
        time.start.toIso8601String(),
      ]);
      if (values[4].isEmpty || !seen.add(id)) throw _malformed;
      entries.add(
        CampusEntry(
          id: id,
          title: values[4],
          subtitle: values[7],
          details: {
            '校区': values[1],
            '座位': values[8],
            '准考证号': values[9],
            '备注': values[10],
          },
          startAt: time.start,
          endAt: time.end,
          eventKind: CampusEventKind.exam,
        ),
      );
    }
    return CampusDataset(entries: entries);
  }

  Future<CampusDataset> grades({String semester = ''}) async {
    final document = await _document(
      '/jsxsd/kscj/cjcx_list',
      form: {
        'kksj': semester,
        'kcxz': '',
        'kcmc': '',
        'xsfs': 'max',
        'fxkc': '0',
      },
    );
    final details = <String, Uri>{};
    final entries = <CampusEntry>[];
    for (final row in campusTable(document, '#dataList', columns: 17)) {
      final values = row.map((element) => element.text.trim()).toList();
      final id = _id([values[1], values[2], values[4], values[6]]);
      if (values[3].isEmpty || values[5].isEmpty) throw _malformed;
      final href = row[5].querySelector('a')?.attributes['href'];
      final embedded = href == null
          ? null
          : RegExp(
                  r"""openWindow\(\s*['"](/jsxsd/[^'"]+)""",
                ).firstMatch(href)?[1] ??
                href;
      if (embedded != null && embedded.startsWith('/jsxsd/kscj/')) {
        final link = Uri.tryParse(embedded);
        if (link != null && !link.hasAuthority) {
          details[id] = _site.uri(link.path, link.queryParameters);
        }
      }
      entries.add(
        CampusEntry(
          id: id,
          title: values[3],
          subtitle: values[5],
          details: {
            '学期': values[1],
            '学分': values[8],
            '绩点': values[10],
            '成绩类型': values[7],
          },
        ),
      );
    }
    _gradeDetails
      ..clear()
      ..addAll(details);
    return CampusDataset(entries: entries);
  }

  Future<Map<String, String>> gradeDetail(String id) async {
    final link = _gradeDetails[id];
    if (link == null) return const {};
    await _connect();
    final page = await http.request(link);
    if (page.uri.host != CampusHttp.vpnHost ||
        !page.uri.path.startsWith('${_site.root}/') ||
        page.status == 401 ||
        page.status == 403) {
      _session = null;
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    final rows = campusDocument(
      page,
    ).querySelector('#dataList')?.querySelectorAll('tr');
    if (rows == null || rows.length < 2) throw _malformed;
    final headings = rows[0].querySelectorAll('th');
    final values = rows[1].querySelectorAll('td');
    if (headings.length != values.length || values.length < 4) throw _malformed;
    return {
      for (var i = 1; i < values.length; i++)
        headings[i].text.trim(): values[i].text.trim(),
    };
  }

  Future<CampusDataset> classrooms({
    required int week,
    required int weekday,
    required int firstPeriod,
    required int lastPeriod,
    String campus = '',
  }) async {
    if (week < 1 ||
        week > 30 ||
        weekday < 1 ||
        weekday > 7 ||
        firstPeriod < 1 ||
        lastPeriod > 16 ||
        lastPeriod < firstPeriod) {
      throw _malformed;
    }
    final document = await _document(
      '/jsxsd/kbcx/kbxx_classroom_ifr',
      form: {
        'xnxqh': '',
        'skyx': '',
        'xqid': campus,
        'jzwid': '',
        'gnq': '',
        'skjsid': '',
        'skjs': '',
        'zc1': '$week',
        'zc2': '$week',
        'skxq1': '$weekday',
        'skxq2': '$weekday',
        'jc1': firstPeriod.toString().padLeft(2, '0'),
        'jc2': lastPeriod.toString().padLeft(2, '0'),
      },
    );
    final rows = document.querySelector('#kbtable')?.querySelectorAll('tr');
    if (rows == null || rows.length < 2) throw _malformed;
    final weekdayHeaders = rows[0].children.skip(1);
    final sectionHeaders = rows[1].children.skip(1).toList();
    const labels = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final indices = <int>[];
    var cursor = 0;
    for (final head in weekdayHeaders) {
      final span = int.tryParse(head.attributes['colspan'] ?? '1');
      final day = head.text.trim();
      if (span == null ||
          span < 1 ||
          cursor + span > sectionHeaders.length ||
          (!labels.contains(day) && day != '星期天')) {
        throw _malformed;
      }
      for (var column = cursor; column < cursor + span; column++) {
        final label = sectionHeaders[column].text.trim();
        if (!RegExp(r'^\d{4}$').hasMatch(label)) throw _malformed;
        final first = int.parse(label.substring(0, 2));
        final last = int.parse(label.substring(2));
        if ((day == labels[weekday - 1] || (weekday == 7 && day == '星期天')) &&
            first <= lastPeriod &&
            last >= firstPeriod) {
          indices.add(column + 1);
        }
      }
      cursor += span;
    }
    if (indices.isEmpty || cursor != sectionHeaders.length) throw _malformed;
    final available = <CampusEntry>[];
    for (final row in rows.skip(2)) {
      final cells = row.children;
      if (cells.length != sectionHeaders.length + 1 ||
          cells.first.text.trim().isEmpty) {
        throw _malformed;
      }
      if (indices.any((index) => cells[index].text.trim().isNotEmpty)) continue;
      final room = cells.first.text.trim();
      final building =
          cells.first.attributes['data-building'] ??
          RegExp(r'^(.+?(?:教学楼|教楼|楼|馆|中心))').firstMatch(room)?[1];
      available.add(
        CampusEntry(
          id: _id([campus, room]),
          title: room,
          details: {
            if (building != null && building.isNotEmpty) '教学楼': building,
          },
          subtitle:
              '第 $week 周 · ${labels[weekday - 1]} · 第 $firstPeriod–$lastPeriod 节',
        ),
      );
    }
    return CampusDataset(entries: available);
  }

  static List<int> _timetableColumnWeekdays(
    Element table, {
    required bool calendarStartsSunday,
  }) {
    for (final row in table.querySelectorAll('tr').take(3)) {
      final parsed = <int>[];
      for (final cell in row.children) {
        final tag = cell.localName;
        if (tag != 'th' && tag != 'td') continue;
        final day = _parseWeekdayHeader(cell.text);
        if (day != null) parsed.add(day);
      }
      if (parsed.length == 7 && parsed.toSet().length == 7) {
        return parsed;
      }
    }
    return calendarStartsSunday
        ? const [7, 1, 2, 3, 4, 5, 6]
        : const [1, 2, 3, 4, 5, 6, 7];
  }

  static int? _parseWeekdayHeader(String raw) {
    final text = raw.replaceAll(RegExp(r'\s+'), '');
    return switch (text) {
      '星期一' || '周一' || '一' => DateTime.monday,
      '星期二' || '周二' || '二' => DateTime.tuesday,
      '星期三' || '周三' || '三' => DateTime.wednesday,
      '星期四' || '周四' || '四' => DateTime.thursday,
      '星期五' || '周五' || '五' => DateTime.friday,
      '星期六' || '周六' || '六' => DateTime.saturday,
      '星期日' || '星期天' || '周日' || '周天' || '日' || '天' => DateTime.sunday,
      _ => null,
    };
  }

  static String _id(List<String> parts) =>
      AccountIdentity.hash(parts.join('\u0000')).substring(0, 32);
}
