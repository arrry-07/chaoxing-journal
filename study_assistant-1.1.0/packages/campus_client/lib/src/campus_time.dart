import 'package:journal_core/journal_core.dart';
import 'campus_http.dart';

final _date = RegExp(
  r'^(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?(?:[ T]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
);

DateTime campusInstant(String raw) {
  final value = _date.firstMatch(raw.trim());
  if (value == null) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  int read(int i) => int.parse(value[i] ?? '0');
  final wall = DateTime.utc(
    read(1),
    read(2),
    read(3),
    read(4),
    read(5),
    read(6),
  );
  if (wall.year != read(1) ||
      wall.month != read(2) ||
      wall.day != read(3) ||
      wall.hour != read(4) ||
      wall.minute != read(5) ||
      wall.second != read(6)) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  return wall.subtract(BeijingTime.offset);
}

({DateTime start, DateTime end}) campusInterval(String raw) {
  final match = RegExp(
    r'^(\d{4}-\d{1,2}-\d{1,2})\s+(\d{1,2}:\d{2})\s*[~～—-]\s*(\d{1,2}:\d{2})$',
  ).firstMatch(raw.trim());
  if (match == null) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  final start = campusInstant('${match[1]} ${match[2]}');
  final end = campusInstant('${match[1]} ${match[3]}');
  if (!end.isAfter(start)) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  return (start: start, end: end);
}

Set<int> campusWeeks(String source, {String parity = ''}) {
  final result = <int>{};
  for (final piece in source.replaceAll('，', ',').split(',')) {
    final match = RegExp(
      r'^(\d{1,2})(?:\s*[-–]\s*(\d{1,2}))?$',
    ).firstMatch(piece.trim());
    if (match == null) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    final first = int.parse(match[1]!);
    final last = int.parse(match[2] ?? match[1]!);
    if (first < 1 || last > 30 || first > last) {
      throw const CampusRequestException(CampusRequestFailure.malformed);
    }
    for (var week = first; week <= last; week++) {
      if ((parity == '单周' && week.isEven) || (parity == '双周' && week.isOdd)) {
        continue;
      }
      result.add(week);
    }
  }
  if (result.isEmpty) {
    throw const CampusRequestException(CampusRequestFailure.malformed);
  }
  return result;
}
