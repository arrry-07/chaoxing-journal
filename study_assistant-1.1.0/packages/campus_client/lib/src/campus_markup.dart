import 'dart:convert';

import 'package:fast_gbk/fast_gbk.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'campus_http.dart';

String campusText(CampusHttpPage page, {bool gbkPage = false}) {
  if (page.status < 200 || page.status >= 300) {
    throw CampusRequestException(CampusRequestFailure.response, page.status);
  }
  if (gbkPage) return const GbkCodec(allowMalformed: true).decode(page.bytes);
  try {
    return utf8.decode(page.bytes);
  } on FormatException {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
}

Document campusDocument(CampusHttpPage page, {bool gbkPage = false}) =>
    html.parse(campusText(page, gbkPage: gbkPage))
      ..querySelectorAll(
        'script, style, iframe, object',
      ).forEach((node) => node.remove());

Map<String, dynamic> campusJson(CampusHttpPage page) {
  try {
    final decoded = jsonDecode(campusText(page));
    if (decoded is Map<String, dynamic>) return decoded;
  } on FormatException {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  throw const CampusRequestException(CampusRequestFailure.malformed);
}

List<List<Element>> campusTable(
  Document document,
  String selector, {
  required int columns,
}) {
  final table = document.querySelector(selector);
  if (table == null) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  final rows = <List<Element>>[];
  for (final row in table.querySelectorAll('tr')) {
    if (row.parent != table && row.parent?.parent != table) continue;
    final cells = row.children.where((node) => node.localName == 'td').toList();
    if (cells.isEmpty ||
        cells.any((cell) => cell.querySelector('table') != null)) {
      continue;
    }
    if (cells.length == 1 &&
        (cells.single.text.contains('暂无') ||
            cells.single.text.contains('没有') ||
            cells.single.text.contains('未查询到') ||
            cells.single.querySelector(r'a[href*="Page$"]') != null)) {
      continue;
    }
    if (cells.length < columns) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    rows.add(cells);
  }
  return rows;
}
