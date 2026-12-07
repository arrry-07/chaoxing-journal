import 'dart:convert';

import 'beijing_time.dart';
import 'json_field_reader.dart';

class PersonalStep {
  const PersonalStep(this.text, {this.done = false});
  final String text;
  final bool done;
  Map<String, dynamic> toJson() => {'text': text, 'done': done};
}

class PersonalLink {
  const PersonalLink(this.label, this.url);
  final String label, url;
  Map<String, dynamic> toJson() => {'label': label, 'url': url};
}

class PersonalWork {
  const PersonalWork(
      {this.note = '',
      this.steps = const [],
      this.links = const [],
      this.files = const []});
  final String note;
  final List<PersonalStep> steps;
  final List<PersonalLink> links, files;
  Map<String, dynamic> toJson({bool portable = false}) => {
        'note': note,
        'steps': steps.map((s) => s.toJson()).toList(),
        'links': links.map((s) => s.toJson()).toList(),
        'files': portable ? [] : files.map((s) => s.toJson()).toList()
      };
  factory PersonalWork.fromJson(dynamic value, {bool portable = false}) {
    final j = PersonalWorkspace.map(value, {'note', 'steps', 'links', 'files'});
    final files = PersonalWorkspace.list(j['files'], 10);
    if (portable && files.isNotEmpty) PersonalWorkspace.bad();
    final note = PersonalWorkspace.text(j['note'], 10000, empty: true);
    final steps = PersonalWorkspace.list(j['steps'], 50).map((v) {
      final s = PersonalWorkspace.map(v, {'text', 'done'});
      if (s['done'] is! bool) PersonalWorkspace.bad();
      return PersonalStep(PersonalWorkspace.text(s['text'], 200),
          done: s['done'] as bool);
    }).toList();
    List<PersonalLink> refs(List<dynamic> values, {required bool file}) =>
        values.map((v) {
          final s = PersonalWorkspace.map(v, {'label', 'url'});
          final url = PersonalWorkspace.text(s['url'], 4096);
          if (file
              ? !PersonalWorkspace.validFile(url)
              : !PersonalWorkspace.validUrl(url)) {
            PersonalWorkspace.bad();
          }
          return PersonalLink(PersonalWorkspace.text(s['label'], 200), url);
        }).toList();
    return PersonalWork(
        note: note,
        steps: List.unmodifiable(steps),
        links: List.unmodifiable(
            refs(PersonalWorkspace.list(j['links'], 20), file: false)),
        files: List.unmodifiable(refs(files, file: true)));
  }
}

class DailyPlanItem {
  const DailyPlanItem(this.assignmentId, this.day, this.minutes,
      {this.done = false});
  final String assignmentId, day;
  final int minutes;
  final bool done;
  Map<String, dynamic> toJson() =>
      {'id': assignmentId, 'day': day, 'minutes': minutes, 'done': done};
}

class PersonalWorkspace {
  PersonalWorkspace(
      {Map<String, PersonalWork> work = const {},
      List<DailyPlanItem> plans = const [],
      this.summaryEnabled = false,
      this.summaryHour = 20,
      this.summaryMinute = 0})
      : work = Map.unmodifiable(work),
        plans = List.unmodifiable(plans);
  final Map<String, PersonalWork> work;
  final List<DailyPlanItem> plans;
  final bool summaryEnabled;
  final int summaryHour, summaryMinute;
  static const _schema = JsonFieldReader('个人记录格式无效或超出上限');
  static Never bad() => _schema.bad();
  static Map<String, dynamic> map(
    Object? v,
    Set<String> keys, {
    Set<String> optionalKeys = const {},
  }) =>
      _schema.map(v, keys, optionalKeys: optionalKeys);

  static String text(Object? v, int max, {bool empty = false}) =>
      _schema.text(v, max, empty: empty);

  static List<dynamic> list(Object? v, int max) => _schema.list(v, max);

  static bool validUrl(String raw) {
    final u = Uri.tryParse(raw);
    return raw.trim() == raw &&
        !RegExp(r'[\x00-\x20\\]').hasMatch(raw) &&
        u != null &&
        u.scheme == 'https' &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        u.port == 443;
  }

  static bool validFile(String raw) {
    final u = Uri.tryParse(raw);
    return u != null &&
        u.scheme == 'content' &&
        u.host.isNotEmpty &&
        raw.length <= 4096;
  }

  static String dayKey(DateTime at) => BeijingTime.dayKey(at);

  static bool validDay(String s) {
    final d = DateTime.tryParse('${s}T00:00:00Z');
    return RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s) &&
        d != null &&
        d.year >= 2000 &&
        d.year <= 2200 &&
        d.toIso8601String().startsWith(s);
  }

  Map<String, dynamic> toJson({bool portable = false}) => {
        'version': 1,
        'work': {
          for (final e in work.entries)
            e.key: e.value.toJson(portable: portable)
        },
        'plans': plans.map((p) => p.toJson()).toList(),
        'summaryEnabled': summaryEnabled,
        'summaryHour': summaryHour,
        'summaryMinute': summaryMinute
      };
  String encode({bool portable = false}) =>
      jsonEncode(toJson(portable: portable));
  factory PersonalWorkspace.decode(String raw) {
    if (raw.length > 2 * 1024 * 1024 ||
        utf8.encode(raw).length > 2 * 1024 * 1024) {
      bad();
    }
    return PersonalWorkspace.fromJson(jsonDecode(raw));
  }
  factory PersonalWorkspace.fromJson(dynamic value, {bool portable = false}) {
    final j = map(value, {
      'version',
      'work',
      'plans',
      'summaryEnabled',
      'summaryHour',
      'summaryMinute'
    });
    final summaryHour = j['summaryHour'];
    final summaryMinute = j['summaryMinute'];
    if (j['version'] is! int ||
        j['version'] != 1 ||
        j['work'] is! Map ||
        (j['work'] as Map).length > 500 ||
        j['summaryEnabled'] is! bool ||
        summaryHour is! int ||
        summaryMinute is! int ||
        summaryHour < 0 ||
        summaryHour > 23 ||
        summaryMinute < 0 ||
        summaryMinute > 59) {
      bad();
    }
    final work = <String, PersonalWork>{};
    for (final e in (j['work'] as Map).entries) {
      work[text(e.key, 500)] =
          PersonalWork.fromJson(e.value, portable: portable);
    }
    final seen = <String>{};
    final plans = <DailyPlanItem>[];
    for (final v in list(j['plans'], 500)) {
      final p = map(v, {'id', 'day', 'minutes', 'done'});
      final id = text(p['id'], 500), day = text(p['day'], 10);
      final minutes = p['minutes'];
      if (!validDay(day) ||
          minutes is! int ||
          minutes < 1 ||
          minutes > 1440 ||
          p['done'] is! bool ||
          !seen.add('$day:$id')) {
        bad();
      }
      plans.add(DailyPlanItem(id, day, minutes, done: p['done'] as bool));
    }
    return PersonalWorkspace(
        work: work,
        plans: plans,
        summaryEnabled: j['summaryEnabled'] as bool,
        summaryHour: j['summaryHour'] as int,
        summaryMinute: j['summaryMinute'] as int);
  }
  PersonalWorkspace withWork(String id, PersonalWork value) =>
      PersonalWorkspace(
          work: {...work, id: value},
          plans: plans,
          summaryEnabled: summaryEnabled,
          summaryHour: summaryHour,
          summaryMinute: summaryMinute);
  PersonalWorkspace withPlans(List<DailyPlanItem> values) => PersonalWorkspace(
      work: work,
      plans: values,
      summaryEnabled: summaryEnabled,
      summaryHour: summaryHour,
      summaryMinute: summaryMinute);
  PersonalWorkspace withSummary(bool enabled, int hour, int minute) =>
      PersonalWorkspace(
          work: work,
          plans: plans,
          summaryEnabled: enabled,
          summaryHour: hour,
          summaryMinute: minute);
}
