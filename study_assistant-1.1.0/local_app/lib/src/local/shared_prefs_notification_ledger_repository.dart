import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [SharedPreferences]-backed implementation of
/// [NotificationLedgerRepository].
class SharedPrefsNotificationLedgerRepository
    implements NotificationLedgerRepository {
  const SharedPrefsNotificationLedgerRepository();

  static const String _scheduleJournalPrefix =
      StorageKeyRegistry.notificationScheduleV2JournalPrefix;
  static const String _scheduleActivePrefix =
      StorageKeyRegistry.notificationScheduleV2ActivePrefix;
  static const String _summaryEvidencePref =
      StorageKeyRegistry.notificationSummaryEvidenceV1;

  String _journalKey(String category) => '$_scheduleJournalPrefix$category';

  String _activeKey(String category) => '$_scheduleActivePrefix$category';

  @override
  Future<bool> hasJournal(String category) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_journalKey(category)) != null;
  }

  @override
  Future<NotificationScheduleJournal?> readJournal(String category) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_journalKey(category));
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map ||
        !const <int>[1, 2].contains(decoded['version']) ||
        (decoded['version'] == 2 && decoded['category'] != category) ||
        (decoded['category'] != null && decoded['category'] != category) ||
        !const <String>['staging', 'committed'].contains(decoded['phase'])) {
      throw const FormatException('提醒事务记录格式无效');
    }
    List<int> parseIds(Object? value, {bool transactional = false}) {
      if (value is! List ||
          value.any(
            (Object? id) =>
                id is! int ||
                id < 0 ||
                id > 0x7fffffff ||
                (transactional && id < 2000000000),
          )) {
        throw const FormatException('提醒事务 ID 列表无效');
      }
      final result = value.cast<int>();
      if (result.toSet().length != result.length) {
        throw const FormatException('提醒事务 ID 重复');
      }
      return result;
    }

    final oldIds = parseIds(decoded['oldIds']);
    final newIds = parseIds(
      decoded['newIds'],
      transactional: decoded['phase'] == 'staging',
    );
    if (oldIds.toSet().intersection(newIds.toSet()).isNotEmpty) {
      throw const FormatException('提醒事务新旧 ID 重叠');
    }
    return NotificationScheduleJournal(
      version: decoded['version'] as int,
      category: decoded['category'] is String
          ? decoded['category'] as String
          : null,
      phase: decoded['phase'] as String,
      oldIds: oldIds,
      newIds: newIds,
    );
  }

  @override
  Future<void> writeJournal(
    String category,
    NotificationScheduleJournal journal,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(journal.toJson());
    Object? writeFailure;
    try {
      if (await prefs.setString(_journalKey(category), encoded)) return;
      writeFailure = StateError('提醒事务记录写入返回失败');
    } catch (error) {
      writeFailure = error;
    }
    try {
      await prefs.reload();
      if (prefs.getString(_journalKey(category)) == encoded) return;
    } catch (verifyError) {
      throw StateError('提醒事务记录写入结果无法核实：$writeFailure；$verifyError');
    }
    throw StateError('提醒事务记录未能持久化：$writeFailure');
  }

  @override
  Future<String?> reloadAndReadJournalRaw(String category) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString(_journalKey(category));
  }

  @override
  Future<ContaminatedJournalEvidence?> inspectJournalEvidenceWithoutReload(
    String category,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_journalKey(category));
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final owner = decoded['category'];
    final version = decoded['version'];
    final legacyIds = <int>{
      if (decoded['oldIds'] is List)
        ...(decoded['oldIds'] as List<Object?>).whereType<int>(),
      if (decoded['newIds'] is List)
        ...(decoded['newIds'] as List<Object?>).whereType<int>(),
    };
    return (
      ownerCategory: owner is String ? owner : null,
      version: version == 1 ? 1 : (version is int ? version : null),
      legacyIds: legacyIds,
    );
  }

  @override
  Future<void> removeJournal(String category) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_journalKey(category))) {
      await prefs.reload();
      if (prefs.getString(_journalKey(category)) != null) {
        throw StateError('提醒事务记录未能清理');
      }
    }
  }

  @override
  Future<bool> hasActiveManifest(String category) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.containsKey(_activeKey(category));
  }

  @override
  Future<List<int>> readActiveIds(String category) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_activeKey(category)) ?? const <String>[];
    final ids = <int>[];
    for (final item in raw) {
      final id = int.tryParse(item);
      if (id == null || id < 0 || id > 0x7fffffff) {
        throw FormatException('已生效提醒 ID 无效：$category');
      }
      ids.add(id);
    }
    if (ids.toSet().length != ids.length) {
      throw FormatException('已生效提醒 ID 重复：$category');
    }
    return ids;
  }

  @override
  Future<void> writeActiveIds(String category, List<int> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = ids.map((int id) => '$id').toList();
    if (!await prefs.setStringList(_activeKey(category), encoded)) {
      await prefs.reload();
      if (!listEquals(prefs.getStringList(_activeKey(category)), encoded)) {
        throw StateError('已生效提醒清单未能持久化');
      }
    }
  }

  @override
  Future<List<SummaryScheduleEvidence>> readSummaryEvidence() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_summaryEvidencePref);
    if (raw == null || raw.isEmpty) return const <SummaryScheduleEvidence>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <SummaryScheduleEvidence>[];
      final records = <SummaryScheduleEvidence>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final key = item['logicalKey'] as String?;
        final scheduledAtMs = (item['scheduledAtMs'] as num?)?.toInt();
        final notificationId = (item['notificationId'] as num?)?.toInt();
        if (key == null || key.isEmpty || scheduledAtMs == null) continue;
        records.add((
          logicalKey: key,
          scheduledAtMs: scheduledAtMs,
          notificationId: notificationId,
        ));
      }
      return records;
    } on FormatException catch (error) {
      debugPrint('[Notification] summaryEvidence: ${error.runtimeType}');
      return const <SummaryScheduleEvidence>[];
    } on TypeError catch (error) {
      debugPrint('[Notification] summaryEvidence: ${error.runtimeType}');
      return const <SummaryScheduleEvidence>[];
    }
  }

  @override
  Future<void> writeSummaryEvidence(
    List<SummaryScheduleEvidence> records,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _summaryEvidencePref,
      jsonEncode(<Map<String, Object?>>[
        for (final record in records)
          <String, Object?>{
            'logicalKey': record.logicalKey,
            'scheduledAtMs': record.scheduledAtMs,
            'notificationId': record.notificationId,
          },
      ]),
    );
  }

  @override
  Future<void> clearSummaryEvidence() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_summaryEvidencePref);
  }
}
