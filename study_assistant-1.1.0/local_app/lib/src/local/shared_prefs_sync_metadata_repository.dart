import 'dart:convert';

import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_assignment_repository.dart';

/// [SharedPreferences]-backed implementation of [SyncMetadataRepository]
/// sharing the single [LocalAssignmentRepository] write queue and lease.
class SharedPrefsSyncMetadataRepository implements SyncMetadataRepository {
  const SharedPrefsSyncMetadataRepository({
    required LocalAssignmentRepository repository,
  }) : _repository = repository;

  final LocalAssignmentRepository _repository;

  static const String _changesPref = StorageKeyRegistry.assignmentChangesV1;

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
        return (initialized: initialized, events: const <AssignmentChange>[]);
      }
      final events = <AssignmentChange>[];
      for (final item in rawEvents) {
        if (events.length >= 200) break;
        if (item is! Map) continue;
        try {
          events.add(
            AssignmentChange.fromJson(Map<String, dynamic>.from(item)),
          );
        } on Object {
          // Skip a single malformed historical event instead of failing sync.
        }
      }
      return (initialized: initialized, events: events);
    } on FormatException {
      return (initialized: false, events: const <AssignmentChange>[]);
    }
  }

  static Future<List<AssignmentChange>> loadAssignmentChangesUnlocked({
    SharedPreferences? prefs,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    return List<AssignmentChange>.of(
      _decodeStored(p.getString(_changesPref)).events,
    );
  }

  static Future<List<AssignmentChange>> recordAssignmentChangesUnlocked(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds, {
    bool completeSync = true,
    SharedPreferences? prefs,
    DateTime? at,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final stored = _decodeStored(p.getString(_changesPref));
    final initialized = stored.initialized;
    final old = stored.events;
    final delta = initialized
        ? AssignmentChange.compare(
            previous,
            current,
            observedIds,
            at ?? DateTime.now(),
          )
        : <AssignmentChange>[];
    if (!await p.setString(
      _changesPref,
      jsonEncode({
        'version': 1,
        'initialized': initialized || completeSync,
        'events': [
          ...delta.reversed.map((e) => e.toJson()),
          ...old.map((e) => e.toJson()),
        ].take(200).toList(),
      }),
    )) {
      throw StateError('作业变化记录未能保存');
    }
    return delta;
  }

  @override
  Future<DateTime?> reloadServerBackoff() =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<SyncMetadataSnapshot> loadSyncMetadata([String? account]) =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<bool> saveSyncAttemptAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<bool> saveSyncDataAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<DateTime?> updateServerBackoff({
    required DateTime? candidateUntil,
    required DateTime? inMemoryBackoffUntil,
    required DateTime Function() clock,
    String? account,
    Future<bool> Function()? canCommit,
  }) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<ExternalSyncTimestamps> loadExternalSyncTimestamps(String account) =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<PersistedSyncReportReload?> reloadPersistedSyncReport(
    String account,
  ) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<List<AssignmentChange>> loadAssignmentChanges([String? account]) =>
      loadAssignmentChangesUnlocked();

  @override
  Future<({List<AssignmentChange> all, List<AssignmentChange> delta})>
  recordAndLoadAssignmentChanges(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds, {
    String? account,
    bool completeSync = true,
    DateTime? at,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      final delta = await recordAssignmentChangesUnlocked(
        previous,
        current,
        observedIds,
        completeSync: completeSync,
        prefs: prefs,
        at: at,
      );
      final all = await loadAssignmentChangesUnlocked(prefs: prefs);
      return (all: all, delta: delta);
    },
    account: account,
    canCommit: canCommit,
  );
}
