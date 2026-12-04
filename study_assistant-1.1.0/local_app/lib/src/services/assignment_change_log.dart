import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/assignment.dart';
import '../models/assignment_change.dart';

class AssignmentChangeLog {
  static const key = 'assignment_changes_v1';

  static ({bool initialized, List<AssignmentChange> events}) _decodeStored(
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) {
      return (initialized: false, events: const <AssignmentChange>[]);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return (initialized: false, events: const <AssignmentChange>[]);
      }
      final initialized = (decoded['initialized'] ?? true) == true;
      final rawEvents = decoded['events'];
      if (rawEvents is! List) {
        return (
          initialized: initialized,
          events: const <AssignmentChange>[],
        );
      }
      final events = <AssignmentChange>[];
      for (final item in rawEvents) {
        if (events.length >= 200) break;
        if (item is! Map) continue;
        try {
          events
              .add(AssignmentChange.fromJson(Map<String, dynamic>.from(item)));
        } on Object {
          // Skip a single malformed historical event instead of failing sync.
        }
      }
      return (initialized: initialized, events: events);
    } on FormatException {
      return (initialized: false, events: const <AssignmentChange>[]);
    }
  }

  Future<List<AssignmentChange>> load({SharedPreferences? prefs}) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    return List<AssignmentChange>.of(_decodeStored(p.getString(key)).events);
  }

  Future<List<AssignmentChange>> record(List<Assignment> previous,
      List<Assignment> current, Set<String> observedIds,
      {bool completeSync = true,
      SharedPreferences? prefs,
      DateTime? at}) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final stored = _decodeStored(p.getString(key));
    final initialized = stored.initialized;
    final old = stored.events;
    final delta = initialized
        ? AssignmentChange.compare(
            previous, current, observedIds, at ?? DateTime.now())
        : <AssignmentChange>[];
    if (!await p.setString(
        key,
        jsonEncode({
          'version': 1,
          'initialized': initialized || completeSync,
          'events': [
            ...delta.reversed.map((e) => e.toJson()),
            ...old.map((e) => e.toJson())
          ].take(200).toList()
        }))) {
      throw StateError('作业变化记录未能保存');
    }
    return delta;
  }
}
