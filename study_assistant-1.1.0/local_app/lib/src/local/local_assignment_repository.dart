import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart' show debugPrint, listEquals;

import 'package:shared_preferences/shared_preferences.dart';

import '../models/account_identity.dart';
import '../models/assignment.dart';
import '../models/deadline_channel_ids.dart';
import '../models/course.dart';
import '../models/course_chapter_progress.dart';
import '../models/course_notice.dart';
import '../models/course_term_preferences.dart';
import '../models/backup_snapshot.dart';
import '../models/cloud_sync_state.dart';
import '../models/checkpoint_recovery_copy.dart';
import '../models/local_coursework_state.dart';
import '../models/personal_workspace.dart';
import '../models/pinned_assignments.dart';
import '../models/study_notebook.dart';
import '../models/sync_watermark_state.dart';
import '../models/home_filters.dart';
import '../services/reminder_rule_store.dart';
import '../services/background_reminder_gateway.dart';
import '../services/background_check_settings.dart';
import '../services/coursework_deadline.dart';
import '../services/manual_cloud_sync_engine.dart';
import 'sync_timing_recorder.dart';

const int _kRepoIsolateJsonThreshold = 32 * 1024;

int _estimateJsonChars(Object? node,
    {int limit = _kRepoIsolateJsonThreshold + 1}) {
  var total = 0;
  void visit(Object? value) {
    if (total >= limit) return;
    if (value == null) {
      total += 4;
    } else if (value is String) {
      total += value.length + 2;
    } else if (value is num || value is bool) {
      total += 8;
    } else if (value is List) {
      total += 2;
      for (final item in value) {
        visit(item);
        if (total >= limit) return;
      }
    } else if (value is Map) {
      total += 2;
      for (final entry in value.entries) {
        total += entry.key.toString().length + 4;
        visit(entry.value);
        if (total >= limit) return;
      }
    } else {
      total += 16;
    }
  }

  visit(node);
  return total;
}

String _encodeAndVerifyNotebookStatic(Map<String, dynamic> payload) {
  final raw = jsonEncode(payload);
  StudyNotebook.decode(raw);
  return raw;
}

String _encodeAndVerifyPersonalStatic(Map<String, dynamic> payload) {
  final raw = jsonEncode(payload);
  PersonalWorkspace.decode(raw);
  return raw;
}

String _encodeAndVerifyNoticesStatic(Map<String, dynamic> payload) {
  final raw = jsonEncode(payload);
  CourseNoticeCollection.decode(raw);
  return raw;
}

String _encodeAndVerifyChaptersStatic(Map<String, dynamic> payload) {
  final raw = jsonEncode(payload);
  CourseChapterCatalog.decode(raw);
  return raw;
}

String _encodeJournalStatic(Map<String, dynamic> payload) {
  final raw = jsonEncode(payload);
  final decoded = jsonDecode(raw);
  if (decoded is! Map<String, dynamic> ||
      decoded['records'] is! List ||
      decoded['hidden'] is! List) {
    throw const FormatException('本机课业记录写前校验失败');
  }
  return raw;
}

bool _isFakeAsyncWidgetTestZone() {
  var inDebugOrTest = false;
  assert(() {
    inDebugOrTest = true;
    return true;
  }());
  if (!inDebugOrTest) return false;
  final probe = Timer(Duration.zero, () {});
  final isFake = probe.runtimeType.toString().contains('Fake');
  probe.cancel();
  return isFake;
}

Future<String> _encodeVerifiedPayload(
  Map<String, dynamic> payload,
  String Function(Map<String, dynamic>) encodeAndVerify,
) {
  if (!_isFakeAsyncWidgetTestZone() &&
      _estimateJsonChars(payload) > _kRepoIsolateJsonThreshold) {
    return SyncTimingRecorder.runInIsolate(() => encodeAndVerify(payload));
  }
  return Future<String>.value(encodeAndVerify(payload));
}

/// A journal or course write could not be confirmed against durable storage.
///
/// The preference plugin updates its in-process cache before the platform
/// write completes, so a failed write must be verified with
/// [SharedPreferences.reload] before callers decide that nothing was stored.
class LocalStorageWriteException implements Exception {
  const LocalStorageWriteException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The operation succeeded, but lease cleanup was not confirmed.
class LocalStorageLeaseReleaseException extends StateError {
  LocalStorageLeaseReleaseException(Object error)
      : super('本机数据已写入，但写租约释放未确认：$error');
}

/// The ordered v2 pins are durable, but their legacy mirror was not saved.
class LocalPinMirrorWriteException extends StateError {
  LocalPinMirrorWriteException(Object error)
      : super('置顶已保存，但旧版兼容记录写入未确认：$error');
}

/// A serialized write was aborted because the active account or native session
/// changed before the transaction could commit.
class StaleSessionWriteException extends StateError {
  StaleSessionWriteException(super.message);
}

typedef CloudSyncSettings = ({
  CloudSyncMetadata? metadata,
  bool alternateKey,
});

/// A notebook and its synchronization state as observed under the write lock.
class CloudSyncLocalSnapshot {
  const CloudSyncLocalSnapshot._(
    this.notebook,
    this.settings,
    this._notebookRaw,
    this._settingsRaw,
  );

  final StudyNotebook notebook;
  final CloudSyncSettings settings;
  final String? _notebookRaw;
  final String? _settingsRaw;
}

class CloudSettingsLocalSnapshot {
  const CloudSettingsLocalSnapshot._(this.pins, this.courses, this._values);

  final PinnedAssignments pins;
  final CourseTermPreferences courses;
  final Map<String, Object?> _values;
  String? get metadataRaw =>
      _values[LocalAssignmentRepository._cloudSettingsMetaKey] as String?;
}

class LocalAssignmentRepository {
  LocalAssignmentRepository({
    BackgroundReminderGateway backgroundReminderGateway =
        const BackgroundReminderGateway(),
    String? writeLeaseOwner,
    DateTime Function()? clock,
  })  : _backgroundReminderGateway = backgroundReminderGateway,
        _clock = clock ?? DateTime.now,
        _writeOwner = writeLeaseOwner ??
            'repository-${(clock ?? DateTime.now)().microsecondsSinceEpoch}-'
                '${Random().nextInt(1 << 31)}';

  final BackgroundReminderGateway _backgroundReminderGateway;
  final DateTime Function() _clock;
  final String _writeOwner;

  DateTime _now() => _clock();

  bool crossEngineLockEnabled = false;
  int _identityConflictCount = 0;
  Set<String> _identityConflictSources = {};
  final Map<String, String> _lastVerifiedRawByKey = <String, String>{};

  /// Ambiguous identities retained by the most recent successful merge.
  int get identityConflictCount => _identityConflictCount;
  Set<String> get identityConflictSources =>
      Set.unmodifiable(_identityConflictSources);
  static const _key = 'chaoxing_journal_v2';
  static const _personalKey = 'personal_workspace_v1';
  static const _notebookKey = 'notebook_v1';
  static const _cloudSyncMetaKey = 'cloud_sync_meta_v1';
  static const _cloudSettingsMetaKey = 'cloud_sync_settings_meta_v1';
  static const _notebookRecoveryWarning =
      '部分个人待办与学期归档无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。';
  static const _homeFiltersKey = 'home_filters_v1';
  static const _noticesKey = 'course_notices_v1';
  static const _chaptersKey = 'course_chapters_v1';
  static const _pinnedKey = 'pinned_assignment_ids_v1';
  static const _pinnedV2Key = 'pinned_assignments_v2';
  static const _pinnedRecoveryWarning =
      '部分置顶记录无法读取，原始数据已保留备份；本次以空列表临时显示，请勿覆盖原数据。';
  static const _courseworkStateKey = 'local_coursework_state_v1';
  static const _courseworkRecoveryWarning =
      '部分个人课业状态无法读取，原始数据已保留备份；本次以空状态临时显示，请勿覆盖原数据。';
  static const _courseTermPreferencesKey = 'course_term_preferences_v1';
  static const _courseTermRecoveryWarning =
      '部分课程学期与归档设置无法读取，原始数据已保留备份；本次以自动推断临时显示，请勿覆盖原数据。';
  static const _syncWatermarkKey = 'sync_watermarks_v1';
  static const _legacyHistoricalSweepKeys = [
    'historical_sweep_state_v1',
    'historical_sweep_state_v1_recovery_backup',
    'historical_sweep_state_v1_recovery_backups',
  ];
  static const _acknowledgedDeadlineChangesKey =
      'acknowledged_deadline_changes_v1';
  static const allowUrgentNightBreakthroughKey =
      'allow_urgent_deadline_night_breakthrough_v1';
  static const deadlineNotificationChannelKey =
      'deadline_notification_channel_v1';
  static const deadlineChannelV2AutoMigratedKey =
      'deadline_channel_v2_auto_migrated_v1';
  static const deadlineChannelV3AutoMigratedKey =
      'deadline_channel_v3_auto_migrated_v1';
  static const _maxAcknowledgedDeadlineChanges = 300;
  static const _acknowledgedDeadlineRecoveryWarning =
      '部分时间变更已读状态无法读取，原始数据已保留备份；本次以未确认状态临时显示，请勿覆盖原数据。';
  static const _maxAdditionalRecoveryBackups = 3;
  static const _maxRecoveryValueBytes = 4 * 1024 * 1024;
  static const _recoveryWriteFailedWarning =
      '恢复副本写入失败，恢复副本未保存；原始损坏数据仍保留在本机，已停止写入。请检查本机存储空间，不要清除应用数据。';
  // Old app versions stored account-independent data in three preferences.
  static const _oldItems = 'local_assignments';
  static const _oldSync = 'local_last_sync_at';
  static const _oldHidden = 'local_hidden_completed_assignment_ids';
  static const _ownerKey = 'journal_account_owner';
  static const _switchKey = 'journal_account_switch';
  static const _switchRecoveryKey = '${_switchKey}_recovery_backup';
  static const _switchRecoveryHistoryKey = '${_switchKey}_recovery_backups';
  static const _switchRecoveryOwnerKey = '${_switchKey}_recovery_owner';
  static const _unverifiedActivePrefix = 'journal_account_unverified_active_';
  static const _unclaimed = 'unclaimed';
  static const _switchRecoveryWarning = '云同步检查点无法读取，原记录已备份，云同步和备份导出暂缓。';
  static const _archivePrefix = 'journal_account_archive_';
  static const _scopedKeys = [
    _key,
    _oldItems,
    _oldSync,
    _oldHidden,
    'course_refs',
    'unfollowed_courses',
    'reminder_offsets_minutes',
    'auto_sync_interval_minutes',
    'background_check_enabled_v1',
    'background_check_interval_minutes_v1',
    'notification_listener_enabled_v1',
    'new_assignment_reminder_enabled_v1',
    'background_check_legacy_migration_v1',
    'background_server_backoff_until_v1',
    'sync_attempt_at',
    'sync_data_at',
    'sync_report_v1',
    'assignment_changes_v1',
    _personalKey,
    _notebookKey,
    _cloudSyncMetaKey,
    _cloudSettingsMetaKey,
    _homeFiltersKey,
    _pinnedKey,
    _pinnedV2Key,
    _courseworkStateKey,
    _noticesKey,
    _chaptersKey,
    '${_key}_recovery_backup',
    '${_key}_recovery_backups',
    'course_refs_recovery_backup',
    '${_personalKey}_recovery_backup',
    '${_personalKey}_recovery_backups',
    '${_notebookKey}_recovery_backup',
    '${_notebookKey}_recovery_backups',
    '${_pinnedV2Key}_recovery_backup',
    '${_pinnedV2Key}_recovery_backups',
    '${_courseworkStateKey}_recovery_backup',
    '${_courseworkStateKey}_recovery_backups',
    _courseTermPreferencesKey,
    '${_courseTermPreferencesKey}_recovery_backup',
    '${_courseTermPreferencesKey}_recovery_backups',
    _syncWatermarkKey,
    ..._legacyHistoricalSweepKeys,
    _acknowledgedDeadlineChangesKey,
    '${_acknowledgedDeadlineChangesKey}_recovery_backup',
    '${_acknowledgedDeadlineChangesKey}_recovery_backups',
    allowUrgentNightBreakthroughKey,
    deadlineNotificationChannelKey,
    deadlineChannelV2AutoMigratedKey,
    deadlineChannelV3AutoMigratedKey,
    '${_noticesKey}_recovery_backup',
    '${_noticesKey}_recovery_backups',
    '${_chaptersKey}_recovery_backup',
    '${_chaptersKey}_recovery_backups',
  ];

  static String _owner(String account) => AccountIdentity.hash(account);

  Future<HomeFilters> loadHomeFilters() => _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.get(_homeFiltersKey);
        return HomeFilters.decode(raw is String ? raw : null);
      });

  Future<void> writeHomeFiltersInPrefs(
    SharedPreferences prefs,
    HomeFilters filters,
  ) async {
    await _require(prefs.setString(_homeFiltersKey, filters.encode()));
  }

  Future<void> saveHomeFilters(HomeFilters filters, String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account);
        try {
          await writeHomeFiltersInPrefs(prefs, filters);
        } catch (_) {
          // The plugin updates its cache before the platform write succeeds.
          // Reload so a failed preference cannot reappear on route restoration.
          await prefs.reload();
          rethrow;
        }
      });

  Future<PinnedAssignments> _readPinnedAssignments(
      SharedPreferences prefs) async {
    if (prefs.containsKey(_pinnedV2Key)) {
      return _readProtected(
        prefs,
        _pinnedV2Key,
        PinnedAssignments.decode,
        PinnedAssignments.empty,
        _pinnedRecoveryWarning,
      );
    }
    final legacy = (prefs.getStringList(_pinnedKey) ?? const <String>[])
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty);
    return PinnedAssignments.fromLegacyV1(legacy);
  }

  Future<({Object error, StackTrace stack})?> _writePinnedAssignments(
    SharedPreferences prefs,
    PinnedAssignments pins, {
    Future<bool> Function()? canCommit,
  }) async {
    await _protectExisting(
      prefs,
      _pinnedV2Key,
      PinnedAssignments.decode,
      _pinnedRecoveryWarning,
    );
    final raw = pins.encode();
    PinnedAssignments.decode(raw);
    if (canCommit != null && !await canCommit()) {
      throw StaleSessionWriteException('账号会话已变化，旧置顶写入已拒绝提交');
    }
    await _writeVerified(prefs, _pinnedV2Key, raw, '置顶状态保存失败');
    final sorted = pins.keys.toSet().toList()..sort();
    try {
      await _require(prefs.setStringList(_pinnedKey, sorted));
      return null;
    } catch (error, stack) {
      return (error: error, stack: stack);
    }
  }

  Future<PinnedAssignments> loadPinnedAssignments(String account) =>
      runScopedWrite(_readPinnedAssignments, account: account);

  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    final mirrorFailure = await runScopedWrite(
      (prefs) => _writePinnedAssignments(prefs, pins, canCommit: canCommit),
      account: account,
      canCommit: canCommit,
    );
    if (mirrorFailure != null) {
      Error.throwWithStackTrace(
        LocalPinMirrorWriteException(mirrorFailure.error),
        mirrorFailure.stack,
      );
    }
  }

  Future<Set<String>> loadPinnedIds(String account) async =>
      (await loadPinnedAssignments(account)).keys.toSet();

  Future<void> savePinnedIds(Set<String> ids, String account) =>
      savePinnedAssignments(PinnedAssignments.fromLegacyV1(ids), account);

  Future<LocalCourseworkState> _readCourseworkState(SharedPreferences prefs) =>
      _readProtected(
        prefs,
        _courseworkStateKey,
        LocalCourseworkState.decode,
        LocalCourseworkState.empty,
        _courseworkRecoveryWarning,
      );

  Future<void> writeCourseworkStateInPrefs(
    SharedPreferences prefs,
    LocalCourseworkState state,
  ) async {
    await _protectExisting(
      prefs,
      _courseworkStateKey,
      LocalCourseworkState.decode,
      _courseworkRecoveryWarning,
    );
    final raw = state.encode();
    LocalCourseworkState.decode(raw);
    await _writeVerified(prefs, _courseworkStateKey, raw, '个人课业状态保存失败');
  }

  Future<LocalCourseworkState> loadCourseworkState(String account,
          {Future<bool> Function()? canCommit}) =>
      runScopedWrite(
        _readCourseworkState,
        account: account,
        canCommit: canCommit,
      );

  Future<void> saveCourseworkState(
    LocalCourseworkState state,
    String account,
  ) =>
      runScopedWrite(
        (prefs) => writeCourseworkStateInPrefs(prefs, state),
        account: account,
      );

  Future<LocalCourseworkState> mutateCourseworkState(
    String account, {
    required Future<bool> Function() canCommit,
    required Future<LocalCourseworkState> Function(
      LocalCourseworkState current,
      Object? settingsMetadata,
    ) transform,
  }) =>
      runScopedWrite((prefs) async {
        final current = await _readCourseworkState(prefs);
        final raw = prefs.get(_cloudSettingsMetaKey);
        final updated = await transform(current, raw);
        if (updated != current) {
          if (!await canCommit()) throw StaleSessionWriteException('课业状态会话已变化');
          await writeCourseworkStateInPrefs(prefs, updated);
        }
        return updated;
      }, account: account, canCommit: canCommit);

  Future<CourseTermPreferences> _readCourseTermPreferences(
          SharedPreferences prefs) =>
      _readProtected(
        prefs,
        _courseTermPreferencesKey,
        CourseTermPreferences.decode,
        CourseTermPreferences.empty,
        _courseTermRecoveryWarning,
      );

  Future<void> writeCourseTermPreferencesInPrefs(
    SharedPreferences prefs,
    CourseTermPreferences value,
  ) async {
    await _protectExisting(
      prefs,
      _courseTermPreferencesKey,
      CourseTermPreferences.decode,
      _courseTermRecoveryWarning,
    );
    final raw = value.encode();
    CourseTermPreferences.decode(raw);
    await _writeVerified(
      prefs,
      _courseTermPreferencesKey,
      raw,
      '课程学期与归档设置保存失败',
    );
  }

  Future<CourseTermPreferences> loadCourseTermPreferences(String account) =>
      runScopedWrite(_readCourseTermPreferences, account: account);

  Future<void> saveCourseTermPreferences(
    CourseTermPreferences value,
    String account,
  ) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account);
        await writeCourseTermPreferencesInPrefs(prefs, value);
      });

  SyncWatermarkState _readSyncWatermarks(SharedPreferences prefs) {
    final raw = prefs.get(_syncWatermarkKey);
    if (raw is! String) return const SyncWatermarkState.empty();
    try {
      return SyncWatermarkState.decode(raw);
    } on FormatException {
      // Derived cache only. Rebuild it from the next valid server list.
      return const SyncWatermarkState.empty();
    }
  }

  Future<SyncWatermarkState> loadSyncWatermarks(String account) =>
      runScopedWrite((prefs) async => _readSyncWatermarks(prefs),
          account: account);

  Future<void> saveSyncWatermarks(
    SyncWatermarkState updates,
    String account, {
    Future<bool> Function()? canCommit,
  }) =>
      runScopedWrite((prefs) async {
        final current = _readSyncWatermarks(prefs);
        final raw = SyncWatermarkState(
          {
            ...current.courses,
            ...updates.courses,
          },
          v3FormalConfirmedAtUtc: updates.v3FormalHintUpdated
              ? updates.v3FormalConfirmedAtUtc
              : current.v3FormalConfirmedAtUtc,
        ).encode();
        SyncWatermarkState.decode(raw);
        await _writeVerified(prefs, _syncWatermarkKey, raw, '增量同步缓存保存失败');
      }, account: account, canCommit: canCommit);

  Future<void> purgeLegacyHistoricalSweepKeys(String account) =>
      runScopedWrite((prefs) async {
        for (final key in _legacyHistoricalSweepKeys) {
          if (prefs.containsKey(key)) await _require(prefs.remove(key));
        }
      }, account: account);

  static Set<String> _decodeAcknowledgedDeadlineChanges(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['version'] != 1 || decoded['ids'] is! List) {
      throw const FormatException('时间变更确认状态格式无效');
    }
    final ids = <String>{};
    for (final item in decoded['ids'] as List) {
      if (item is! String || item.trim().isEmpty) {
        throw const FormatException('时间变更确认标识无效');
      }
      ids.add(item.trim());
    }
    return ids;
  }

  static String _encodeAcknowledgedDeadlineChanges(
      Iterable<String> orderedIds) {
    final unique = <String>[];
    final seen = <String>{};
    for (final raw in orderedIds) {
      final id = raw.trim();
      if (id.isEmpty || !seen.add(id)) continue;
      unique.add(id);
      if (unique.length >= _maxAcknowledgedDeadlineChanges) break;
    }
    return jsonEncode({'version': 1, 'ids': unique});
  }

  Future<Set<String>> readAcknowledgedDeadlineChangeIdsInPrefs(
    SharedPreferences prefs,
  ) =>
      _readProtected(
        prefs,
        _acknowledgedDeadlineChangesKey,
        _decodeAcknowledgedDeadlineChanges,
        () => <String>{},
        _acknowledgedDeadlineRecoveryWarning,
      );

  Future<Set<String>> loadAcknowledgedDeadlineChangeIds(String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account);
        return readAcknowledgedDeadlineChangeIdsInPrefs(prefs);
      });

  Future<void> writeAcknowledgedDeadlineChangeIdsInPrefs(
    SharedPreferences prefs,
    Iterable<String> orderedIds,
  ) async {
    await _protectExisting(
      prefs,
      _acknowledgedDeadlineChangesKey,
      _decodeAcknowledgedDeadlineChanges,
      _acknowledgedDeadlineRecoveryWarning,
    );
    final raw = _encodeAcknowledgedDeadlineChanges(orderedIds);
    _decodeAcknowledgedDeadlineChanges(raw);
    await _writeVerified(
      prefs,
      _acknowledgedDeadlineChangesKey,
      raw,
      '时间变更确认状态保存失败',
    );
  }

  Future<bool> loadAllowUrgentNightBreakthrough(String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account);
        final raw = prefs.get(allowUrgentNightBreakthroughKey);
        return raw is bool ? raw : false;
      });

  Future<void> writeAllowUrgentNightBreakthroughInPrefs(
    SharedPreferences prefs,
    bool enabled,
  ) async {
    Object? writeError;
    try {
      if (await prefs.setBool(allowUrgentNightBreakthroughKey, enabled)) return;
      writeError = '原生写入未确认';
    } catch (error) {
      writeError = error;
    }
    try {
      await prefs.reload();
    } catch (reloadError) {
      throw LocalStorageWriteException('夜间静音穿透设置保存结果未确认；重新读取也失败：$reloadError');
    }
    if (prefs.get(allowUrgentNightBreakthroughKey) == enabled) return;
    throw LocalStorageWriteException('夜间静音穿透设置保存失败：$writeError');
  }

  static String? normalizeDeadlineChannelId(String? raw) =>
      DeadlineChannelIds.normalizeDeadlineChannelId(raw);

  Future<String?> loadDeadlineChannelId(String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account);
        final raw = prefs.get(deadlineNotificationChannelKey);
        return raw is String ? normalizeDeadlineChannelId(raw) : null;
      });

  Future<void> writeDeadlineChannelIdInPrefs(
    SharedPreferences prefs,
    String channelId,
  ) async {
    final normalized = normalizeDeadlineChannelId(channelId);
    if (normalized == null) {
      throw ArgumentError.value(channelId, 'channelId', '未知的截止提醒通知渠道');
    }
    Object? writeError;
    try {
      if (await prefs.setString(deadlineNotificationChannelKey, normalized)) {
        return;
      }
      writeError = '原生写入未确认';
    } catch (error) {
      writeError = error;
    }
    try {
      await prefs.reload();
    } catch (reloadError) {
      throw LocalStorageWriteException('截止通知渠道保存结果未确认；重新读取也失败：$reloadError');
    }
    if (prefs.get(deadlineNotificationChannelKey) == normalized) return;
    throw LocalStorageWriteException('截止通知渠道保存失败：$writeError');
  }

  Future<StudyNotebook> loadNotebook() => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(p);
        return _readProtected(
          p,
          _notebookKey,
          StudyNotebook.decode,
          StudyNotebook.new,
          _notebookRecoveryWarning,
        );
      });
  Future<void> saveNotebook(StudyNotebook value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(p);
        _checkOwner(p, account);
        if (p.containsKey(_cloudSyncMetaKey)) {
          throw const LocalStorageWriteException('云同步已启用，请基于最新本机待办编辑');
        }
        await _protectExisting(
          p,
          _notebookKey,
          StudyNotebook.decode,
          _notebookRecoveryWarning,
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          _encodeAndVerifyNotebookStatic,
        );
        _checkOwner(p, account);
        await _writeVerified(p, _notebookKey, raw, '个人待办与学期归档保存失败');
      });

  static CloudSyncSettings _decodeCloudSyncSettings(String? raw) {
    if (raw == null) return (metadata: null, alternateKey: false);
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid cloud sync settings');
    }
    final alternate = json.remove('alternateKey');
    if (alternate is! bool) {
      throw const FormatException('Invalid cloud sync key slot');
    }
    return (
      metadata: CloudSyncMetadata.fromJson(json),
      alternateKey: alternate,
    );
  }

  static String? _readCloudSyncString(SharedPreferences p, String key) {
    final value = p.get(key);
    if (value == null || value is String) return value as String?;
    throw const FormatException('Invalid persisted cloud sync value');
  }

  static CloudSyncLocalSnapshot _readCloudSyncSnapshot(SharedPreferences p) {
    final notebookRaw = _readCloudSyncString(p, _notebookKey);
    final settingsRaw = _readCloudSyncString(p, _cloudSyncMetaKey);
    return CloudSyncLocalSnapshot._(
      notebookRaw == null ? StudyNotebook() : StudyNotebook.decode(notebookRaw),
      _decodeCloudSyncSettings(settingsRaw),
      notebookRaw,
      settingsRaw,
    );
  }

  Future<CloudSyncSettings> loadCloudSyncSettings(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite(
        (p) async => _decodeCloudSyncSettings(
            _readCloudSyncString(p, _cloudSyncMetaKey)),
        account: account,
        canCommit: canCommit,
      );

  Future<CloudSyncLocalSnapshot> loadCloudSyncSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite(
        (p) async => _readCloudSyncSnapshot(p),
        account: account,
        canCommit: canCommit,
      );

  Future<
      ({
        CloudSyncLocalSnapshot cloud,
        PinnedAssignments pins,
        CourseTermPreferences courses,
        LocalCourseworkState coursework,
      })> loadCloudPublication(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite((prefs) async {
        final cloud = _readCloudSyncSnapshot(prefs);
        final pins = await _readPinnedAssignments(prefs);
        final courses = await _readCourseTermPreferences(prefs);
        final coursework = await _readCourseworkState(prefs);
        if (_publicationKeys.any(_recoveryStatusByKey.containsKey)) {
          throw const LocalStorageWriteException('本机记录待恢复，已跳过云同步状态重载');
        }
        return (
          cloud: cloud,
          pins: pins,
          courses: courses,
          coursework: coursework
        );
      }, account: account, canCommit: canCommit);

  Future<(StudyNotebook, CloudSyncSettings)> saveTrackedNotebook(
    String account,
    StudyNotebook Function(StudyNotebook) update, {
    required DateTime now,
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite(
        (p) async {
          if (!p.containsKey(_cloudSyncMetaKey)) {
            final current = await _readProtected(
              p,
              _notebookKey,
              StudyNotebook.decode,
              StudyNotebook.new,
              _notebookRecoveryWarning,
            );
            await _checkSyncCommit(canCommit);
            final raw = await _encodeVerifiedPayload(
              update(current).toJson(),
              _encodeAndVerifyNotebookStatic,
            );
            await _checkSyncCommit(canCommit);
            _checkOwner(p, account);
            await _writeVerified(p, _notebookKey, raw, '个人待办与学期归档保存失败');
            return (
              StudyNotebook.decode(raw),
              (metadata: null, alternateKey: false)
            );
          }
          final current = _readCloudSyncSnapshot(p);
          await _checkSyncCommit(canCommit);
          final (next, settings) =
              _trackManualChanges(current, update(current.notebook), now);
          final saved = await _writeCloudPair(
            p,
            next,
            settings,
            canCommit: canCommit,
          );
          return (StudyNotebook.decode(saved), settings);
        },
        account: account,
        canCommit: canCommit,
      );

  Future<void> commitCloudSyncSnapshot(
    String account,
    CloudSyncLocalSnapshot expected,
    StudyNotebook notebook,
    CloudSyncSettings settings, {
    required Future<bool> Function() canCommit,
    Future<void> Function()? stageKey,
    void Function()? didCommit,
  }) =>
      runScopedWrite(
        (p) async {
          if (p.get(_notebookKey) != expected._notebookRaw ||
              p.get(_cloudSyncMetaKey) != expected._settingsRaw) {
            throw StaleSessionWriteException('同步期间本机待办或设置已变化');
          }
          await _writeCloudPair(
            p,
            notebook,
            settings,
            canCommit: canCommit,
            stageKey: stageKey,
          );
          didCommit?.call();
        },
        account: account,
        canCommit: canCommit,
      );

  Future<CloudSettingsLocalSnapshot> loadCloudSettingsSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite((prefs) async {
        final pins = await _readPinnedAssignments(prefs);
        final courses = await _readCourseTermPreferences(prefs);
        if (recoveryWarning != null) {
          throw const LocalStorageWriteException('本机记录待恢复，已跳过设置同步');
        }
        _readCloudSyncString(prefs, _cloudSettingsMetaKey);
        return CloudSettingsLocalSnapshot._(pins, courses, {
          for (final key in _settingsCheckpointKeys)
            key: key == _pinnedKey ? prefs.getStringList(key) : prefs.get(key),
        });
      }, account: account, canCommit: canCommit);

  Future<CloudSettingsLocalSnapshot> saveCloudSettingsProgress(
    String account,
    CloudSettingsLocalSnapshot expected,
    String metadata, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite((prefs) async {
        _checkSettingsSnapshot(prefs, expected);
        await _writeVerified(
            prefs, _cloudSettingsMetaKey, metadata, '设置同步发件箱保存失败');
        return CloudSettingsLocalSnapshot._(expected.pins, expected.courses, {
          ...expected._values,
          _cloudSettingsMetaKey: metadata,
        });
      }, account: account, canCommit: canCommit);

  Future<bool> commitCloudSettingsSnapshot(
    String account,
    CloudSettingsLocalSnapshot expected,
    PinnedAssignments pins,
    CourseTermPreferences courses,
    String metadata, {
    required Future<bool> Function() canCommit,
    Map<String, CourseworkSyncChange> courseworkChanges = const {},
    void Function(LocalCourseworkState)? didCommit,
  }) =>
      runScopedWrite((prefs) async {
        _checkSettingsSnapshot(prefs, expected);
        final coursework = await _readCourseworkState(prefs);
        if (recoveryWarning != null) {
          throw const LocalStorageWriteException('本机记录待恢复，已跳过设置同步');
        }
        final workEntries = {...coursework.entries};
        for (final change in courseworkChanges.entries) {
          if (workEntries[change.key] != change.value.before) return false;
          if (change.value.after case final row?) {
            workEntries[change.key] = row;
          } else {
            workEntries.remove(change.key);
          }
        }
        if (workEntries.length > LocalCourseworkState.maxEntries) return false;
        final nextWork = LocalCourseworkState(entries: workEntries);
        final pinRaw = pins.encode();
        final courseRaw = courses.encode();
        final mirror = pins.keys.toList()..sort();
        PinnedAssignments.decode(pinRaw);
        CourseTermPreferences.decode(courseRaw);
        final values = {
          _pinnedV2Key: pinRaw,
          _pinnedKey: mirror,
          _courseTermPreferencesKey: courseRaw,
          _cloudSettingsMetaKey: metadata,
          if (nextWork != coursework) _courseworkStateKey: nextWork.encode(),
        };
        bool changed(String key) =>
            !_samePreference(prefs.get(key), values[key]);
        final keys = [
          ..._settingsCheckpointKeys,
          if (nextWork != coursework) _courseworkStateKey,
        ];
        if (keys.any(changed)) {
          await _writeSyncCheckpoint(prefs, keys, canCommit, settings: true,
              (check) async {
            for (final key in keys.where(changed)) {
              await check();
              if (key == _courseworkStateKey) {
                await writeCourseworkStateInPrefs(prefs, nextWork);
                continue;
              }
              final value = values[key]!;
              if (value is String) {
                await _writeVerified(prefs, key, value, '设置同步本机记录保存失败');
              } else if (!await prefs.setStringList(
                  key, value as List<String>)) {
                throw const LocalStorageWriteException('设置同步旧版置顶镜像保存失败');
              }
            }
          });
        }
        didCommit?.call(nextWork);
        return true;
      }, account: account, canCommit: canCommit);

  Future<void> clearCloudSettingsMetadata(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite(
        (prefs) => _removeVerified(prefs, _cloudSettingsMetaKey),
        account: account,
        canCommit: canCommit,
      );

  static bool _samePreference(Object? a, Object? b) =>
      a is List && b is List ? listEquals(a, b) : a == b;

  static void _checkSettingsSnapshot(
      SharedPreferences prefs, CloudSettingsLocalSnapshot expected) {
    for (final key in _settingsCheckpointKeys) {
      if (!_samePreference(prefs.get(key), expected._values[key])) {
        throw StaleSessionWriteException('设置同步期间本机记录已变化');
      }
    }
  }

  static (StudyNotebook, CloudSyncSettings) _trackManualChanges(
    CloudSyncLocalSnapshot current,
    StudyNotebook next,
    DateTime now,
  ) {
    final metadata = current.settings.metadata;
    if (metadata == null) return (next, current.settings);
    final previous = {
      for (final entry in current.notebook.entries) entry.id: entry
    };
    final dirty = {...metadata.dirtyEntryIds};
    final tombstones = {...metadata.tombstones};
    final utc = now.toUtc();
    final entries = <ManualEntry>[];
    for (final entry in next.entries) {
      final old = previous.remove(entry.id);
      if (old != null &&
          ManualCloudSyncEngine.payloadHash(old) ==
              ManualCloudSyncEngine.payloadHash(entry)) {
        final previousTime = old.updatedAt;
        final nextTime = entry.updatedAt;
        entries.add(previousTime != null &&
                (nextTime == null || nextTime.isBefore(previousTime))
            ? entry.copyWith(updatedAt: previousTime)
            : entry);
        continue;
      }
      if (isCloudSyncEntryId(entry.id)) {
        dirty.add(entry.id);
        // A portable backup can reintroduce a deleted ID. Keep the confirmed
        // tombstone so the engine preserves that content under a conflict ID.
        if (metadata.itemVersions[entry.id]?.deleted != true) {
          tombstones.remove(entry.id);
        }
      }
      final prior = old?.updatedAt?.toUtc();
      var updatedAt = utc;
      if (prior != null && !utc.isAfter(prior)) {
        updatedAt = prior.add(const Duration(microseconds: 1));
        if (updatedAt.year > 2200) updatedAt = prior;
      }
      entries.add(entry.copyWith(updatedAt: updatedAt));
    }
    for (final id in previous.keys.where(isCloudSyncEntryId)) {
      if (metadata.itemVersions[id]?.deleted == true) {
        dirty.remove(id);
      } else {
        dirty.add(id);
        tombstones[id] = utc;
      }
    }
    return (
      next.withEntries(entries),
      (
        metadata:
            metadata.copyWith(dirtyEntryIds: dirty, tombstones: tombstones),
        alternateKey: current.settings.alternateKey,
      ),
    );
  }

  static String? _encodeCloudSyncSettings(CloudSyncSettings settings) {
    final metadata = settings.metadata;
    return metadata == null
        ? null
        : jsonEncode(
            {...metadata.toJson(), 'alternateKey': settings.alternateKey});
  }

  static const _notebookCheckpointKeys = [_notebookKey, _cloudSyncMetaKey];
  static const _settingsCheckpointKeys = [
    _pinnedV2Key,
    _pinnedKey,
    _courseTermPreferencesKey,
    _cloudSettingsMetaKey,
  ];
  static const _notebookCheckpointMarker = 'notebookTransaction';
  static const _settingsCheckpointMarker = 'settingsTransaction';

  Future<String> _writeCloudPair(
    SharedPreferences p,
    StudyNotebook notebook,
    CloudSyncSettings settings, {
    Future<bool> Function()? canCommit,
    Future<void> Function()? stageKey,
  }) async {
    final notebookRaw = await _encodeVerifiedPayload(
      notebook.toJson(),
      _encodeAndVerifyNotebookStatic,
    );
    final settingsRaw = _encodeCloudSyncSettings(settings);
    if (stageKey != null) {
      await _checkSyncCommit(canCommit);
      await stageKey();
    }
    await _writeSyncCheckpoint(p, _notebookCheckpointKeys, canCommit,
        (check) async {
      await check();
      if (notebookRaw != p.getString(_notebookKey)) {
        await _writeVerified(p, _notebookKey, notebookRaw, '个人待办与学期归档保存失败');
      }
      await check();
      if (settingsRaw != p.getString(_cloudSyncMetaKey)) {
        if (settingsRaw == null) {
          await _removeVerified(p, _cloudSyncMetaKey);
        } else {
          await _writeVerified(
              p, _cloudSyncMetaKey, settingsRaw, '待办同步元数据保存失败');
        }
      }
    });
    return notebookRaw;
  }

  static Future<void> _checkSyncCommit(
      Future<bool> Function()? canCommit) async {
    if (canCommit != null && !await canCommit()) {
      throw StaleSessionWriteException('同步或账号会话已变化，旧写入已拒绝提交');
    }
  }

  Future<void> _writeSyncCheckpoint(
    SharedPreferences p,
    List<String> keys,
    Future<bool> Function()? canCommit,
    Future<void> Function(Future<void> Function() check) write, {
    bool settings = false,
  }) async {
    Future<void> check() => _checkSyncCommit(canCommit);
    await check();
    final before = <String, dynamic>{
      _notebookCheckpointMarker: true,
      if (settings) _settingsCheckpointMarker: true,
      'owner': p.getString(_ownerKey),
      'values': {
        for (final key in keys) key: p.get(key),
        // The old app recognizes the notebook marker and restores this pair.
        if (settings)
          for (final key in _notebookCheckpointKeys) key: p.get(key),
      },
    };
    final checkpoint = jsonEncode(before);
    await _writeVerified(p, _switchKey, checkpoint, '同步检查点保存失败');
    var removingCheckpoint = false;
    try {
      await write(check);
      await check();
      removingCheckpoint = true;
      await _removeVerified(p, _switchKey);
    } catch (error, stack) {
      _lastVerifiedRawByKey.clear();
      try {
        if (removingCheckpoint) {
          // The removal may have reached disk before reporting a failure.
          // Restore the checkpoint before attempting any writes to the pair.
          await _writeVerified(p, _switchKey, checkpoint, '同步检查点恢复失败');
        }
        await _restoreScope(p, before);
        await _removeVerified(p, _switchKey);
      } catch (rollbackError) {
        throw LocalStorageWriteException(
          '同步保存结果未确认：${rollbackError.runtimeType}',
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> _recoverNotebookCheckpoint(SharedPreferences p,
      {bool includeAccountSwitch = false}) async {
    _refreshCheckpointRecovery(p);
    final pending = p.get(_switchKey);
    if (pending == null) return;
    Map<String, dynamic>? snapshot;
    var recognizedSync = false;
    try {
      final decoded = pending is String ? jsonDecode(pending) : null;
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('本机检查点格式无效');
      }
      recognizedSync = decoded[_notebookCheckpointMarker] == true &&
          (!decoded.containsKey(_settingsCheckpointMarker) ||
              decoded[_settingsCheckpointMarker] == true) &&
          decoded['owner'] is String &&
          decoded['owner'] == p.getString(_ownerKey);
      final scope = _validateScope(p, decoded);
      if (!scope.sync && !includeAccountSwitch) return;
      snapshot = decoded;
    } on FormatException {
      final raw = pending is String ? pending : jsonEncode(pending);
      final oversized = utf8.encode(raw).length > _maxRecoveryValueBytes;
      if (!oversized) {
        try {
          await _backupDamagedValue(p, _switchKey, raw, _switchRecoveryWarning);
        } catch (_) {
          // The damaged source is expendable. Existing recovery copies stay.
          debugPrint('[JournalRecovery] checkpoint_backup_dropped=1');
          await p.reload();
        } finally {
          _recoveryStatusByKey.remove(_switchKey);
        }
      } else {
        debugPrint('[JournalRecovery] checkpoint_backup_dropped=1');
      }
      try {
        if (!p.containsKey(_switchRecoveryKey)) {
          await _writeVerified(
            p,
            _switchRecoveryKey,
            jsonEncode({
              'type': 'checkpoint_backup_unavailable',
              'size': oversized ? 'above_4_mib' : 'up_to_4_mib',
            }),
            '同步检查点备份失败',
          );
        }
        if (!recognizedSync) {
          final owner = p.getString(_ownerKey) ?? _unclaimed;
          await _writeVerified(
              p, _switchRecoveryOwnerKey, owner, '检查点恢复标记保存失败');
        }
      } catch (_) {
        // Keep the checkpoint as the durable fence if the marker cannot be written.
        debugPrint('[JournalRecovery] checkpoint_recovery_deferred=1');
        _refreshCheckpointRecovery(p, includePending: true);
        return;
      }
    }
    if (snapshot != null) {
      _lastVerifiedRawByKey.clear();
      await _restoreScope(p, snapshot);
    }
    await _removeVerified(p, _switchKey);
    _refreshCheckpointRecovery(p);
  }

  static Future<void> _removeVerified(SharedPreferences p, String key) async {
    try {
      if (await p.remove(key)) return;
    } catch (_) {
      // A platform error can be reported after the remove reached disk.
    }
    await p.reload();
    if (p.containsKey(key)) {
      throw LocalStorageWriteException('待办同步本机记录删除失败');
    }
  }

  Future<PersonalWorkspace> loadPersonalWorkspace() => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        return _readProtected(
          p,
          _personalKey,
          PersonalWorkspace.decode,
          PersonalWorkspace.new,
          '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
        );
      });
  Future<void> savePersonalWorkspace(PersonalWorkspace value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        _checkOwner(p, account);
        await _protectExisting(
          p,
          _personalKey,
          PersonalWorkspace.decode,
          '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          _encodeAndVerifyPersonalStatic,
        );
        _checkOwner(p, account);
        await _writeVerified(p, _personalKey, raw, '个人计划与记录保存失败');
      });

  Future<({PersonalWorkspace previous, PersonalWorkspace next})>
      updatePersonalWorkspace(
    String account,
    PersonalWorkspace Function(PersonalWorkspace) update, {
    required Future<bool> Function() canCommit,
  }) =>
          runScopedWrite((prefs) async {
            final previous = await _readProtected(
              prefs,
              _personalKey,
              PersonalWorkspace.decode,
              PersonalWorkspace.new,
              '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
            );
            if (_recoveryStatusByKey.containsKey(_personalKey)) {
              throw const LocalStorageWriteException('个人计划尚未恢复，已停止保存');
            }
            await _checkSyncCommit(canCommit);
            final raw = await _encodeVerifiedPayload(
              update(previous).toJson(),
              _encodeAndVerifyPersonalStatic,
            );
            await _checkSyncCommit(canCommit);
            _checkOwner(prefs, account);
            await _writeVerified(prefs, _personalKey, raw, '个人计划与记录保存失败');
            return (previous: previous, next: PersonalWorkspace.decode(raw));
          }, account: account, canCommit: canCommit);

  Future<CourseNoticeCollection> loadCourseNotices() => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        return _readProtected(
          p,
          _noticesKey,
          CourseNoticeCollection.decode,
          CourseNoticeCollection.new,
          '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
        );
      });

  Future<void> saveCourseNotices(
          CourseNoticeCollection value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        _checkOwner(p, account);
        await _protectExisting(
          p,
          _noticesKey,
          CourseNoticeCollection.decode,
          '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          _encodeAndVerifyNoticesStatic,
        );
        _checkOwner(p, account);
        await _writeVerified(p, _noticesKey, raw, '课程通知保存失败');
      });

  Future<CourseChapterCatalog> loadCourseChapters() => _serialized(() async {
        final p = await SharedPreferences.getInstance();
        return _readProtected(
          p,
          _chaptersKey,
          CourseChapterCatalog.decode,
          CourseChapterCatalog.new,
          '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
        );
      });

  Future<void> saveCourseChapters(CourseChapterCatalog value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        _checkOwner(p, account);
        await _protectExisting(
          p,
          _chaptersKey,
          CourseChapterCatalog.decode,
          '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          _encodeAndVerifyChaptersStatic,
        );
        _checkOwner(p, account);
        await _writeVerified(p, _chaptersKey, raw, '章节进度保存失败');
      });

  Future<T> _readProtected<T>(
    SharedPreferences prefs,
    String key,
    T Function(String) decode,
    T Function() fallback,
    String warning,
  ) async {
    final raw = prefs.getString(key);
    if (raw == null) {
      _lastVerifiedRawByKey.remove(key);
      return fallback();
    }
    try {
      final parsed = decode(raw);
      _lastVerifiedRawByKey[key] = raw;
      return parsed;
    } on FormatException {
      _lastVerifiedRawByKey.remove(key);
      await _backupDamagedValue(prefs, key, raw, warning);
      return fallback();
    } on TypeError {
      _lastVerifiedRawByKey.remove(key);
      await _backupDamagedValue(prefs, key, raw, warning);
      return fallback();
    }
  }

  Future<void> _protectExisting(
    SharedPreferences prefs,
    String key,
    Object? Function(String) decode,
    String warning,
  ) async {
    final raw = prefs.getString(key);
    if (raw == null) {
      _lastVerifiedRawByKey.remove(key);
      return;
    }
    if (_lastVerifiedRawByKey[key] == raw) return;
    try {
      decode(raw);
      _lastVerifiedRawByKey[key] = raw;
    } on FormatException {
      _lastVerifiedRawByKey.remove(key);
      await _backupDamagedValue(prefs, key, raw, warning);
    } on TypeError {
      _lastVerifiedRawByKey.remove(key);
      await _backupDamagedValue(prefs, key, raw, warning);
    }
  }

  void _checkOwner(
    SharedPreferences prefs,
    String account, {
    String message = '当前账号会话已变化，旧写入已拒绝提交',
  }) {
    if (account.trim().isEmpty ||
        prefs.getString(_ownerKey) != _owner(account) ||
        prefs.containsKey(_switchKey)) {
      throw StaleSessionWriteException(message);
    }
  }

  /// Runs an account-scoped preference or cross-engine side-effect inside the
  /// serialized repository queue (holding the native write lease when enabled),
  /// reloading preferences and verifying the commit gate and active account owner.
  Future<T> runScopedWrite<T>(
    Future<T> Function(SharedPreferences prefs) action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) =>
      _serialized(() async {
        if (canCommit != null && !await canCommit()) {
          throw StaleSessionWriteException(rejectedMessage);
        }
        final prefs = await SharedPreferences.getInstance();
        if (!crossEngineLockEnabled) {
          await prefs.reload();
        }
        await _recoverNotebookCheckpoint(prefs);
        if (account != null) {
          _checkOwner(prefs, account, message: rejectedMessage);
        } else if (prefs.containsKey(_switchKey)) {
          throw StaleSessionWriteException('账号本机记录切换未完成，请重新登录后恢复');
        }
        return action(prefs);
      });

  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        _checkOwner(prefs, account, message: '当前账号已变化，请重新打开备份页面');
        if (snapshot.owner != _owner(account)) throw StateError('此备份不属于当前账号');
      });

  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(prefs);
        _checkOwner(prefs, account, message: '当前账号已变化，请重新打开备份页面');
        if (recoveryWarning != null) {
          throw StateError('检测到本机数据恢复警告，当前数据不完整，已阻止导出。原始损坏数据仍保留在本机。');
        }
        final state = await _read();
        final backgroundSettings =
            await const BackgroundCheckSettingsStore().loadAndMigrate();
        final snapshot = BackupSnapshot.create(
            owner: _owner(account),
            createdAt: _now(),
            records: state.byId.values.toList(),
            courseTaskKeys: state.courseTaskKeys,
            hidden: state.hidden.intersection(state.byId.keys.toSet()),
            courses: await _loadCourses(account: account),
            unfollowed:
                (prefs.getStringList('unfollowed_courses') ?? []).toSet(),
            reminderOffsets: await ReminderRuleStore().loadOffsetsMinutes(),
            autoSyncIntervalMinutes: backgroundSettings.enabled
                ? backgroundSettings.intervalMinutes
                : 0,
            notebook: await _readProtected(
              prefs,
              _notebookKey,
              StudyNotebook.decode,
              StudyNotebook.new,
              '部分个人待办与学期归档无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
            ),
            personal: await _readProtected(
              prefs,
              _personalKey,
              PersonalWorkspace.decode,
              PersonalWorkspace.new,
              '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
            ),
            notices: await _readProtected(
              prefs,
              _noticesKey,
              CourseNoticeCollection.decode,
              CourseNoticeCollection.new,
              '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
            ),
            chapters: await _readProtected(
              prefs,
              _chaptersKey,
              CourseChapterCatalog.decode,
              CourseChapterCatalog.new,
              '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
            ),
            pinned: await _readPinnedAssignments(prefs),
            courseworkState: await _readCourseworkState(prefs),
            courseTermPreferences: await _readCourseTermPreferences(prefs));
        if (recoveryWarning != null) {
          throw StateError('检测到本机数据恢复警告，当前数据不完整，已阻止导出。原始损坏数据仍保留在本机。');
        }
        return snapshot;
      });

  /// Restore only absent records/preferences. Imported observations must be
  /// confirmed by a real sync before they can drive submission UI or reminders.
  Future<bool> restoreBackupSnapshot(
    BackupSnapshot snapshot,
    String account, {
    Future<Set<String>?> Function(Object? metadata)? syncedCourseworkKeys,
    Future<bool> Function()? canCommit,
  }) =>
      runScopedWrite((prefs) async {
        if (snapshot.owner != _owner(account)) throw StateError('此备份不属于当前账号');
        // Validate again at the trust boundary even for in-memory callers.
        final validated = BackupSnapshot.decode(snapshot.encode());
        final state = await _read();
        for (final a in validated.records) {
          if (state.byId.containsKey(a.id)) continue;
          state.byId[a.id] = Assignment(
              id: a.id,
              source: a.source,
              exam: a.exam,
              activityType: a.activityType,
              availability: a.availability,
              courseName: a.courseName,
              title: a.title,
              deadlineAt: a.deadlineAt,
              requirementsText: a.requirementsText,
              status: 'unknown',
              // A backup's device clock is not a new server observation. A
              // future source clock must never outrank the next real sync.
              lastSyncedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              deadlineTrusted: false,
              deadlineRawText: '备份记录，待同步确认',
              publishedAt: a.publishedAt,
              availableFromAt: a.availableFromAt,
              availableFromText: a.availableFromText);
          final taskKey = validated.courseTaskKeys[a.id];
          if (taskKey != null) state.courseTaskKeys[a.id] = taskKey;
          if (validated.hidden.contains(a.id)) state.hidden.add(a.id);
        }
        final courses = {
          for (final c in await _loadCourses(account: account)) c.key: c
        };
        for (final c in validated.courses) {
          final existing = courses[c.key];
          courses[c.key] =
              existing == null ? c : existing.mergeMissingMetadata(c);
        }
        final before = <String, dynamic>{
          'owner': prefs.getString(_ownerKey),
          'values': {
            for (final key in _scopedKeys)
              if (prefs.containsKey(key)) key: prefs.get(key)
          }
        };
        // The same durable checkpoint as account activation. On restart activation
        // repairs an interrupted restore before exposing any records.
        await _checkSyncCommit(canCommit);
        await _require(prefs.setString(_switchKey, jsonEncode(before)));
        try {
          await _save(state, canCommit: canCommit);
          await _checkSyncCommit(canCommit);
          await _require(prefs.setString('course_refs',
              jsonEncode(courses.values.map((c) => c.toJson()).toList())));
          await _checkSyncCommit(canCommit);
          if (!prefs.containsKey('unfollowed_courses')) {
            await _require(prefs.setStringList(
                'unfollowed_courses', validated.unfollowed.toList()));
          }
          if (!prefs.containsKey('reminder_offsets_minutes')) {
            await _require(prefs.setStringList('reminder_offsets_minutes',
                validated.reminderOffsets.map((v) => '$v').toList()));
          }
          // Sync interval is global: a historical account backup must not alter it.
          final local = await _readProtected(
            prefs,
            _personalKey,
            PersonalWorkspace.decode,
            PersonalWorkspace.new,
            '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
          );
          final imported = validated.personal;
          final keys =
              local.plans.map((p) => '${p.day}:${p.assignmentId}').toSet();
          final merged = PersonalWorkspace(
              work: {
                ...imported.work,
                ...local.work
              },
              plans: [
                ...local.plans,
                ...imported.plans
                    .where((p) => !keys.contains('${p.day}:${p.assignmentId}'))
              ],
              summaryEnabled: local.summaryEnabled,
              summaryHour: local.summaryHour,
              summaryMinute: local.summaryMinute);
          final encoded = merged.encode();
          PersonalWorkspace.decode(encoded);
          await _checkSyncCommit(canCommit);
          await _require(prefs.setString(_personalKey, encoded));
          final previousNotebook = await _readProtected(
            prefs,
            _notebookKey,
            StudyNotebook.decode,
            StudyNotebook.new,
            _notebookRecoveryWarning,
          );
          final rawSettings = prefs.getString(_cloudSyncMetaKey);
          final (notebook, settings) = _trackManualChanges(
            CloudSyncLocalSnapshot._(
              previousNotebook,
              _decodeCloudSyncSettings(rawSettings),
              prefs.getString(_notebookKey),
              rawSettings,
            ),
            previousNotebook.mergeMissing(validated.notebook),
            _now(),
          );
          final notebookRaw = notebook.encode();
          StudyNotebook.decode(notebookRaw);
          await _checkSyncCommit(canCommit);
          await _require(prefs.setString(_notebookKey, notebookRaw));
          await _checkSyncCommit(canCommit);
          final nextSettings = _encodeCloudSyncSettings(settings);
          if (nextSettings != null && nextSettings != rawSettings) {
            await _writeVerified(
                prefs, _cloudSyncMetaKey, nextSettings, '待办同步元数据保存失败');
          }
          final validEntryIds = {for (final e in notebook.entries) e.id};
          await _checkSyncCommit(canCommit);
          if (validated.notices.items.isNotEmpty) {
            final notices = (await _readProtected(
              prefs,
              _noticesKey,
              CourseNoticeCollection.decode,
              CourseNoticeCollection.new,
              '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
            ))
                .mergeImported(validated.notices, validEntryIds: validEntryIds);
            final noticesRaw = notices.encode();
            CourseNoticeCollection.decode(noticesRaw);
            await _require(prefs.setString(_noticesKey, noticesRaw));
          }
          if (validated.chapters.byCourse.isNotEmpty) {
            final chapters = (await _readProtected(
              prefs,
              _chaptersKey,
              CourseChapterCatalog.decode,
              CourseChapterCatalog.new,
              '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
            ))
                .mergeImported(validated.chapters,
                    validEntryIds: validEntryIds);
            final chaptersRaw = chapters.encode();
            CourseChapterCatalog.decode(chaptersRaw);
            await _require(prefs.setString(_chaptersKey, chaptersRaw));
          }
          if (validated.pinned.isNotEmpty || validated.pinned.manuallyOrdered) {
            final localPins = await _readPinnedAssignments(prefs);
            final mergedPins = localPins.mergeBackup(validated.pinned);
            final mirrorFailure =
                await _writePinnedAssignments(prefs, mergedPins);
            if (mirrorFailure != null) {
              Error.throwWithStackTrace(
                  mirrorFailure.error, mirrorFailure.stack);
            }
          }
          if (validated.courseworkState.isNotEmpty) {
            final localCoursework = await _readCourseworkState(prefs);
            final raw = prefs.get(_cloudSettingsMetaKey);
            final known = raw == null
                ? const <String>{}
                : await syncedCourseworkKeys?.call(raw);
            final mergedCoursework =
                CourseworkDeadline.reconcileWithAssignments(
              localCoursework.mergeBackup(
                validated.courseworkState,
                syncedCanonicalKeys: known ??
                    {
                      for (final key in localCoursework.entries.keys)
                        if (LocalCourseworkState.isSyncedKey(key)) key,
                    },
              ),
              state.byId.values,
              syncedCanonicalKeys: known,
              onAliasConflict: (_) => debugPrint(
                '[Coursework] Conflicting backup aliases retained',
              ),
            );
            await _checkSyncCommit(canCommit);
            await writeCourseworkStateInPrefs(prefs, mergedCoursework);
          }
          if (validated.courseTermPreferences.isNotEmpty) {
            final localTerms = await _readCourseTermPreferences(prefs);
            final mergedTerms = localTerms.mergeBackup(
              validated.courseTermPreferences,
            );
            await writeCourseTermPreferencesInPrefs(prefs, mergedTerms);
          }
          await _checkSyncCommit(canCommit);
          await _removeVerified(prefs, _switchKey);
          _lastVerifiedRawByKey.clear();
          return true;
        } catch (_) {
          _lastVerifiedRawByKey.clear();
          await _restoreScope(prefs, before);
          await _require(prefs.remove(_switchKey));
          rethrow;
        }
      },
          account: account,
          canCommit: canCommit,
          rejectedMessage: '当前账号已变化，请重新打开备份页面');

  // Archive before switching. A durable checkpoint restores the old active
  // scope if the process stops between individual SharedPreferences writes.
  Future<void> activateAccount(String account, {String? previousAccount}) =>
      _serialized(() async {
        recoveryWarning = null;
        _lastVerifiedRawByKey.clear();
        final prefs = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(prefs, includeAccountSwitch: true);
        final target = _owner(account);
        final current = prefs.getString(_ownerKey);
        if (current == target) return;
        if (prefs.containsKey(_switchKey)) {
          throw const LocalStorageWriteException('未能保存账号本机记录，原记录已保留');
        }
        final recoveryOwner = prefs.getString(_switchRecoveryOwnerKey);
        if (current == null && previousAccount?.trim() == account.trim()) {
          if (recoveryOwner == _unclaimed) {
            await _writeVerified(
                prefs, _switchRecoveryOwnerKey, target, '检查点恢复标记保存失败');
          }
          await _require(prefs.setString(_ownerKey, target));
          return;
        }
        final before = <String, dynamic>{
          'owner': current ??
              (previousAccount == null ? null : _owner(previousAccount)),
          'values': {
            for (final key in _scopedKeys)
              if (!_legacyHistoricalSweepKeys.contains(key) &&
                  prefs.containsKey(key))
                key: prefs.get(key)
          },
        };
        final archived = prefs.getString('$_archivePrefix$target');
        final after = archived == null
            ? <String, dynamic>{'owner': target, 'values': <String, dynamic>{}}
            : jsonDecode(archived) as Map<String, dynamic>;
        if (after['owner'] != target) throw StateError('账号本机记录归属不一致');
        final checkpoint = jsonEncode(before);
        final archivedValues =
            Map<String, dynamic>.of(before['values'] as Map<String, dynamic>)
              ..remove(_syncWatermarkKey);
        final source = before['owner'] ?? _unclaimed;
        final archiveKey = '$_archivePrefix$source';
        final archive = prefs.getString(archiveKey);
        final unverifiedScope = recoveryOwner == source ||
            (current == null && recoveryOwner == _unclaimed);
        final archiveValue =
            jsonEncode({'owner': before['owner'], 'values': archivedValues});
        if (!unverifiedScope || archive == null) {
          await _require(prefs.setString(archiveKey, archiveValue));
        } else if (archive != archiveValue) {
          await _require(
              prefs.setString('$_unverifiedActivePrefix$source', checkpoint));
        }
        await _require(prefs.setString(_switchKey, checkpoint));
        try {
          await _restoreScope(prefs, after);
          if (prefs.containsKey(_syncWatermarkKey)) {
            await _require(prefs.remove(_syncWatermarkKey));
          }
          await _require(prefs.remove(_switchKey));
          _lastVerifiedRawByKey.clear();
        } catch (_) {
          // Keep the checkpoint if rollback itself fails; next activation will
          // retry it before exposing or merging any active records.
          _lastVerifiedRawByKey.clear();
          await _restoreScope(prefs, before);
          await _require(prefs.remove(_switchKey));
          rethrow;
        }
        if (unverifiedScope || (archived != null && recoveryOwner == target)) {
          try {
            await _removeVerified(prefs, _switchRecoveryOwnerKey);
          } catch (_) {
            // Activation is already durable. A stale marker stays conservative.
            debugPrint('[JournalRecovery] checkpoint_marker_clear_failed=1');
          }
        }
        _refreshCheckpointRecovery(prefs);
      });

  static Future<void> _require(Future<bool> write) async {
    if (!await write) throw StateError('未能保存账号本机记录，原记录已保留');
  }

  /// Writes [value] and confirms the durable value after a false return or an
  /// exception. A failure may still have reached the platform, so treating the
  /// first error as "nothing was written" would either lose a durable value or
  /// leave the in-process cache showing data that will vanish on restart.
  Future<void> _writeVerified(
    SharedPreferences prefs,
    String key,
    String value,
    String failureMessage,
  ) async {
    Object? writeError;
    try {
      if (await prefs.setString(key, value)) {
        _lastVerifiedRawByKey[key] = value;
        return;
      }
      writeError = '原生写入未确认';
    } catch (error) {
      writeError = error;
    }
    _lastVerifiedRawByKey.remove(key);
    try {
      await prefs.reload();
    } catch (reloadError) {
      throw LocalStorageWriteException(
          '$failureMessage，写入结果未确认；重新读取也失败：$reloadError');
    }
    String? durable;
    try {
      durable = prefs.getString(key);
    } catch (_) {
      // A different stored type cannot match a string write; treat it as not
      // written instead of leaking a cast error from the verification step.
      durable = null;
    }
    if (durable == value) {
      // The platform reported an error, but the value is durable. Reporting a
      // rollback here would contradict the data the next read will return.
      _lastVerifiedRawByKey[key] = value;
      return;
    }
    throw LocalStorageWriteException('$failureMessage，原记录已保留：$writeError');
  }

  static ({bool sync, Map<String, dynamic> values}) _validateScope(
      SharedPreferences prefs, Map<String, dynamic> snapshot) {
    final settings = snapshot.containsKey(_settingsCheckpointMarker);
    final sync = settings || snapshot.containsKey(_notebookCheckpointMarker);
    if (sync &&
        (snapshot[_notebookCheckpointMarker] != true ||
            (settings && snapshot[_settingsCheckpointMarker] != true))) {
      throw const FormatException('云同步检查点事务标记无效');
    }
    final raw = snapshot['values'];
    final owner = snapshot['owner'];
    if (!snapshot.containsKey('owner') ||
        (owner != null && owner is! String) ||
        raw is! Map<String, dynamic> ||
        (sync && raw.isEmpty)) {
      throw const FormatException('本机检查点值格式无效');
    }
    if (sync) {
      final required = {
        ..._notebookCheckpointKeys,
        if (settings) ..._settingsCheckpointKeys,
      };
      if (owner is! String ||
          prefs.getString(_ownerKey) != owner ||
          !required.every(raw.containsKey) ||
          raw.entries.any((entry) {
            final value = entry.value;
            return !(required.contains(entry.key) ||
                    (settings && entry.key == _courseworkStateKey)) ||
                (value != null &&
                    value is! String &&
                    !(entry.key == _pinnedKey &&
                        value is List &&
                        value.every((item) => item is String))) ||
                (entry.key == _pinnedKey && value is String);
          })) {
        throw const FormatException('云同步检查点账号或字段不匹配');
      }
    } else if (raw.containsValue(null) ||
        raw.entries.any((entry) {
          final value = entry.value;
          return _scopedKeys.contains(entry.key) &&
              value is! String &&
              value is! int &&
              value is! bool &&
              !(value is List && value.every((item) => item is String));
        })) {
      throw const FormatException('本机账号检查点字段格式无效');
    }
    return (sync: sync, values: raw);
  }

  static Future<void> _restoreScope(
      SharedPreferences prefs, Map<String, dynamic> snapshot) async {
    final (sync: sync, values: raw) = _validateScope(prefs, snapshot);
    final keys = sync ? raw.keys : _scopedKeys;
    for (final key in keys) {
      // Old archives and account checkpoints can still contain retired state.
      if (_legacyHistoricalSweepKeys.contains(key)) {
        if (prefs.containsKey(key)) await _require(prefs.remove(key));
        continue;
      }
      final value = raw[key];
      if (value == null) {
        await _require(prefs.remove(key));
      } else if (value is String) {
        await _require(prefs.setString(key, value));
      } else if (value is List) {
        await _require(prefs.setStringList(key, value.cast<String>()));
      } else if (value is int) {
        await _require(prefs.setInt(key, value));
      } else if (value is bool) {
        await _require(prefs.setBool(key, value));
      } else {
        throw StateError('账号本机记录格式无法识别');
      }
    }
    if (sync) return;
    final owner = snapshot['owner'] as String?;
    await _require(owner == null
        ? prefs.remove(_ownerKey)
        : prefs.setString(_ownerKey, owner));
  }

  final Map<String, String> _recoveryStatusByKey = {};
  static const _publicationKeys = {
    _notebookKey,
    _pinnedV2Key,
    _pinnedKey,
    _courseworkStateKey,
    _courseTermPreferencesKey,
    _cloudSyncMetaKey,
  };
  static const _accountReloadKeys = {
    ..._publicationKeys,
    _personalKey,
    _cloudSettingsMetaKey,
    _key,
    'course_refs',
  };
  bool get accountReloadDataNeedsRecovery =>
      _accountReloadKeys.any(_recoveryStatusByKey.containsKey);
  int _accountReloadRecoveryRevision = 0;
  int get accountReloadRecoveryRevision => _accountReloadRecoveryRevision;
  bool get syncCheckpointNeedsRecovery =>
      _recoveryStatusByKey.containsKey(_switchRecoveryKey);
  String? _checkpointRecoveryFingerprint;
  String? get checkpointRecoveryFingerprint => _checkpointRecoveryFingerprint;
  String? _unverifiedRecoveryAccount;

  bool hasUnverifiedCheckpointCopy(String account) =>
      _unverifiedRecoveryAccount == _owner(account);

  Future<bool> cloudPushIsAllowed(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      runScopedWrite((_) async => !syncCheckpointNeedsRecovery,
          account: account, canCommit: canCommit);

  void _refreshCheckpointRecovery(SharedPreferences prefs,
      {bool includePending = false}) {
    final owner = prefs.get(_ownerKey);
    _unverifiedRecoveryAccount =
        owner is String && prefs.containsKey('$_unverifiedActivePrefix$owner')
            ? owner
            : null;
    final backup = prefs.get(_switchRecoveryKey);
    final pending = includePending ? prefs.get(_switchKey) : null;
    _checkpointRecoveryFingerprint = backup == null && pending == null
        ? null
        : AccountIdentity.hash(jsonEncode([
            backup,
            prefs.get(_switchRecoveryHistoryKey),
            pending,
          ]));
    if (_checkpointRecoveryFingerprint != null) {
      _recoveryStatusByKey[_switchRecoveryKey] = _switchRecoveryWarning;
    } else {
      _recoveryStatusByKey.remove(_switchRecoveryKey);
    }
  }

  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies(
    String account, {
    required Future<bool> Function() canCommit,
  }) =>
      _serialized(() async {
        if (!await canCommit()) return null;
        final prefs = await SharedPreferences.getInstance();
        if (!crossEngineLockEnabled) await prefs.reload();
        final owner = _owner(account);
        if (!await canCommit() || prefs.get(_ownerKey) != owner) return null;
        final primary = prefs.get(_switchRecoveryKey);
        final history = prefs.get(_switchRecoveryHistoryKey);
        final active = prefs.get('$_unverifiedActivePrefix$owner');
        final archived =
            active == null ? null : prefs.get('$_archivePrefix$owner');
        final pending = prefs.get(_switchKey);
        if (primary == null &&
            history == null &&
            active == null &&
            pending == null) {
          return null;
        }
        final verifiedArchive = _checkpointValues(archived, owner);
        final slots = history is List
            ? history.take(_maxAdditionalRecoveryBackups).toList()
            : const [];
        final copies = <CheckpointRecoveryCopy>[
          if (primary != null || pending != null)
            _exportRecoveryCopy(
                primary, owner, CheckpointRecoverySource.primary, 0),
          for (var index = 0; index < slots.length; index++)
            _exportRecoveryCopy(
                slots[index], owner, CheckpointRecoverySource.history, index),
          if (active != null)
            _exportRecoveryCopy(
                active, owner, CheckpointRecoverySource.unverifiedActive, 0,
                corroboratedBy: verifiedArchive ?? const {}),
        ];
        return (
          fingerprint: AccountIdentity.hash(
              jsonEncode([owner, primary, history, active, archived, pending])),
          copies: List<CheckpointRecoveryCopy>.unmodifiable(copies),
        );
      });

  static Map<String, dynamic>? _checkpointValues(Object? raw, String owner) {
    if (raw is! String ||
        raw.length > _maxRecoveryValueBytes ||
        utf8.encode(raw).length > _maxRecoveryValueBytes) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['owner'] != owner) {
        return null;
      }
      final values = decoded['values'];
      return values is Map<String, dynamic> ? values : null;
    } on FormatException {
      return null;
    }
  }

  static CheckpointRecoveryCopy _exportRecoveryCopy(
    Object? raw,
    String owner,
    CheckpointRecoverySource source,
    int slot, {
    Map<String, dynamic>? corroboratedBy,
  }) {
    final values = _checkpointValues(raw, owner);
    final data = <String, Object?>{};
    var state = raw == null ||
            (raw is String &&
                raw.length < 128 &&
                raw.startsWith('{"type":"checkpoint_backup_unavailable"'))
        ? CheckpointRecoveryState.unavailable
        : CheckpointRecoveryState.unverified;
    if (values != null) {
      const exportKeys = {
        _notebookKey,
        _pinnedV2Key,
        _courseworkStateKey,
        _courseTermPreferencesKey
      };
      var skipped = false;
      for (final key in exportKeys) {
        final value = values[key];
        if (value == null) continue;
        // The account-switch recovery slot can contain a partial transaction.
        // Its key/header alone cannot prove which account wrote each value.
        if (value is! String ||
            (corroboratedBy != null && corroboratedBy[key] != value)) {
          skipped = true;
          continue;
        }
        try {
          data[key] = switch (key) {
            _notebookKey => StudyNotebook.decode(value).toJson(portable: true),
            _pinnedV2Key => PinnedAssignments.decode(value).toJson(),
            _courseworkStateKey => LocalCourseworkState.decode(value).toJson(),
            _ => CourseTermPreferences.decode(value).toJson(),
          };
        } on FormatException {
          skipped = true;
        }
      }
      if (data.isNotEmpty) {
        state = skipped
            ? CheckpointRecoveryState.partial
            : CheckpointRecoveryState.verified;
      } else if (!skipped) {
        state = CheckpointRecoveryState.unavailable;
      }
    }
    return (
      source: source,
      slot: slot,
      state: state,
      fingerprint: data.isEmpty ? null : AccountIdentity.hash(raw! as String),
      data: data.isEmpty ? null : Map.unmodifiable(data),
    );
  }

  Future<bool> clearCloudCheckpointRecoveryBackup(
    String account, {
    required String fingerprint,
    required Future<bool> Function() canCommit,
  }) =>
      _serialized(() async {
        await _checkSyncCommit(canCommit);
        final prefs = await SharedPreferences.getInstance();
        if (!crossEngineLockEnabled) await prefs.reload();
        if (prefs.getString(_ownerKey) != _owner(account)) {
          throw StaleSessionWriteException('当前账号已变化，请重新打开备份页面');
        }
        _refreshCheckpointRecovery(prefs, includePending: true);
        if (checkpointRecoveryFingerprint != fingerprint) return false;
        await _checkSyncCommit(canCommit);
        for (final key in [_switchRecoveryHistoryKey, _switchRecoveryKey]) {
          if (prefs.containsKey(key)) await _removeVerified(prefs, key);
        }
        _refreshCheckpointRecovery(prefs, includePending: true);
        return !syncCheckpointNeedsRecovery;
      });
  String? get recoveryWarning => _recoveryStatusByKey.isEmpty
      ? null
      : _recoveryStatusByKey.values.join('；');
  set recoveryWarning(String? value) {
    _recoveryStatusByKey.clear();
    if (value != null && value.isNotEmpty) {
      _recoveryStatusByKey['_external'] = value;
    }
  }

  Future<List<CourseRef>> loadCourses({String? account}) =>
      _serialized(() => _loadCourses(account: account));

  Future<List<CourseRef>> _loadCourses({String? account}) async {
    final p = await SharedPreferences.getInstance();
    if (account != null) {
      _checkOwner(p, account);
    } else if (p.containsKey(_switchKey)) {
      throw StateError('账号本机记录切换未完成，请重新登录后恢复');
    }
    final raw = p.get('course_refs');
    final valid = <CourseRef>[];
    var damaged = false;
    try {
      for (final item in jsonDecode(raw as String? ?? '[]') as List) {
        try {
          valid.add(CourseRef.fromJson(item as Map<String, dynamic>));
        } catch (_) {
          damaged = true;
        }
      }
    } catch (_) {
      damaged = true;
    }
    if (damaged) {
      if (!p.containsKey('course_refs_recovery_backup')) {
        await _require(p.setString('course_refs_recovery_backup',
            raw is String ? raw : jsonEncode(raw)));
      }
      _setRecoveryStatus(
        'course_refs',
        '部分课程资料无法读取，原始资料已备份；已保留可读取的作业，请重新同步。',
      );
    }
    return valid;
  }

  Future<void> saveCourses(
    List<CourseRef> courses, {
    String? account,
    Future<bool> Function()? canCommit,
  }) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        if (!crossEngineLockEnabled) {
          await p.reload();
        }
        if (canCommit != null && !await canCommit()) {
          throw StaleSessionWriteException('账号会话已变化，旧课程结果已拒绝提交');
        }
        if (account != null) {
          _checkOwner(p, account);
        } else if (p.containsKey(_switchKey)) {
          throw StaleSessionWriteException('账号本机记录切换未完成，请重新登录后恢复');
        }
        await _writeVerified(
          p,
          'course_refs',
          jsonEncode(courses.map((c) => c.toJson()).toList()),
          '课程保存失败',
        );
      });

  Future<List<Assignment>> loadHiddenAssignments() => _serialized(() async {
        final state = await _read();
        return state.byId.values
            .where((a) => state.hidden.contains(a.id))
            .toList()
          ..sort(Assignment.compareByDeadline);
      });

  Future<void>? _tail;

  Future<T> _serialized<T>(Future<T> Function() action) {
    // Seed lazily in the caller's zone, including WidgetTester's fake clock.
    final result = (_tail ?? Future<void>.value()).then((_) async {
      if (!crossEngineLockEnabled) return action();
      final acquired =
          await _backgroundReminderGateway.acquireWriteLease(_writeOwner);
      if (!acquired) {
        throw StateError('本机数据正在被另一后台任务更新，请稍后重试');
      }
      Object? primaryError;
      StackTrace? primaryStack;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        return await action();
      } catch (error, stack) {
        primaryError = error;
        primaryStack = stack;
        rethrow;
      } finally {
        try {
          await _backgroundReminderGateway.releaseWriteLease(_writeOwner);
        } catch (releaseError, releaseStack) {
          _backgroundReminderGateway
              .schedulePendingWriteReleaseRetry(_writeOwner);
          // Never let a release failure hide the real persistence error; when
          // the action succeeded, the unconfirmed release is the only failure.
          if (primaryError == null) {
            Error.throwWithStackTrace(
              LocalStorageLeaseReleaseException(releaseError),
              releaseStack,
            );
          }
          Error.throwWithStackTrace(
            StateError('$primaryError；写租约释放未确认：$releaseError'),
            primaryStack!,
          );
        }
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  void dispose() {
    _backgroundReminderGateway.cancelPendingWriteReleaseRetry(_writeOwner);
  }

  Future<List<Assignment>> loadJournal() =>
      _serialized(() async => (await _read()).journal);

  Future<List<Assignment>> loadAssignments() =>
      _serialized(() async => (await _read()).pending);

  Future<DateTime?> lastSyncAt() =>
      _serialized(() async => (await _read()).lastSync);

  Future<List<Assignment>> mergeAndSave(List<Assignment> incoming,
          {bool completeSync = true, Future<bool> Function()? canCommit}) =>
      _serialized(() async {
        if (canCommit != null && !await canCommit()) {
          throw StaleSessionWriteException('账号会话已变化，旧同步结果已拒绝提交');
        }
        final state = await _read();
        state.merge(incoming);
        if (completeSync && state.identityConflictCount == 0) {
          state.lastSync = _now();
        }
        await _save(
          state,
          canCommit: canCommit,
          rejectedMessage: '账号会话已变化，旧同步结果已拒绝提交',
        );
        _identityConflictCount = state.identityConflictCount;
        _identityConflictSources = {...state.identityConflictSources};
        return state.pending;
      });

  Future<List<Assignment>> updateCompletion(String id, bool hidden) =>
      _serialized(() async {
        final state = await _read();
        if (hidden) {
          state.hidden.add(id);
        } else {
          state.hidden.remove(id);
        }
        await _save(state);
        return state.pending;
      });

  /// Applies one hide/restore operation to every source in a coursework group.
  /// The optional commit gate runs inside the serialized write transaction so
  /// an account/session change cannot partially hide a stale group.
  Future<List<Assignment>> updateCompletionMany(
    Iterable<String> ids,
    bool hidden, {
    Future<bool> Function()? canCommit,
  }) =>
      _serialized(() async {
        if (canCommit != null && !await canCommit()) {
          throw StaleSessionWriteException('账号会话已变化，旧隐藏结果已拒绝提交');
        }
        final state = await _read();
        final existing = ids.where(state.byId.containsKey).toSet();
        if (hidden) {
          state.hidden.addAll(existing);
        } else {
          state.hidden.removeAll(existing);
        }
        await _save(
          state,
          canCommit: canCommit,
          rejectedMessage: '账号会话已变化，旧隐藏结果已拒绝提交',
        );
        return state.pending;
      });

  static List<Assignment> mergeAssignments(
      List<Assignment> existing, List<Assignment> incoming,
      {Set<String> hiddenCompletedIds = const {},
      bool includeCompleted = false}) {
    final state = _Journal(existing, {...hiddenCompletedIds}, null);
    state.merge(incoming);
    return includeCompleted ? state.journal : state.pending;
  }

  Future<void> clear() => _serialized(() async {
        _lastVerifiedRawByKey.clear();
        final prefs = await SharedPreferences.getInstance();
        var failures = 0;
        for (final key in {
          'sync_attempt_at',
          'sync_data_at',
          'course_refs',
          'unfollowed_courses',
          _oldItems,
          _oldHidden,
          _oldSync,
          _key,
          '${_key}_recovery_backup',
          '${_key}_recovery_backups',
          ..._scopedKeys,
          _ownerKey,
          _switchKey,
          _switchRecoveryKey,
          _switchRecoveryHistoryKey,
          _switchRecoveryOwnerKey,
          '${_switchKey}_recovery_scopes',
          ...prefs.getKeys().where((key) =>
              key.startsWith(_archivePrefix) ||
              key.startsWith(_unverifiedActivePrefix)),
        }) {
          try {
            await _removeVerified(prefs, key);
          } catch (_) {
            failures++;
          }
        }
        if (failures != 0) {
          debugPrint('[JournalRecovery] logout_cleanup_failed=$failures');
          throw const LocalStorageWriteException('待办同步本机记录删除失败');
        }
      });

  Future<_Journal> _read() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_switchKey)) {
      throw StateError('账号本机记录切换未完成，请重新登录后恢复');
    }
    final encoded = prefs.getString(_key);
    if (encoded != null) {
      try {
        final decoded = jsonDecode(encoded) as Map<String, dynamic>;
        final version = decoded['schemaVersion'];
        if (version != null && (version is! int || !{1, 2}.contains(version))) {
          throw StateError('本机记录来自较新版本，请升级应用后重试');
        }
        final records = decoded['records'] as List;
        final courseTaskKeys = <String, String>{};
        final valid = await _readRecords(records, prefs, encoded,
            courseTaskKeys: courseTaskKeys);
        return _Journal(valid, Set<String>.from(decoded['hidden'] as List),
            DateTime.tryParse(decoded['lastSync'] as String? ?? '')?.toLocal(),
            courseTaskKeys: courseTaskKeys);
      } on FormatException {
        await _backupDamaged(prefs, encoded);
        return _Journal([], {}, null);
      } on TypeError {
        await _backupDamaged(prefs, encoded);
        return _Journal([], {}, null);
      }
    }
    final rawLegacy = prefs.getString(_oldItems) ?? '[]';
    List<Assignment> items;
    try {
      items =
          await _readRecords(jsonDecode(rawLegacy) as List, prefs, rawLegacy);
    } on FormatException {
      await _backupDamaged(prefs, rawLegacy);
      items = [];
    } on TypeError {
      await _backupDamaged(prefs, rawLegacy);
      items = [];
    }
    // This was the other provider's unique prefix, including in old hidden IDs.
    bool obsolete(String id) => id.startsWith('snzl:');
    final hidden = (prefs.getStringList(_oldHidden) ?? [])
        .where((id) => !obsolete(id))
        .toSet();
    final retained = items.where((item) => !obsolete(item.id)).toList();
    for (final item in retained) {
      // v1 also copied server-completed records into its manual hide list.
      if (item.status == 'completed' && item.completedAt != null) {
        hidden.add(item.id);
      } else if (item.isCompleted) {
        hidden.remove(item.id);
      }
    }
    final foreignOnly =
        retained.isEmpty && items.any((item) => obsolete(item.id));
    final state = _Journal(
        retained,
        hidden,
        foreignOnly
            ? null
            : DateTime.tryParse(prefs.getString(_oldSync) ?? '')?.toLocal());
    await _save(state);
    for (final key in [_oldItems, _oldHidden, _oldSync]) {
      await prefs.remove(key);
    }
    return state;
  }

  Future<List<Assignment>> _readRecords(
      List<Object?> records, SharedPreferences prefs, String raw,
      {Map<String, String>? courseTaskKeys}) async {
    final valid = <Assignment>[];
    for (final record in records) {
      try {
        final value = record as Map<String, dynamic>;
        final assignment = Assignment.fromJson(value);
        final key = value['courseTaskKey'];
        if (key != null) {
          if (BackupSnapshot.isValidCourseTaskKey(assignment, key)) {
            courseTaskKeys?[assignment.id] = key as String;
          } else {
            await _backupDamaged(prefs, raw);
          }
        }
        valid.add(assignment);
      } on FormatException {
        await _backupDamaged(prefs, raw);
      } on TypeError {
        await _backupDamaged(prefs, raw);
      }
    }
    return valid;
  }

  Future<void> _backupDamaged(SharedPreferences prefs, String raw) async {
    await _backupDamagedValue(
      prefs,
      _key,
      raw,
      '部分本机记录无法读取，原始数据已保留备份；请重新同步作业。',
    );
  }

  Future<void> _backupDamagedValue(
    SharedPreferences prefs,
    String dataKey,
    String raw,
    String warning,
  ) async {
    if (utf8.encode(raw).length > _maxRecoveryValueBytes) {
      final message =
          '损坏数据超过恢复副本容量上限（4 MiB），恢复副本未保存；原始损坏数据仍保留在本机，已停止写入。请勿清除应用数据。';
      _setRecoveryStatus(dataKey, message);
      throw StateError(message);
    }
    final key = '${dataKey}_recovery_backup';
    if (!prefs.containsKey(key) && !await prefs.setString(key, raw)) {
      _setRecoveryStatus(dataKey, _recoveryWriteFailedWarning);
      await prefs.reload();
      throw StateError(_recoveryWriteFailedWarning);
    }
    if (prefs.getString(key) != raw) {
      final additionalKey = '${dataKey}_recovery_backups';
      final additional = prefs.getStringList(additionalKey) ?? [];
      if (!additional.contains(raw)) {
        if (additional.length >= _maxAdditionalRecoveryBackups) {
          final message =
              '恢复副本已达上限（3 个），新恢复副本未保存；原始损坏数据仍保留在本机，旧恢复副本未删除，已停止写入。请勿清除应用数据。';
          _setRecoveryStatus(dataKey, message);
          throw StateError(message);
        }
        if (!await prefs.setStringList(additionalKey, [...additional, raw])) {
          final message =
              '历史恢复副本写入失败，新恢复副本未保存；原始损坏数据仍保留在本机，已停止写入。请检查本机存储空间，不要清除应用数据。';
          _setRecoveryStatus(dataKey, message);
          await prefs.reload();
          throw StateError(message);
        }
      }
    }
    _setRecoveryStatus(dataKey, warning);
  }

  void _setRecoveryStatus(String dataKey, String warning) {
    // Count keys that enter recovery during the current read.
    if (_accountReloadKeys.contains(dataKey) &&
        !_recoveryStatusByKey.containsKey(dataKey)) {
      _accountReloadRecoveryRevision++;
    }
    _recoveryStatusByKey[dataKey] = warning;
  }

  Future<void> _save(
    _Journal state, {
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = await _encodeVerifiedPayload(
      state.toJson(),
      _encodeJournalStatic,
    );
    if (canCommit != null && !await canCommit()) {
      throw StaleSessionWriteException(rejectedMessage);
    }
    final timing = SyncTimingRecorder.current;
    final changed = timing != null && prefs.get(_key) != raw;
    await _writeVerified(
      prefs,
      _key,
      raw,
      '未能保存本机作业记录',
    );
    if (changed) timing.journalChanged = true;
  }
}

class _Journal {
  _Journal(List<Assignment> records, this.hidden, this.lastSync,
      {Map<String, String> courseTaskKeys = const {}})
      : byId = {
          // The UI reads the full journal, so migrate legacy completion labels
          // into status instead of filtering them only from the pending getter.
          for (final a in records)
            a.id:
                _oldCompletedPeerReview(a) ? a.copyWith(status: 'submitted') : a
        },
        courseTaskKeys = {
          ...courseTaskKeys,
          for (final a in records)
            if (a.source == AssignmentSource.classroomActivity &&
                a.courseTaskKey != null)
              a.id: a.courseTaskKey!,
        };
  final Map<String, Assignment> byId;
  final Map<String, String> courseTaskKeys;
  final Set<String> hidden;
  DateTime? lastSync;
  int identityConflictCount = 0;
  final identityConflictSources = <String>{};

  Map<String, dynamic> toJson() => {
        'schemaVersion': 2,
        'records': byId.values
            .map((a) => {
                  ...a.toJson(),
                  if (courseTaskKeys[a.id] != null)
                    'courseTaskKey': courseTaskKeys[a.id],
                })
            .toList(),
        'hidden': hidden.toList()..sort(),
        'lastSync': lastSync?.toUtc().toIso8601String(),
      };
  List<Assignment> get journal =>
      byId.values.where((a) => !hidden.contains(a.id)).toList()
        ..sort(Assignment.compareByDeadline);
  List<Assignment> get pending => journal
      .where((a) => !a.isCompleted && !_oldCompletedPeerReview(a))
      .toList();

  // Only old parsed peer-review rows used a combined label in place of status.
  static bool _oldCompletedPeerReview(Assignment a) =>
      !_isTypedClassroomTask(a) &&
      a.status == 'pending' &&
      RegExp(r'^互评作业\s+(已互评|已完成|已提交|已评价|评价完成|互评完成)$')
          .hasMatch(a.requirementsText.trim());

  static bool _isTypedClassroomTask(Assignment a) =>
      a.source == AssignmentSource.classroomActivity &&
      const {35, 42, 77}.contains(a.activityType);

  static String? _workKey(Assignment a) {
    // A classroom task may carry a work URL, but activeId is not workId.
    if (a.source == AssignmentSource.classroomActivity &&
        a.activityType != null) {
      return null;
    }
    if (a.id.startsWith('cx:work:')) return a.id;
    final uri = Uri.tryParse(a.submitUrl ?? '');
    if (uri == null || !uri.host.endsWith('.chaoxing.com')) return null;
    final q = uri.queryParameters.map((k, v) => MapEntry(k.toLowerCase(), v));
    final course = q['courseid'],
        clazz = q['classid'] ?? q['clazzid'] ?? q['jclassid'];
    final work = q['workid'] ?? q['taskrefid'];
    if ([course, clazz, work].any((v) => v == null || v.isEmpty)) return null;
    return 'cx:work:$course:$clazz:$work';
  }

  static String? _activityKey(Assignment a) {
    if (a.source == AssignmentSource.classroomActivity &&
        a.courseTaskKey != null) {
      return a.courseTaskKey;
    }
    final uri = Uri.tryParse(a.submitUrl ?? '');
    if (uri == null || !uri.host.endsWith('.chaoxing.com')) return null;
    final q = uri.queryParameters.map((k, v) => MapEntry(k.toLowerCase(), v));
    final course = q['courseid'],
        clazz = q['classid'] ?? q['clazzid'] ?? q['jclassid'];
    final active = q['activeid'];
    if ([course, clazz, active].any((v) => v == null || v.isEmpty)) return null;
    return 'cx:${a.id.startsWith('cx:exam:') ? 'exam' : 'activity'}:$course:$clazz:$active';
  }

  static String? _classroomTaskKey(Assignment a) {
    if (a.activityType != null &&
        !const {35, 42, 77}.contains(a.activityType)) {
      return null;
    }
    if (a.source == AssignmentSource.legacyUnknown) {
      // Older rows may predate source classification. Only a model-validated
      // activity identity can upgrade them, never a title or work-ID suffix.
      return a
          .copyWith(source: AssignmentSource.classroomActivity)
          .courseTaskKey;
    }
    return a.source == AssignmentSource.classroomActivity
        ? _activityKey(a)
        : null;
  }

  void _mergeClassroomTask(Assignment item) {
    final key = item.courseTaskKey!;
    item = item.copyWith(persistedCourseTaskKey: key);
    final matches = byId.values
        .where((a) => (_classroomTaskKey(a) ?? courseTaskKeys[a.id]) == key)
        .toList();
    final incompatible = matches.any(
        (a) => a.activityType != null && a.activityType != item.activityType);
    Assignment? prior;
    if (matches.length > 1 || incompatible) {
      // Never choose one alias and delete the others. Their IDs may each own
      // personal notes, attachment references and daily-plan entries.
      identityConflictCount++;
      identityConflictSources.add(item.reminderSourceKey!);
      for (final alias in matches) {
        if (alias.id == item.id) continue;
        byId[alias.id] = alias.copyWith(
            status: 'unknown',
            availability: AssignmentAvailability.unknown,
            clearCompletedAt: true);
      }
      prior = byId[item.id];
      if (prior != null &&
          ((_classroomTaskKey(prior) ?? courseTaskKeys[prior.id]) != key ||
              (prior.activityType != null &&
                  prior.activityType != item.activityType))) {
        return;
      }
    } else if (matches.isNotEmpty) {
      prior = matches.single;
    } else if (byId.containsKey(item.id)) {
      // A reused storage ID with another business identity is also ambiguous.
      identityConflictCount++;
      identityConflictSources.add(item.reminderSourceKey!);
      return;
    }
    if (prior != null) {
      if (item.lastSyncedAt.isBefore(prior.lastSyncedAt)) return;
      item = item.copyWith(
          id: prior.id,
          submitUrl: item.submitUrl ?? prior.submitUrl,
          aiPracticePublishUuid: item.submitUrl == null
              ? prior.aiPracticePublishUuid
              : item.aiPracticePublishUuid);
      // An opaque legacy ID depends on its verified activity URL. A work URL
      // or a URL for another activity must not change that retained identity.
      if (item.submitUrl != null && item.linkedActivityKey != key) {
        item = item.copyWith(
            submitUrl: prior.submitUrl,
            aiPracticePublishUuid: prior.aiPracticePublishUuid,
            clearAiPracticePublishUuid: prior.aiPracticePublishUuid == null,
            clearSubmitUrl: prior.submitUrl == null);
      }
      item = _preserveFailedDeadline(item, prior);
    }
    // Personal activity evidence can reopen a task. Unknown is also the
    // current observation, so a previous completedAt must not imply completion.
    if (!item.isCompleted) item = item.copyWith(clearCompletedAt: true);
    byId[item.id] = item;
    courseTaskKeys[item.id] = key;
  }

  static Assignment _preserveFailedDeadline(Assignment item, Assignment prior) {
    var next = item;
    // Restored observations carry an epoch sync marker. Their portable times
    // cannot become server-backed archive evidence merely because one later
    // sync matches the identity; only an earlier genuine sync may be carried
    // forward when the new response omits these fields.
    if (prior.lastSyncedAt.millisecondsSinceEpoch > 0) {
      if (next.publishedAt == null && prior.publishedAt != null) {
        next = next.copyWith(publishedAt: prior.publishedAt);
      }
      final hasIncomingStart =
          next.availableFromAt != null || next.availableFromText != null;
      if (!hasIncomingStart) {
        next = next.copyWith(
          availableFromAt: prior.availableFromAt,
          availableFromText: prior.availableFromText,
        );
      }
    }
    // Completed work sometimes stops exposing its deadline in a refreshed
    // list. That absence is not evidence that the previous time was wrong.
    final preserveCompleted = next.isCompleted &&
        !next.deadlineTrusted &&
        prior.deadlineTrusted &&
        prior.deadlineAt != null;
    if (!next.deadlineReadFailed && !preserveCompleted) return next;
    return next.copyWith(
        deadlineAt: prior.deadlineAt,
        deadlineTrusted: prior.deadlineTrusted,
        deadlineRawText: prior.deadlineRawText,
        clearDeadlineRawText: prior.deadlineRawText == null,
        clearDeadlineAt: prior.deadlineAt == null);
  }

  void merge(List<Assignment> incoming) {
    final oldIds = <String, List<String>>{};
    for (final a in byId.values) {
      if (_isTypedClassroomTask(a)) continue;
      for (final key in {_workKey(a), _activityKey(a)}) {
        if (key != null) (oldIds[key] ??= []).add(a.id);
      }
    }
    for (var item in incoming) {
      if (item.hasExamIdentity) {
        final prior = byId[item.id];
        if (prior == null || !item.lastSyncedAt.isBefore(prior.lastSyncedAt)) {
          if (prior?.hasExamIdentity == true) {
            final info = item.exam!.retainingHistoricalTimes(prior!.exam!);
            item = item.copyWith(
                exam: info,
                deadlineAt: info.endAt,
                deadlineTrusted: info.endTrusted,
                clearDeadlineAt: info.endAt == null);
          }
          byId[item.id] =
              item.isCompleted ? item : item.copyWith(clearCompletedAt: true);
        }
        continue;
      }
      if (item.isSupportedClassroomTask) {
        _mergeClassroomTask(item);
        continue;
      }
      // Generic activity observations cannot replace typed personal evidence,
      // even when an earlier upgrade retained an opaque journal ID.
      final classroomKey = _classroomTaskKey(item);
      if (classroomKey != null &&
          byId.values.any((a) =>
              _isTypedClassroomTask(a) &&
              (_classroomTaskKey(a) ?? courseTaskKeys[a.id]) == classroomKey)) {
        continue;
      }
      final key = _workKey(item) ?? _activityKey(item) ?? item.id;
      var prior = byId[key];
      if (prior != null && _isTypedClassroomTask(prior)) continue;
      final aliases = <String>{
        ...oldIds.remove(key) ?? const <String>[],
        ...oldIds.remove(_activityKey(item)) ?? const <String>[]
      }..removeWhere(
          (id) => byId[id] != null && _isTypedClassroomTask(byId[id]!));
      final candidates = {if (prior != null) key, ...aliases};
      if (candidates.length > 1) {
        identityConflictCount++;
        aliases.clear();
      }
      for (final alias in aliases) {
        if (alias == key) continue;
        final old = byId.remove(alias);
        courseTaskKeys.remove(alias);
        prior ??= old;
        if (hidden.remove(alias)) hidden.add(key);
      }
      if (item.id != key) item = item.copyWith(id: key);
      if (prior != null) {
        if (item.lastSyncedAt.isBefore(prior.lastSyncedAt)) {
          byId[key] = prior.copyWith(id: key);
          continue;
        }
        item = _preserveFailedDeadline(item, prior);
        // An ambiguous response cannot undo a verified submission. Reopening
        // requires the student's explicit returned / redo state.
        if (prior.isCompleted &&
            !item.isCompleted &&
            item.status != 'returned') {
          item = item.copyWith(
              status: prior.status, completedAt: prior.completedAt);
        }
      }
      if (_oldCompletedPeerReview(item)) {
        item = item.copyWith(status: 'submitted');
      }
      byId[key] = item;
    }
  }
}
