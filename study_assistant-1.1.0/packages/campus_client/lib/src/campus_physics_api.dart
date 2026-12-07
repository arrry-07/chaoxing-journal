import 'dart:convert';

import 'package:html/dom.dart';

import 'package:journal_core/journal_core.dart';
import 'campus_auth.dart';
import 'campus_http.dart';
import 'campus_markup.dart';
import 'campus_time.dart';

class CampusPhysicsApi {
  CampusPhysicsApi(this.http);
  final CampusHttp http;
  static const _site = CampusVpnSite.physics;
  static const _malformed = CampusRequestException(
    CampusRequestFailure.malformed,
  );
  static const _course = {
    'generalCourseId': '2',
    'generalCourseName': '大学物理实验',
  };
  bool _platformAuthenticated = false;

  Future<CampusDataset> read(
    CampusCredentials credentials, {
    required Future<void> Function() reconnectGateway,
    CampusDataset? previous,
  }) async {
    final gateway = await CampusGateway(http).probe();
    switch (gateway) {
      case CampusGatewayStatus.expired:
        http.forgetVpnSession();
        _platformAuthenticated = false;
        await reconnectGateway();
      case CampusGatewayStatus.uncertain:
        throw const CampusRequestException(CampusRequestFailure.network);
      case CampusGatewayStatus.active:
        break;
    }
    if (!_platformAuthenticated) await _login(credentials);
    try {
      final result = await campusWaitBoth(
        _readAll('/Student/myalltasklist.aspx', _course, minimumColumns: 8),
        _readAll(
          '/Student/GeneralCourseScore.aspx',
          const {},
          minimumColumns: 7,
        ),
      );
      final data = makeDataset(result.$1, result.$2, const []);
      final ({List<List<String>> rows, String? quota}) choices;
      try {
        choices = await _choices();
      } on CampusRequestException catch (error) {
        if (error.code != CampusRequestFailure.malformed &&
            error.code != CampusRequestFailure.response) {
          rethrow;
        }
        return CampusDataset(
          entries: [
            ...data.entries,
            ...?previous?.entries.where((row) => row.details['类别'] == '可选项目'),
          ],
          notes: [
            ...?previous?.notes.where((note) => note != _choicesUnavailable),
            _choicesUnavailable,
          ],
        );
      }
      return CampusDataset(
        entries: [
          ...data.entries,
          ...makeDataset(const [], const [], choices.rows).entries,
        ],
        notes: [if (choices.quota case final quota?) quota],
      );
    } catch (_) {
      _platformAuthenticated = false;
      rethrow;
    }
  }

  static const _choicesUnavailable = '可选项目暂不可用，已保留本机记录';

  Future<({List<List<String>> rows, String? quota})> _choices() async {
    final reply = await http.request(
      _site.uri('/Student/choosecourse.aspx', _course),
    );
    _requirePlatform(reply);
    return readChoices(campusDocument(reply));
  }

  static ({List<List<String>> rows, String? quota}) readChoices(
    Document document,
  ) {
    final grids = document.querySelectorAll('table.grid');
    final headers =
        grids.firstOrNull
            ?.querySelector('tr')
            ?.children
            .map((cell) => cell.text.trim())
            .toList() ??
        const <String>[];
    final number = headers.indexOf('项目编号');
    final title = headers.indexOf('项目名称');
    if (grids.length < 2 || title < 0 || number < 0) throw _malformed;
    final optional = [
      for (final label in ['课时', '配额', '余量', '剩余名额', '操作'])
        if (headers.contains(label)) headers.indexOf(label),
    ];
    final rows = <List<String>>[];
    for (final row in grids[1].querySelectorAll('tr')) {
      final cells = row.children
          .where((item) => item.localName == 'td')
          .toList();
      if (cells.isEmpty ||
          cells.every((cell) => cell.text.trim().isEmpty) ||
          (cells.length == 1 && cells.first.text.contains('暂无'))) {
        continue;
      }
      if (number >= cells.length ||
          title >= cells.length ||
          cells[title].text.trim().isEmpty) {
        throw _malformed;
      }
      rows.add([
        cells[number].text.trim(),
        cells[title].text.trim(),
        for (final index in optional)
          if (index < cells.length) cells[index].text.trim(),
      ]);
    }
    final quota = document
        .querySelectorAll('div, p, span, td')
        .map((node) => node.text.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where(
          (text) =>
              text.length < 180 && text.contains('应选') && text.contains('已选'),
        )
        .fold<String?>(
          null,
          (shortest, text) => shortest == null || text.length < shortest.length
              ? text
              : shortest,
        );
    return (rows: rows, quota: quota);
  }

  Future<void> _login(CampusCredentials credentials) async {
    final warm = await http.request(_site.uri('/Index.aspx'));
    _requirePlatform(warm);
    final response = await http.request(
      _site.uri('/login.aspx', {
        'UserType': '0',
        'txtUserName': base64Encode(utf8.encode(credentials.studentId)),
        'txtPass': base64Encode(
          utf8.encode(credentials.physicsPassword ?? credentials.password),
        ),
      }),
      form: const {},
    );
    _requirePlatform(response);
    final result = campusText(response).trim();
    final token = result.split('|').first.trim();
    if (token == 'true' || token == '"true"') {
      _platformAuthenticated = true;
      return;
    }
    if (token == 'false' ||
        token == '"false"' ||
        result.contains('密码错误') ||
        result.contains('用户名或密码') ||
        result.contains('用户名或者密码')) {
      throw const CampusAuthException(CampusAuthIssue.platformPassword);
    }
    throw _malformed;
  }

  static void _requirePlatform(CampusHttpPage page) {
    if (page.uri.host != CampusHttp.vpnHost ||
        !page.uri.path.startsWith('${_site.root}/')) {
      throw const CampusAuthException(CampusAuthIssue.expired);
    }
    if (page.status < 200 || page.status >= 300) {
      throw CampusRequestException(CampusRequestFailure.response, page.status);
    }
  }

  Future<List<List<String>>> _readAll(
    String path,
    Map<String, String> query, {
    required int minimumColumns,
  }) async {
    final uri = _site.uri(path, query);
    Map<String, String>? postback;
    final records = <List<String>>[];
    final seen = <String>{};
    for (var pageIndex = 1; pageIndex <= 100; pageIndex++) {
      final reply = await http.request(uri, form: postback);
      _requirePlatform(reply);
      final document = campusDocument(reply);
      if (document.querySelector('input[name="txtUserName"], #txtUserName') !=
          null) {
        throw const CampusAuthException(CampusAuthIssue.expired);
      }
      final selector = document.querySelector('table#gvList') == null
          ? 'table.msgtable'
          : 'table#gvList';
      final table = document.querySelector(selector);
      if (table == null) throw _malformed;
      final rows = campusTable(
        document,
        selector,
        columns: minimumColumns,
      ).map((row) => row.map((cell) => cell.text.trim()).toList()).toList();
      if (!seen.add(jsonEncode(rows)) || (pageIndex > 1 && rows.isEmpty)) {
        throw _malformed;
      }
      records.addAll(rows);
      postback = _nextPage(document, table, pageIndex);
      if (postback == null) return List.unmodifiable(records);
    }
    throw _malformed;
  }

  static Map<String, String>? _nextPage(
    Document document,
    Element table,
    int current,
  ) {
    final pager = document.querySelector('#pager1');
    final pattern = RegExp(
      r"""__doPostBack\(\s*['"]([\w$]+)['"]\s*,\s*['"]((?:Page\$)?(?:\d+|Next))['"]\s*\)""",
    );
    var knownPage = false;
    var lastLink = current;
    for (final link in (pager ?? table).querySelectorAll('a[href]')) {
      final event = pattern.firstMatch(link.attributes['href']!);
      if (event == null) continue;
      final argument = event[2]!;
      final page = argument.split(r'$').last;
      final index = int.tryParse(page);
      knownPage = true;
      if (index != null && index > lastLink) lastLink = index;
      if (page != 'Next' && index != current + 1) continue;
      final form = <String, String>{
        '__EVENTTARGET': event[1]!,
        '__EVENTARGUMENT': argument,
      };
      for (final input in document.querySelectorAll(
        'input[type="hidden"][name]',
      )) {
        final key = input.attributes['name']!;
        final value = input.attributes['value'] ?? '';
        if (!key.startsWith('__VIEWSTATE') && key != '__EVENTVALIDATION') {
          continue;
        }
        if (value.length > 512 * 1024 || form.length > 24) throw _malformed;
        form[key] = value;
      }
      if (!form.containsKey('__VIEWSTATE')) throw _malformed;
      return form;
    }
    final declaredPages = pager == null
        ? null
        : int.tryParse(
            RegExp(r'共\s*(\d+)\s*页').firstMatch(pager.text)?[1] ?? '',
          );
    final singlePageText =
        pager != null &&
        (RegExp(r'^\s*1\s*$').hasMatch(pager.text) ||
            (current == 1 && declaredPages == 1));
    if (lastLink > current ||
        (declaredPages != null && declaredPages > current) ||
        (pager != null && !knownPage && !singlePageText)) {
      throw _malformed;
    }
    return null;
  }

  static CampusDataset makeDataset(
    List<List<String>> schedules,
    List<List<String>> grades,
    List<List<String>> choices,
  ) {
    final items = <CampusEntry>[];
    for (final row in schedules) {
      final time = RegExp(
        r'^(\d{4}-\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2})(?::\d{2})?\s*[~～—–-]\s*(?:(\d{4}-\d{1,2}-\d{1,2})\s+)?(\d{1,2}:\d{2})(?::\d{2})?$',
      ).firstMatch(row[5]);
      if (time == null) throw _malformed;
      final start = campusInstant(time[1]!);
      final end = campusInstant(
        '${time[2] ?? time[1]!.split(' ').first} ${time[3]}',
      );
      if (!end.isAfter(start) || row[1].isEmpty) throw _malformed;
      items.add(
        CampusEntry(
          id: _id([row[0], row[2], start.toIso8601String()]),
          title: row[1],
          subtitle: row[4],
          startAt: start,
          endAt: end,
          eventKind: CampusEventKind.phy,
          details: {'类别': '实验安排', '批次': row[2], '教师': row[3], '周次': row[7]},
        ),
      );
    }
    for (final row in grades) {
      items.add(
        CampusEntry(
          id: _id(row.take(3)),
          title: row[2],
          subtitle: row[6],
          details: {
            '类别': '实验成绩',
            '课程': row[1],
            '预习': row[3],
            '操作': row[4],
            '报告': row[5],
          },
        ),
      );
    }
    for (final row in choices) {
      final name = row[1];
      if (name.isEmpty) throw _malformed;
      items.add(
        CampusEntry(
          id: _id(['choice', row[0], name]),
          title: name,
          subtitle: row.skip(2).where((value) => value.isNotEmpty).join(' · '),
          details: const {'类别': '可选项目'},
        ),
      );
    }
    return CampusDataset(entries: items);
  }

  static String _id(Iterable<String> parts) =>
      AccountIdentity.hash(parts.join('\u0000')).substring(0, 32);
}
