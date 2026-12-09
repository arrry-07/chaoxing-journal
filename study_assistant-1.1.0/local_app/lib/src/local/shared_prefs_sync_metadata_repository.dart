import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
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
  static const String _serverBackoffPref =
      StorageKeyRegistry.backgroundServerBackoffUntilV1;
  static const String _syncAttemptAtPref = StorageKeyRegistry.syncAttemptAt;
  static const String _syncDataAtPref = StorageKeyRegistry.syncDataAt;
  static const String _syncReportPref = StorageKeyRegistry.syncReportV1;
  static const String _switchPref = StorageKeyRegistry.journalAccountSwitch;
  static const String _ownerPref = StorageKeyRegistry.journalAccountOwner;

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
  Future<DateTime?> reloadServerBackoff() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    _repository.ensureActiveScopeReadableInPrefs(prefs);
    return DateTime.tryParse(
      prefs.getString(_serverBackoffPref) ?? '',
    )?.toLocal();
  }

  @override
  Future<SyncMetadataSnapshot> loadSyncMetadata([
    String? account,
  ]) => _repository.runScopedRead((prefs) async {
    final lastSyncAttemptAt = DateTime.tryParse(
      prefs.getString(_syncAttemptAtPref) ?? '',
    )?.toLocal();
    final rawSyncDataAt = DateTime.tryParse(
      prefs.getString(_syncDataAtPref) ?? '',
    );
    final rawReport = prefs.getString(_syncReportPref);
    Map<String, dynamic>? reportJson;
    var reportDamaged = false;
    if (rawReport != null) {
      try {
        final decoded = jsonDecode(rawReport);
        if (decoded is Map<String, dynamic>) {
          reportJson = decoded;
        } else {
          reportDamaged = true;
        }
      } on FormatException catch (error) {
        debugPrint(
          '[AssignmentStore] restoreSyncReportJson: ${error.runtimeType}',
        );
        reportDamaged = true;
      }
    }
    SyncReport? parsedReport;
    Object? rawReportPhase;
    if (reportJson != null) {
      try {
        parsedReport = SyncReport.fromJson(reportJson);
        rawReportPhase = reportJson['phase'];
      } on FormatException catch (error) {
        debugPrint('[AssignmentStore] restoreSyncReport: ${error.runtimeType}');
        reportDamaged = true;
      } on TypeError catch (error) {
        debugPrint('[AssignmentStore] restoreSyncReport: ${error.runtimeType}');
        reportDamaged = true;
      } on ArgumentError catch (error) {
        debugPrint('[AssignmentStore] restoreSyncReport: ${error.runtimeType}');
        reportDamaged = true;
      }
    }
    return (
      lastSyncAttemptAt: lastSyncAttemptAt,
      rawSyncDataAt: rawSyncDataAt,
      report: parsedReport,
      rawReportPhase: rawReportPhase,
      reportDamaged: reportDamaged,
    );
  }, account: account);

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    final encoded = jsonEncode(report.toJson());
    if (!await _writeScopedStringPreferenceAndVerify(
      _syncReportPref,
      encoded,
      account: account,
      canCommit: canCommit,
    )) {
      throw StateError('同步结果未能保存');
    }
  }

  @override
  Future<bool> saveSyncAttemptAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _writeScopedStringPreferenceAndVerify(
    _syncAttemptAtPref,
    at.toUtc().toIso8601String(),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<bool> saveSyncDataAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _writeScopedStringPreferenceAndVerify(
    _syncDataAtPref,
    at.toUtc().toIso8601String(),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<DateTime?> updateServerBackoff({
    required DateTime? candidateUntil,
    required DateTime? Function() inMemoryBackoffUntil,
    required DateTime Function() clock,
    String? account,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      final saved = DateTime.tryParse(
        prefs.getString(_serverBackoffPref) ?? '',
      )?.toLocal();
      final now = clock();
      var until = candidateUntil;
      for (final existing in [
        saved,
        inMemoryBackoffUntil(),
      ].whereType<DateTime>()) {
        if (existing.isAfter(until ?? now)) until = existing;
      }
      if (until == null) {
        if (prefs.containsKey(_serverBackoffPref)) {
          await prefs.remove(_serverBackoffPref);
        }
      } else if (until != saved) {
        final value = until.toUtc().toIso8601String();
        if (!await _writeStringPreferenceAndVerify(
          prefs,
          _serverBackoffPref,
          value,
        )) {
          throw StateError('后台检查退避未能保存');
        }
      }
      return until;
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<ExternalSyncTimestamps> loadExternalSyncTimestamps(
    String account, {
    bool Function()? isSessionActive,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if (isSessionActive != null && !isSessionActive()) {
      return (
        switchCheckpointPresent: false,
        ownerMatches: false,
        syncAttemptAt: null,
        syncDataAt: null,
      );
    }
    if (prefs.containsKey(_switchPref) ||
        _repository.hasUnresolvedDoubtfulActiveScopeInPrefs(prefs)) {
      return (
        switchCheckpointPresent: true,
        ownerMatches: false,
        syncAttemptAt: null,
        syncDataAt: null,
      );
    }
    final owner = prefs.getString(_ownerPref);
    final ownerMatches =
        owner == null || owner == AccountIdentity.hash(account);
    if (!ownerMatches) {
      return (
        switchCheckpointPresent: false,
        ownerMatches: false,
        syncAttemptAt: null,
        syncDataAt: null,
      );
    }
    return (
      switchCheckpointPresent: false,
      ownerMatches: true,
      syncAttemptAt: DateTime.tryParse(
        prefs.getString(_syncAttemptAtPref) ?? '',
      )?.toLocal(),
      syncDataAt: DateTime.tryParse(
        prefs.getString(_syncDataAtPref) ?? '',
      )?.toLocal(),
    );
  }

  @override
  Future<PersistedSyncReportReload?> reloadPersistedSyncReport(
    String account, {
    bool Function()? isSessionCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    if ((isSessionCurrent != null && !isSessionCurrent()) ||
        prefs.containsKey(_switchPref) ||
        _repository.hasUnresolvedDoubtfulActiveScopeInPrefs(prefs)) {
      return null;
    }
    final owner = prefs.getString(_ownerPref);
    if (owner != null && owner != AccountIdentity.hash(account)) {
      return null;
    }
    final syncAttemptAt = DateTime.tryParse(
      prefs.getString(_syncAttemptAtPref) ?? '',
    )?.toLocal();
    final serverBackoffUntil = DateTime.tryParse(
      prefs.getString(_serverBackoffPref) ?? '',
    )?.toLocal();
    SyncReport? report;
    try {
      final rawReport = prefs.getString(_syncReportPref);
      if (rawReport != null) {
        final decoded = jsonDecode(rawReport);
        if (decoded is Map<String, dynamic>) {
          report = SyncReport.fromJson(decoded);
        }
      }
    } on FormatException catch (error) {
      debugPrint('[AssignmentStore] reconcileSyncReport: ${error.runtimeType}');
    } on TypeError catch (error) {
      debugPrint('[AssignmentStore] reconcileSyncReport: ${error.runtimeType}');
    } on ArgumentError catch (error) {
      debugPrint('[AssignmentStore] reconcileSyncReport: ${error.runtimeType}');
    }
    return (
      report: report,
      syncAttemptAt: syncAttemptAt,
      serverBackoffUntil: serverBackoffUntil,
    );
  }

  Future<bool> _writeScopedStringPreferenceAndVerify(
    String key,
    String value, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) => _writeStringPreferenceAndVerify(prefs, key, value),
    account: account,
    canCommit: canCommit,
  );

  Future<bool> _writeStringPreferenceAndVerify(
    SharedPreferences prefs,
    String key,
    String value,
  ) async {
    try {
      if (await prefs.setString(key, value)) return true;
    } catch (_) {
      // Verify below: a platform write can fail after the durable value changed.
    }
    try {
      await prefs.reload();
      return prefs.getString(key) == value;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<AssignmentChange>> loadAssignmentChanges([String? account]) =>
      _repository.runScopedRead(
        (prefs) => loadAssignmentChangesUnlocked(prefs: prefs),
        account: account,
      );

  @override
  Future<({List<AssignmentChange> all, List<AssignmentChange> delta})>
  recordAndLoadAssignmentChanges(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds, {
    String? account,
    bool completeSync = true,
    DateTime? at,
    DateTime Function()? clock,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      final delta = await recordAssignmentChangesUnlocked(
        previous,
        current,
        observedIds,
        completeSync: completeSync,
        prefs: prefs,
        at: at ?? clock?.call(),
      );
      final all = await loadAssignmentChangesUnlocked(prefs: prefs);
      return (all: all, delta: delta);
    },
    account: account,
    canCommit: canCommit,
  );
}
