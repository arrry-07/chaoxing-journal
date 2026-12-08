import 'package:html/dom.dart';

import 'package:journal_core/journal_core.dart';
import 'campus_auth.dart';
import 'campus_http.dart';
import 'campus_markup.dart';
import 'campus_time.dart';

class CampusMoocApi {
  const CampusMoocApi(this.http);
  final CampusHttp http;
  static const _site = CampusVpnSite.mooc;
  static const _malformed = CampusRequestException(
    CampusRequestFailure.malformed,
  );

  Future<CampusDataset> read() async {
    await _get('/meol/homepage/common/sso_login.jsp');
    final courses = readCourses(
      campusDocument(
        await _get('/meol/lesson/blen.student.lesson.list.jsp'),
        gbkPage: true,
      ),
    );
    final events = <CampusEntry>[];
    for (final course in courses.entries) {
      final replies = await campusWaitBoth(
        _get('/meol/hw/stu/hwStuHwtList.do', {
          'courseId': course.key,
          'pagingPage': '1',
          'pagingNumberPer': '1000',
          'sortColumn': 'deadline',
          'sortDirection': '-1',
        }),
        _get('/meol/common/question/test/student/list.jsp', {
          'cateId': course.key,
          'pagingPage': '1',
          'pagingNumberPer': '1000',
          'sortColumn': 'createTime',
          'sortDirection': '-1',
          'status': '1',
        }),
      );
      events.addAll(
        readAssignments(campusJson(replies.$1), course.key, course.value),
      );
      events.addAll(
        readQuizzes(
          campusDocument(replies.$2, gbkPage: true),
          course.key,
          course.value,
        ),
      );
    }
    final unique = <String, CampusEntry>{};
    for (final event in events) {
      if (unique.containsKey(event.id)) throw _malformed;
      unique[event.id] = event;
    }
    return CampusDataset(
      entries: [
        for (final (id, title) in courses.entries.map(
          (entry) => (entry.key, entry.value),
        ))
          CampusEntry(
            id: _id(['course', id]),
            title: title,
            details: const {'类别': '课程'},
          ),
        ...unique.values,
      ],
    );
  }

  Future<CampusHttpPage> _get(String path, [Map<String, String>? query]) async {
    final reply = await http.request(_site.uri(path, query));
    final source = reply.status == 200 ? campusText(reply, gbkPage: true) : '';
    if (reply.uri.host != CampusHttp.vpnHost ||
        !reply.uri.path.startsWith('${_site.root}/') ||
        reply.status == 401 ||
        reply.status == 403 ||
        (RegExp(
              r'<title>\s*错误[！!]\s*</title>',
              caseSensitive: false,
            ).hasMatch(source) &&
            source.contains('请登录'))) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    return reply;
  }

  static Map<String, String> readCourses(Document page) {
    final courses = <String, String>{};
    for (final cells in campusTable(page, '#table2', columns: 4)) {
      final name = cells[1].text.trim();
      final anchor = cells[1].querySelector('a');
      // Read only the numeric ID. The gateway-generated JavaScript is never run.
      final id = RegExp(r'\bcourseId=(\d{1,12})(?!\d)').firstMatch(
        '${anchor?.attributes['href'] ?? ''} ${anchor?.attributes['onclick'] ?? ''}',
      )?[1];
      if (name.isEmpty ||
          id == null ||
          (courses.containsKey(id) && courses[id] != name)) {
        throw _malformed;
      }
      courses[id] = name;
    }
    if (courses.length > 80) throw _malformed;
    return courses;
  }

  static List<CampusEntry> readAssignments(
    Map<String, dynamic> json,
    String course,
    String name,
  ) {
    final data = json['datas'];
    if (data is! Map<String, dynamic>) throw _malformed;
    final records = data['hwtList'];
    if (records == null) {
      final pageInfo = data['pageInfo'];
      if (pageInfo != null) {
        if (pageInfo is! Map || !_isEmptyPageInfo(pageInfo)) throw _malformed;
        return const [];
      }
      if (data.containsKey('hwtList')) return const [];
      throw _malformed;
    }
    if (records is! List || records.length > 1000) throw _malformed;
    return records.map((record) {
      if (record is! Map<String, dynamic> ||
          record['title'] is! String ||
          (record['title'] as String).trim().isEmpty ||
          (record['id'] is! String && record['id'] is! int)) {
        throw _malformed;
      }
      DateTime? timestamp(String key) {
        final value = record[key];
        if (value == null || value == '') return null;
        if (value is! String) throw _malformed;
        return campusInstant(value);
      }

      final start = timestamp('startDateTime');
      final due = timestamp('deadLine');
      if (start != null && due != null && due.isBefore(start)) throw _malformed;
      final answer = record['answerStatus'];
      return CampusEntry(
        id: _id([course, 'homework', '${record['id']}']),
        title: (record['title'] as String).trim(),
        subtitle: name,
        startAt: start,
        endAt: due,
        eventKind: CampusEventKind.mooc,
        completed:
            answer == true ||
            answer == 1 ||
            answer == '1' ||
            (answer is String &&
                const {'submitted', '已提交'}.contains(answer.trim())),
        details: const {'类别': '作业'},
      );
    }).toList();
  }

  static List<CampusEntry> readQuizzes(
    Document document,
    String course,
    String name,
  ) {
    return campusTable(document, 'table.valuelist', columns: 8).map((row) {
      final title = row[0].text.trim();
      final start = campusInstant(row[1].text);
      final end = campusInstant(row[2].text);
      if (title.isEmpty || end.isBefore(start)) throw _malformed;
      final submitted =
          row[7].text.contains('查看结果') || row[7].text.contains('已提交');
      return CampusEntry(
        id: _id([course, 'quiz', title, start.toIso8601String()]),
        title: title,
        subtitle: name,
        startAt: start,
        endAt: end,
        eventKind: CampusEventKind.mooc,
        completed: submitted,
        details: {'类别': '测验', '时限': row[4].text.trim()},
      );
    }).toList();
  }

  static bool _isEmptyPageInfo(Map<Object?, Object?> pageInfo) {
    for (final key in const ['totalCount', 'totalRows', 'total', 'rowCount']) {
      if (!pageInfo.containsKey(key)) continue;
      final raw = pageInfo[key];
      final count = raw is int
          ? raw
          : (raw is String ? int.tryParse(raw.trim()) : null);
      if (count != 0) return false;
    }
    return true;
  }

  static String _id(List<String> key) =>
      AccountIdentity.hash(key.join('\u0000')).substring(0, 32);
}
