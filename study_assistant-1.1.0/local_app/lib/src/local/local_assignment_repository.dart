import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart'
    show debugPrint, listEquals, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'account_switch_recovery_codec.dart';
import 'account_switch_recovery_machine.dart';
import 'local_journal_state.dart';
import 'reminder_and_background_prefs_codec.dart' as bg_codec;
import 'package:chaoxing_client/chaoxing_client.dart';

export 'package:journal_data/journal_data.dart'
    show
        CloudSyncSettings,
        LocalPinMirrorWriteException,
        LocalStorageLeaseReleaseException,
        LocalStorageWriteException,
        StaleSessionWriteException;

const int _kRepoIsolateJsonThreshold = 32 * 1024;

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
      AccountSwitchRecoveryCodec.estimateJsonChars(
            payload,
            limit: _kRepoIsolateJsonThreshold + 1,
          ) >
          _kRepoIsolateJsonThreshold) {
    return SyncTimingRecorder.runInIsolate(() => encodeAndVerify(payload));
  }
  return Future<String>.value(encodeAndVerify(payload));
}

/// A notebook and its synchronization state as observed under the write lock.
class CloudSyncLocalSnapshot implements CloudSyncSnapshot {
  const CloudSyncLocalSnapshot._(
    this.notebook,
    this.settings,
    this._notebookRaw,
    this._settingsRaw,
  );

  @override
  final StudyNotebook notebook;
  @override
  final CloudSyncSettings settings;
  final String? _notebookRaw;
  final String? _settingsRaw;
}

class CloudSettingsLocalSnapshot implements CloudSettingsSnapshot {
  const CloudSettingsLocalSnapshot._(this.pins, this.courses, this._values);

  @override
  final PinnedAssignments pins;
  @override
  final CourseTermPreferences courses;
  final Map<String, Object?> _values;
  @override
  String? get metadataRaw =>
      _values[LocalAssignmentRepository._cloudSettingsMetaKey] as String?;
}

class LocalAssignmentRepository
    implements
        AccountSessionRepository,
        CourseworkRepository,
        PersonalStateRepository,
        CloudSyncRepository,
        ReminderSettingsRepository {
  LocalAssignmentRepository({
    WriteLeasePort backgroundReminderGateway = const WriteLeasePort.unbound(),
    String? writeLeaseOwner,
    DateTime Function()? clock,
  }) : _backgroundReminderGateway = backgroundReminderGateway,
       _clock = clock ?? DateTime.now,
       _writeOwner =
           writeLeaseOwner ??
           'repository-${(clock ?? DateTime.now)().microsecondsSinceEpoch}-'
               '${Random().nextInt(1 << 31)}';

  final WriteLeasePort _backgroundReminderGateway;
  final DateTime Function() _clock;
  final String _writeOwner;

  DateTime _now() => _clock();

  @override
  bool crossEngineLockEnabled = false;
  int _identityConflictCount = 0;
  Set<String> _identityConflictSources = {};
  final Map<String, String> _lastVerifiedRawByKey = <String, String>{};

  /// Ambiguous identities retained by the most recent successful merge.
  @override
  int get identityConflictCount => _identityConflictCount;
  @override
  Set<String> get identityConflictSources =>
      Set.unmodifiable(_identityConflictSources);
  static const _key = StorageKeyRegistry.chaoxingJournalV2;
  static const _personalKey = StorageKeyRegistry.personalWorkspaceV1;
  static const _notebookKey = StorageKeyRegistry.notebookV1;
  static const _cloudSyncMetaKey = StorageKeyRegistry.cloudSyncMetaV1;
  static const _cloudSettingsMetaKey =
      StorageKeyRegistry.cloudSyncSettingsMetaV1;
  static const _notebookRecoveryWarning =
      '部分个人待办与学期归档无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。';
  static const _homeFiltersKey = StorageKeyRegistry.homeFiltersV1;
  static const _noticesKey = StorageKeyRegistry.courseNoticesV1;
  static const _chaptersKey = StorageKeyRegistry.courseChaptersV1;
  static const _pinnedKey = StorageKeyRegistry.pinnedAssignmentIdsV1;
  static const _pinnedV2Key = StorageKeyRegistry.pinnedAssignmentsV2;
  static const _pinnedRecoveryWarning =
      '部分置顶记录无法读取，原始数据已保留备份；本次以空列表临时显示，请勿覆盖原数据。';
  static const _courseworkStateKey = StorageKeyRegistry.localCourseworkStateV1;
  static const _courseworkRecoveryWarning =
      '部分个人课业状态无法读取，原始数据已保留备份；本次以空状态临时显示，请勿覆盖原数据。';
  static const _courseTermPreferencesKey =
      StorageKeyRegistry.courseTermPreferencesV1;
  static const _courseTermRecoveryWarning =
      '部分课程学期与归档设置无法读取，原始数据已保留备份；本次以自动推断临时显示，请勿覆盖原数据。';
  static const _syncWatermarkKey = StorageKeyRegistry.syncWatermarksV1;
  static final List<String> _legacyHistoricalSweepKeys =
      StorageKeyRegistry.retiredAccountScopedKeys;
  static const _acknowledgedDeadlineChangesKey =
      StorageKeyRegistry.acknowledgedDeadlineChangesV1;
  static const allowUrgentNightBreakthroughKey =
      StorageKeyRegistry.allowUrgentNightBreakthroughV1;
  static const deadlineNotificationChannelKey =
      StorageKeyRegistry.deadlineNotificationChannelV1;
  static const deadlineChannelV2AutoMigratedKey =
      StorageKeyRegistry.deadlineChannelV2AutoMigratedV1;
  static const deadlineChannelV3AutoMigratedKey =
      StorageKeyRegistry.deadlineChannelV3AutoMigratedV1;
  static const _maxAcknowledgedDeadlineChanges = 300;
  static const _acknowledgedDeadlineRecoveryWarning =
      '部分时间变更已读状态无法读取，原始数据已保留备份；本次以未确认状态临时显示，请勿覆盖原数据。';
  static const _maxAdditionalRecoveryBackups = 3;
  static const _maxRecoveryValueBytes = 4 * 1024 * 1024;
  static const _recoveryWriteFailedWarning =
      '恢复副本写入失败，恢复副本未保存；原始损坏数据仍保留在本机，已停止写入。请检查本机存储空间，不要清除应用数据。';
  // Old app versions stored account-independent data in three preferences.
  static const _oldItems = StorageKeyRegistry.localAssignments;
  static const _oldSync = StorageKeyRegistry.localLastSyncAt;
  static const _oldHidden =
      StorageKeyRegistry.localHiddenCompletedAssignmentIds;
  static const _ownerKey = StorageKeyRegistry.journalAccountOwner;
  static const _switchKey = StorageKeyRegistry.journalAccountSwitch;
  static const _switchRecoveryKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryBackup;
  static const _switchRecoveryHistoryKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryBackups;
  static const _switchRecoveryOwnerKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryOwner;
  static const _recoveryStateKey =
      StorageKeyRegistry.journalAccountSwitchRecoveryStateV1;
  static const _unverifiedActivePrefix =
      StorageKeyRegistry.journalAccountUnverifiedActivePrefix;
  static const _unverifiedHistoryPrefix =
      StorageKeyRegistry.journalAccountUnverifiedHistoryPrefix;
  static const _switchRecoveryWarning = '云同步检查点无法读取，原记录已备份，云同步和备份导出暂缓。';
  static const _archivePrefix = StorageKeyRegistry.journalAccountArchivePrefix;
  static final List<String> _scopedKeys = StorageKeyRegistry.scopedKeys;

  bool _prefsCacheDirtyAfterFailedReload = false;
  bool _hasActiveScopeFence = false;

  static String _owner(String account) => AccountIdentity.hash(account);

  @override
  Future<HomeFilters> loadHomeFilters() => runScopedRead((prefs) async {
    final raw = prefs.get(_homeFiltersKey);
    return HomeFilters.decode(raw is String ? raw : null);
  });

  Future<void> writeHomeFiltersInPrefs(
    SharedPreferences prefs,
    HomeFilters filters,
  ) async {
    await _require(prefs.setString(_homeFiltersKey, filters.encode()));
  }

  @override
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
    SharedPreferences prefs,
  ) async {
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

  @override
  Future<PinnedAssignments> loadPinnedAssignments(String account) =>
      runScopedWrite(_readPinnedAssignments, account: account);

  @override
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

  @override
  Future<Set<String>> loadPinnedIds(String account) async =>
      (await loadPinnedAssignments(account)).keys.toSet();

  @override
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

  @override
  Future<LocalCourseworkState> loadCourseworkState(
    String account, {
    Future<bool> Function()? canCommit,
  }) => runScopedWrite(
    _readCourseworkState,
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> saveCourseworkState(
    LocalCourseworkState state,
    String account,
  ) => runScopedWrite(
    (prefs) => writeCourseworkStateInPrefs(prefs, state),
    account: account,
  );

  @override
  Future<LocalCourseworkState> mutateCourseworkState(
    String account, {
    required Future<bool> Function() canCommit,
    required Future<LocalCourseworkState> Function(
      LocalCourseworkState current,
      Object? settingsMetadata,
    )
    transform,
  }) => runScopedWrite(
    (prefs) async {
      final current = await _readCourseworkState(prefs);
      final raw = prefs.get(_cloudSettingsMetaKey);
      final updated = await transform(current, raw);
      if (updated != current) {
        if (!await canCommit()) throw StaleSessionWriteException('课业状态会话已变化');
        await writeCourseworkStateInPrefs(prefs, updated);
      }
      return updated;
    },
    account: account,
    canCommit: canCommit,
  );

  Future<CourseTermPreferences> _readCourseTermPreferences(
    SharedPreferences prefs,
  ) => _readProtected(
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

  @override
  Future<CourseTermPreferences> loadCourseTermPreferences(String account) =>
      runScopedWrite(_readCourseTermPreferences, account: account);

  @override
  Future<void> saveCourseTermPreferences(
    CourseTermPreferences value,
    String account,
  ) => _serialized(() async {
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

  @override
  Future<SyncWatermarkState> loadSyncWatermarks(String account) =>
      runScopedWrite(
        (prefs) async => _readSyncWatermarks(prefs),
        account: account,
      );

  @override
  Future<void> saveSyncWatermarks(
    SyncWatermarkState updates,
    String account, {
    Future<bool> Function()? canCommit,
  }) => runScopedWrite(
    (prefs) async {
      final current = _readSyncWatermarks(prefs);
      final raw = SyncWatermarkState(
        {...current.courses, ...updates.courses},
        v3FormalConfirmedAtUtc: updates.v3FormalHintUpdated
            ? updates.v3FormalConfirmedAtUtc
            : current.v3FormalConfirmedAtUtc,
      ).encode();
      SyncWatermarkState.decode(raw);
      await _writeVerified(prefs, _syncWatermarkKey, raw, '增量同步缓存保存失败');
    },
    account: account,
    canCommit: canCommit,
  );

  @override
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
    Iterable<String> orderedIds,
  ) {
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
  ) => _readProtected(
    prefs,
    _acknowledgedDeadlineChangesKey,
    _decodeAcknowledgedDeadlineChanges,
    () => <String>{},
    _acknowledgedDeadlineRecoveryWarning,
  );

  @override
  Future<Set<String>> loadAcknowledgedDeadlineChangeIds(String account) =>
      runScopedRead(readAcknowledgedDeadlineChangeIdsInPrefs, account: account);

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

  @override
  Future<bool> loadAllowUrgentNightBreakthrough(String account) =>
      runScopedRead((prefs) async {
        final raw = prefs.get(allowUrgentNightBreakthroughKey);
        return raw is bool ? raw : false;
      }, account: account);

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

  @override
  Future<String?> loadDeadlineChannelId(String account) =>
      runScopedRead((prefs) async {
        final raw = prefs.get(deadlineNotificationChannelKey);
        return raw is String ? normalizeDeadlineChannelId(raw) : null;
      }, account: account);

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

  @override
  Future<StudyNotebook> loadNotebook() => runScopedRead(
    (p) => _readProtected(
      p,
      _notebookKey,
      StudyNotebook.decode,
      StudyNotebook.new,
      _notebookRecoveryWarning,
    ),
  );
  @override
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
          AccountSwitchRecoveryCodec.encodeAndVerifyNotebookStatic,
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

  @override
  Future<CloudSyncSettings> loadCloudSyncSettings(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (p) async =>
        _decodeCloudSyncSettings(_readCloudSyncString(p, _cloudSyncMetaKey)),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<CloudSyncLocalSnapshot> loadCloudSyncSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (p) async => _readCloudSyncSnapshot(p),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<
    ({
      CloudSyncLocalSnapshot cloud,
      PinnedAssignments pins,
      CourseTermPreferences courses,
      LocalCourseworkState coursework,
    })
  >
  loadCloudPublication(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) async {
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
        coursework: coursework,
      );
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<(StudyNotebook, CloudSyncSettings)> saveTrackedNotebook(
    String account,
    StudyNotebook Function(StudyNotebook) update, {
    required DateTime now,
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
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
          AccountSwitchRecoveryCodec.encodeAndVerifyNotebookStatic,
        );
        await _checkSyncCommit(canCommit);
        _checkOwner(p, account);
        await _writeVerified(p, _notebookKey, raw, '个人待办与学期归档保存失败');
        return (
          StudyNotebook.decode(raw),
          (metadata: null, alternateKey: false),
        );
      }
      final current = _readCloudSyncSnapshot(p);
      await _checkSyncCommit(canCommit);
      final (next, settings) = _trackManualChanges(
        current,
        update(current.notebook),
        now,
      );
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

  @override
  Future<void> commitCloudSyncSnapshot(
    String account,
    CloudSyncLocalSnapshot expected,
    StudyNotebook notebook,
    CloudSyncSettings settings, {
    required Future<bool> Function() canCommit,
    Future<void> Function()? stageKey,
    void Function()? didCommit,
  }) => runScopedWrite(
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

  @override
  Future<CloudSettingsLocalSnapshot> loadCloudSettingsSnapshot(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) async {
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
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<CloudSettingsLocalSnapshot> saveCloudSettingsProgress(
    String account,
    CloudSettingsLocalSnapshot expected,
    String metadata, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) async {
      _checkSettingsSnapshot(prefs, expected);
      await _writeVerified(
        prefs,
        _cloudSettingsMetaKey,
        metadata,
        '设置同步发件箱保存失败',
      );
      return CloudSettingsLocalSnapshot._(expected.pins, expected.courses, {
        ...expected._values,
        _cloudSettingsMetaKey: metadata,
      });
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<bool> commitCloudSettingsSnapshot(
    String account,
    CloudSettingsLocalSnapshot expected,
    PinnedAssignments pins,
    CourseTermPreferences courses,
    String metadata, {
    required Future<bool> Function() canCommit,
    Map<String, CourseworkSyncChange> courseworkChanges = const {},
    void Function(LocalCourseworkState)? didCommit,
    bool promoteStagedPinReconcile = false,
  }) => runScopedWrite(
    (prefs) async {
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
      bool changed(String key) => !_samePreference(prefs.get(key), values[key]);
      final keys = [
        ..._settingsCheckpointKeys,
        if (nextWork != coursework) _courseworkStateKey,
      ];
      if (keys.any(changed)) {
        await _writeSyncCheckpoint(prefs, keys, canCommit, settings: true, (
          check,
        ) async {
          for (final key in keys.where(changed)) {
            await check();
            if (key == _courseworkStateKey) {
              await writeCourseworkStateInPrefs(prefs, nextWork);
              continue;
            }
            final value = values[key]!;
            if (value is String) {
              await _writeVerified(prefs, key, value, '设置同步本机记录保存失败');
            } else if (!await prefs.setStringList(key, value as List<String>)) {
              throw const LocalStorageWriteException('设置同步旧版置顶镜像保存失败');
            }
          }
        });
      }
      if (promoteStagedPinReconcile) {
        await AccountSwitchRecoveryMachine.promoteStagedPinReconcileAndClearBaseline(
          _driver(prefs),
          ownerHash: _owner(account),
        );
      }
      didCommit?.call(nextWork);
      return true;
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> clearCloudSettingsMetadata(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) => _removeVerified(prefs, _cloudSettingsMetaKey),
    account: account,
    canCommit: canCommit,
  );

  static bool _samePreference(Object? a, Object? b) =>
      a is List && b is List ? listEquals(a, b) : a == b;

  static void _checkSettingsSnapshot(
    SharedPreferences prefs,
    CloudSettingsLocalSnapshot expected,
  ) {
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
  ) => AccountSwitchRecoveryCodec.trackManualChanges(
    current.notebook,
    current.settings,
    next,
    now,
  );

  static String? _encodeCloudSyncSettings(CloudSyncSettings settings) =>
      AccountSwitchRecoveryCodec.encodeCloudSyncSettings(settings);

  static final List<String> _notebookCheckpointKeys =
      StorageKeyRegistry.notebookCheckpointKeys;
  static final List<String> _settingsCheckpointKeys =
      StorageKeyRegistry.settingsCheckpointKeys;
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
      AccountSwitchRecoveryCodec.encodeAndVerifyNotebookStatic,
    );
    final settingsRaw = _encodeCloudSyncSettings(settings);
    if (stageKey != null) {
      await _checkSyncCommit(canCommit);
      await stageKey();
    }
    await _writeSyncCheckpoint(p, _notebookCheckpointKeys, canCommit, (
      check,
    ) async {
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
            p,
            _cloudSyncMetaKey,
            settingsRaw,
            '待办同步元数据保存失败',
          );
        }
      }
    });
    return notebookRaw;
  }

  static Future<void> _checkSyncCommit(
    Future<bool> Function()? canCommit,
  ) async {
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
      AccountSwitchRecoveryCodec.trustedProvenanceKey:
          AccountSwitchRecoveryCodec.trustedProvenanceVersion,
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

  Future<void> _backupDamagedSwitchRaw(
    SharedPreferences p,
    Object pending,
  ) async {
    final raw = pending is String ? pending : jsonEncode(pending);
    final oversized = utf8.encode(raw).length > _maxRecoveryValueBytes;
    if (!oversized) {
      try {
        await _backupDamagedValue(p, _switchKey, raw, _switchRecoveryWarning);
      } on Object catch (error) {
        debugPrint(
          '[JournalRecovery] checkpoint_backup_dropped=1 (${error.runtimeType})',
        );
        await p.reload();
      } finally {
        _recoveryStatusByKey.remove(_switchKey);
      }
    } else {
      debugPrint('[JournalRecovery] checkpoint_backup_dropped=1');
    }
    if (!p.containsKey(_switchRecoveryKey)) {
      await _writeVerified(
        p,
        _switchRecoveryKey,
        jsonEncode(<String, Object?>{
          'type': 'checkpoint_backup_unavailable',
          'size': oversized ? 'above_4_mib' : 'up_to_4_mib',
        }),
        '同步检查点备份失败',
      );
    }
  }

  Future<void> _recoverNotebookCheckpoint(
    SharedPreferences p, {
    bool includeAccountSwitch = false,
  }) async {
    _refreshCheckpointRecovery(p);
    final pending = p.get(_switchKey);
    if (pending == null) {
      // Settle a committed Stage II before a later write changes its evidence,
      // even when Stage III has no hidden assignments to update.
      final owner = p.get(_ownerKey);
      if (!_hasActiveScopeFence && owner is String) {
        await AccountSwitchRecoveryMachine.promoteStagedPinReconcileAndClearBaseline(
          _driver(p),
          ownerHash: owner,
          requireCommittedDigest: true,
        );
      }
      return;
    }
    var recognizedSync = false;
    try {
      final decoded = pending is String ? jsonDecode(pending) : null;
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('本机检查点格式无效');
      }
      recognizedSync =
          decoded[_notebookCheckpointMarker] == true &&
          decoded[AccountSwitchRecoveryCodec.quarantineRestoreMarker] != true &&
          (!decoded.containsKey(_settingsCheckpointMarker) ||
              decoded[_settingsCheckpointMarker] == true) &&
          decoded['owner'] is String &&
          decoded['owner'] == p.getString(_ownerKey);
      final scope = AccountSwitchRecoveryCodec.validateScope(
        p.getString(_ownerKey),
        decoded,
      );
      if (scope.sync) {
        _lastVerifiedRawByKey.clear();
        await _restoreScope(p, decoded);
        await _removeVerified(p, _switchKey);
        _refreshCheckpointRecovery(p);
        return;
      }
      // Class C (regular switch or quarantineRestore): non-activation callers
      // never replay or remove the switch fence.
      if (!includeAccountSwitch) {
        _refreshCheckpointRecovery(p, includePending: true);
        return;
      }
      return;
    } on FormatException {
      // Class D (unrecognized damaged checkpoint): non-activation callers keep
      // disk strictly untouched in S1_DAMAGED_RAW and let the fence throw.
      if (!recognizedSync && !includeAccountSwitch) {
        _refreshCheckpointRecovery(p, includePending: true);
        return;
      }
      if (recognizedSync) {
        // Class B (damaged same-account cloud sync transaction, CT-03b):
        // active scope stays owned & readable; block cloud push until ack.
        try {
          await _backupDamagedSwitchRaw(p, pending);
          final owner = p.getString(_ownerKey);
          if (owner != null) {
            final decodedState = _tryDecodeRecoveryState(p);
            if (!decodedState.corrupted) {
              final nextState = decodedState.state
                  .copyWith(
                    activeScopeProvenanceOwner:
                        decodedState.state.activeScopeProvenanceOwner ??
                        (AccountSwitchRecoveryMachine.hasAnyNonEmptyArchive(
                              _driver(p),
                            )
                            ? null
                            : owner),
                    rawBackupPendingOwners:
                        AccountSwitchRecoveryMachine.unionOwner(
                          decodedState.state.rawBackupPendingOwners,
                          owner,
                        ),
                  )
                  .updateAccount(
                    owner,
                    (entry) => entry.copyWith(requiresRecoveryAck: true),
                  );
              await _writeVerified(
                p,
                _recoveryStateKey,
                nextState.encode(),
                '恢复状态保存失败',
              );
            }
          }
          await _removeVerified(p, _switchKey);
          _refreshCheckpointRecovery(p);
        } on Object catch (error) {
          debugPrint(
            '[JournalRecovery] checkpoint_recovery_deferred=1 (${error.runtimeType})',
          );
          _refreshCheckpointRecovery(p, includePending: true);
        }
      }
    }
  }

  Future<void> _removeVerified(SharedPreferences p, String key) async {
    try {
      if (await p.remove(key)) return;
    } on Object catch (error) {
      debugPrint('[JournalRecovery] remove_verify_retry=${error.runtimeType}');
    }
    try {
      await p.reload();
      _prefsCacheDirtyAfterFailedReload = false;
    } catch (reloadError) {
      _prefsCacheDirtyAfterFailedReload = true;
      throw LocalStorageWriteException('待办同步本机记录删除结果未确认；重新读取也失败：$reloadError');
    }
    if (p.containsKey(key)) {
      throw const LocalStorageWriteException('待办同步本机记录删除失败');
    }
  }

  @override
  Future<PersonalWorkspace> loadPersonalWorkspace() => runScopedRead(
    (p) => _readProtected(
      p,
      _personalKey,
      PersonalWorkspace.decode,
      PersonalWorkspace.new,
      '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
    ),
  );
  @override
  Future<void> savePersonalWorkspace(PersonalWorkspace value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(p);
        _checkOwner(p, account);
        await _protectExisting(
          p,
          _personalKey,
          PersonalWorkspace.decode,
          '部分个人计划与记录无法读取，原始数据已保留备份；空记录仅为临时显示，请勿覆盖原数据。',
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          AccountSwitchRecoveryCodec.encodeAndVerifyPersonalStatic,
        );
        _checkOwner(p, account);
        await _writeVerified(p, _personalKey, raw, '个人计划与记录保存失败');
      });

  @override
  Future<({PersonalWorkspace previous, PersonalWorkspace next})>
  updatePersonalWorkspace(
    String account,
    PersonalWorkspace Function(PersonalWorkspace) update, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) async {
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
        AccountSwitchRecoveryCodec.encodeAndVerifyPersonalStatic,
      );
      await _checkSyncCommit(canCommit);
      _checkOwner(prefs, account);
      await _writeVerified(prefs, _personalKey, raw, '个人计划与记录保存失败');
      return (previous: previous, next: PersonalWorkspace.decode(raw));
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<CourseNoticeCollection> loadCourseNotices() => runScopedRead(
    (p) => _readProtected(
      p,
      _noticesKey,
      CourseNoticeCollection.decode,
      CourseNoticeCollection.new,
      '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
    ),
  );

  @override
  Future<void> saveCourseNotices(
    CourseNoticeCollection value,
    String account,
  ) => _serialized(() async {
    final p = await SharedPreferences.getInstance();
    await _recoverNotebookCheckpoint(p);
    _checkOwner(p, account);
    await _protectExisting(
      p,
      _noticesKey,
      CourseNoticeCollection.decode,
      '部分课程通知缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新同步获取。',
    );
    final raw = await _encodeVerifiedPayload(
      value.toJson(),
      AccountSwitchRecoveryCodec.encodeAndVerifyNoticesStatic,
    );
    _checkOwner(p, account);
    await _writeVerified(p, _noticesKey, raw, '课程通知保存失败');
  });

  @override
  Future<CourseChapterCatalog> loadCourseChapters() => runScopedRead(
    (p) => _readProtected(
      p,
      _chaptersKey,
      CourseChapterCatalog.decode,
      CourseChapterCatalog.new,
      '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
    ),
  );

  @override
  Future<void> saveCourseChapters(CourseChapterCatalog value, String account) =>
      _serialized(() async {
        final p = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(p);
        _checkOwner(p, account);
        await _protectExisting(
          p,
          _chaptersKey,
          CourseChapterCatalog.decode,
          '部分章节进度缓存无法读取，原始数据已保留备份；空记录仅为临时显示，请重新手动读取。',
        );
        final raw = await _encodeVerifiedPayload(
          value.toJson(),
          AccountSwitchRecoveryCodec.encodeAndVerifyChaptersStatic,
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

  ScopedPrefDriver _driver(SharedPreferences prefs) =>
      _PrefsDriver(this, prefs);

  ({bool corrupted, AccountSwitchRecoveryState state}) _tryDecodeRecoveryState(
    SharedPreferences prefs,
  ) => AccountSwitchRecoveryMachine.tryDecodeState(_driver(prefs));

  bool hasUnresolvedDoubtfulActiveScopeInPrefs(SharedPreferences prefs) =>
      AccountSwitchRecoveryMachine.hasUnresolvedDoubtfulActiveScope(
        _driver(prefs),
      );

  bool canReadActiveScopeInPrefs(SharedPreferences prefs, {String? account}) =>
      AccountSwitchRecoveryMachine.canReadActiveScope(
        _driver(prefs),
        account: account,
      );

  void ensureActiveScopeReadableInPrefs(
    SharedPreferences prefs, {
    String? account,
    bool throwStale = false,
    String? message,
  }) {
    final driver = _driver(prefs);
    _hasActiveScopeFence = !AccountSwitchRecoveryMachine.canReadActiveScope(
      driver,
    );
    if (!AccountSwitchRecoveryMachine.canReadActiveScope(
      driver,
      account: account,
    )) {
      final detail =
          message ??
          (throwStale ? '当前账号会话已变化，旧写入已拒绝提交' : '账号本机记录切换未完成，请重新登录后恢复');
      if (throwStale) throw StaleSessionWriteException(detail);
      throw StateError(detail);
    }
  }

  bool hasQuarantineOrRecoveryZoneInPrefs(SharedPreferences prefs) =>
      AccountSwitchRecoveryMachine.hasQuarantineOrRecoveryZone(_driver(prefs));

  Future<T> runScopedRead<T>(
    Future<T> Function(SharedPreferences prefs) action, {
    String? account,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    await _recoverNotebookCheckpoint(prefs);
    ensureActiveScopeReadableInPrefs(prefs, account: account);
    return action(prefs);
  });

  void _checkOwner(
    SharedPreferences prefs,
    String account, {
    String message = '当前账号会话已变化，旧写入已拒绝提交',
  }) => ensureActiveScopeReadableInPrefs(
    prefs,
    account: account,
    throwStale: true,
    message: message,
  );

  /// Runs an account-scoped preference or cross-engine side-effect inside the
  /// serialized repository queue (holding the native write lease when enabled),
  /// verifying the commit gate, checkpoint recovery, and active scope fence.
  Future<T> runScopedWrite<T>(
    Future<T> Function(SharedPreferences prefs) action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) => _serialized(() async {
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
    } else {
      ensureActiveScopeReadableInPrefs(
        prefs,
        throwStale: true,
        message: '账号本机记录切换未完成，请重新登录后恢复',
      );
    }
    return action(prefs);
  });

  @override
  Future<T> runSerializedSideEffect<T>(
    Future<T> Function() action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) => runScopedWrite(
    (_) => action(),
    account: account,
    canCommit: canCommit,
    rejectedMessage: rejectedMessage,
  );

  /// Serializes device metadata with other preference writers, without
  /// opening an account scope during an unfinished account transition.
  Future<T> runDeviceSettingsWrite<T>(
    Future<T> Function(SharedPreferences prefs) action,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    if (!crossEngineLockEnabled) await _reloadPrefsClearingDirtyFlag(prefs);
    return action(prefs);
  });

  @override
  Future<void> validateBackupOwner(BackupSnapshot snapshot, String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(prefs);
        _checkOwner(prefs, account, message: '当前账号已变化，请重新打开备份页面');
        if (snapshot.owner != _owner(account)) throw StateError('此备份不属于当前账号');
      });

  @override
  Future<BackupSnapshot> createBackupSnapshot(String account) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        await _recoverNotebookCheckpoint(prefs);
        _checkOwner(prefs, account, message: '当前账号已变化，请重新打开备份页面');
        if (recoveryWarning != null) {
          throw StateError('检测到本机数据恢复警告，当前数据不完整，已阻止导出。原始损坏数据仍保留在本机。');
        }
        final state = await _read();
        final bg = await bg_codec
            .ReminderAndBackgroundPrefsCodec.loadAndMigrateUnlocked();
        final snapshot = BackupSnapshot.create(
          owner: _owner(account),
          createdAt: _now(),
          records: state.byId.values.toList(),
          courseTaskKeys: state.courseTaskKeys,
          hidden: state.hidden.intersection(state.byId.keys.toSet()),
          courses: await _loadCourses(account: account),
          unfollowed:
              (prefs.getStringList(StorageKeyRegistry.unfollowedCourses) ?? [])
                  .toSet(),
          reminderOffsets: await bg_codec
              .ReminderAndBackgroundPrefsCodec.loadOffsetsMinutesUnlocked(),
          autoSyncIntervalMinutes: bg.enabled ? bg.intervalMinutes : 0,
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
          courseTermPreferences: await _readCourseTermPreferences(prefs),
        );
        if (recoveryWarning != null) {
          throw StateError('检测到本机数据恢复警告，当前数据不完整，已阻止导出。原始损坏数据仍保留在本机。');
        }
        return snapshot;
      });

  /// Restore only absent records/preferences. Imported observations must be
  /// confirmed by a real sync before they can drive submission UI or reminders.
  @override
  Future<bool> restoreBackupSnapshot(
    BackupSnapshot snapshot,
    String account, {
    Future<Set<String>?> Function(Object? metadata)? syncedCourseworkKeys,
    Future<bool> Function()? canCommit,
  }) => runScopedWrite(
    (prefs) async {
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
          availableFromText: a.availableFromText,
        );
        final taskKey = validated.courseTaskKeys[a.id];
        if (taskKey != null) state.courseTaskKeys[a.id] = taskKey;
        if (validated.hidden.contains(a.id)) state.hidden.add(a.id);
      }
      final courses = {
        for (final c in await _loadCourses(account: account)) c.key: c,
      };
      for (final c in validated.courses) {
        final existing = courses[c.key];
        courses[c.key] = existing == null
            ? c
            : existing.mergeMissingMetadata(c);
      }
      final before = <String, dynamic>{
        'owner': prefs.getString(_ownerKey),
        'values': {
          for (final key in _scopedKeys)
            if (prefs.containsKey(key)) key: prefs.get(key),
        },
      };
      // The same durable checkpoint as account activation. On restart activation
      // repairs an interrupted restore before exposing any records.
      await _checkSyncCommit(canCommit);
      await _require(prefs.setString(_switchKey, jsonEncode(before)));
      try {
        await _save(state, canCommit: canCommit);
        await _checkSyncCommit(canCommit);
        await _require(
          prefs.setString(
            StorageKeyRegistry.courseRefs,
            jsonEncode(courses.values.map((c) => c.toJson()).toList()),
          ),
        );
        await _checkSyncCommit(canCommit);
        if (!prefs.containsKey(StorageKeyRegistry.unfollowedCourses)) {
          await _require(
            prefs.setStringList(
              StorageKeyRegistry.unfollowedCourses,
              validated.unfollowed.toList(),
            ),
          );
        }
        if (!prefs.containsKey(StorageKeyRegistry.reminderOffsetsMinutes)) {
          await _require(
            prefs.setStringList(
              StorageKeyRegistry.reminderOffsetsMinutes,
              validated.reminderOffsets.map((v) => '$v').toList(),
            ),
          );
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
        final keys = local.plans
            .map((p) => '${p.day}:${p.assignmentId}')
            .toSet();
        final merged = PersonalWorkspace(
          work: {...imported.work, ...local.work},
          plans: [
            ...local.plans,
            ...imported.plans.where(
              (p) => !keys.contains('${p.day}:${p.assignmentId}'),
            ),
          ],
          summaryEnabled: local.summaryEnabled,
          summaryHour: local.summaryHour,
          summaryMinute: local.summaryMinute,
        );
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
            prefs,
            _cloudSyncMetaKey,
            nextSettings,
            '待办同步元数据保存失败',
          );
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
          )).mergeImported(validated.notices, validEntryIds: validEntryIds);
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
          )).mergeImported(validated.chapters, validEntryIds: validEntryIds);
          final chaptersRaw = chapters.encode();
          CourseChapterCatalog.decode(chaptersRaw);
          await _require(prefs.setString(_chaptersKey, chaptersRaw));
        }
        if (validated.pinned.isNotEmpty || validated.pinned.manuallyOrdered) {
          final localPins = await _readPinnedAssignments(prefs);
          final mergedPins = localPins.mergeBackup(validated.pinned);
          final mirrorFailure = await _writePinnedAssignments(
            prefs,
            mergedPins,
          );
          if (mirrorFailure != null) {
            Error.throwWithStackTrace(mirrorFailure.error, mirrorFailure.stack);
          }
        }
        if (validated.courseworkState.isNotEmpty) {
          final localCoursework = await _readCourseworkState(prefs);
          final raw = prefs.get(_cloudSettingsMetaKey);
          final known = raw == null
              ? const <String>{}
              : await syncedCourseworkKeys?.call(raw);
          final mergedCoursework = CourseworkDeadline.reconcileWithAssignments(
            localCoursework.mergeBackup(
              validated.courseworkState,
              syncedCanonicalKeys:
                  known ??
                  {
                    for (final key in localCoursework.entries.keys)
                      if (LocalCourseworkState.isSyncedKey(key)) key,
                  },
            ),
            state.byId.values,
            syncedCanonicalKeys: known,
            onAliasConflict: (_) =>
                debugPrint('[Coursework] Conflicting backup aliases retained'),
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
    rejectedMessage: '当前账号已变化，请重新打开备份页面',
  );

  // Forward-recovery account switching state machine (W0..W9).
  @override
  Future<void> activateAccount(String account, {String? previousAccount}) =>
      _serialized(() async {
        recoveryWarning = null;
        _lastVerifiedRawByKey.clear();
        final prefs = await SharedPreferences.getInstance();
        await AccountSwitchRecoveryMachine.activateAccount(
          _driver(prefs),
          account,
          previousAccount: previousAccount,
          recoverSameAccountSyncCheckpoint: () =>
              _recoverNotebookCheckpoint(prefs, includeAccountSwitch: false),
        );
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
      _prefsCacheDirtyAfterFailedReload = false;
    } catch (reloadError) {
      _prefsCacheDirtyAfterFailedReload = true;
      throw LocalStorageWriteException(
        '$failureMessage，写入结果未确认；重新读取也失败：$reloadError',
      );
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
    SharedPreferences prefs,
    Map<String, dynamic> snapshot,
  ) {
    final validated = AccountSwitchRecoveryCodec.validateScope(
      prefs.getString(_ownerKey),
      snapshot,
    );
    return (sync: validated.sync, values: validated.values);
  }

  static Future<void> _restoreScope(
    SharedPreferences prefs,
    Map<String, dynamic> snapshot,
  ) async {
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
    await _require(
      owner == null
          ? prefs.remove(_ownerKey)
          : prefs.setString(_ownerKey, owner),
    );
  }

  final Map<String, String> _recoveryStatusByKey = {};
  static final Set<String> _publicationKeys =
      StorageKeyRegistry.publicationKeys;
  static final Set<String> _accountReloadKeys =
      StorageKeyRegistry.accountReloadKeys;

  @visibleForTesting
  static ({
    List<String> scopedKeys,
    List<String> notebookCheckpointKeys,
    List<String> settingsCheckpointKeys,
    Set<String> publicationKeys,
    Set<String> accountReloadKeys,
  })
  get storageKeyListsForTest => (
    scopedKeys: _scopedKeys,
    notebookCheckpointKeys: _notebookCheckpointKeys,
    settingsCheckpointKeys: _settingsCheckpointKeys,
    publicationKeys: _publicationKeys,
    accountReloadKeys: _accountReloadKeys,
  );
  @override
  bool get accountReloadDataNeedsRecovery =>
      _accountReloadKeys.any(_recoveryStatusByKey.containsKey);
  int _accountReloadRecoveryRevision = 0;
  @override
  int get accountReloadRecoveryRevision => _accountReloadRecoveryRevision;
  @override
  bool get syncCheckpointNeedsRecovery =>
      _recoveryStatusByKey.containsKey(_switchRecoveryKey);
  String? _checkpointRecoveryFingerprint;
  @override
  String? get checkpointRecoveryFingerprint => _checkpointRecoveryFingerprint;
  String? _unverifiedRecoveryAccount;

  @override
  bool hasUnverifiedCheckpointCopy(String account) =>
      _unverifiedRecoveryAccount == _owner(account);

  @override
  Future<bool> cloudPushIsAllowed(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (_) async => !syncCheckpointNeedsRecovery,
    account: account,
    canCommit: canCommit,
  );

  void _refreshCheckpointRecovery(
    SharedPreferences prefs, {
    bool includePending = false,
  }) {
    final summary = AccountSwitchRecoveryMachine.computeRecoveryStatus(
      _driver(prefs),
      includePending: includePending,
    );
    _hasActiveScopeFence = summary.hasActiveScopeFence;
    _unverifiedRecoveryAccount = summary.unverifiedRecoveryAccount;
    _checkpointRecoveryFingerprint = summary.checkpointRecoveryFingerprint;
    if (_checkpointRecoveryFingerprint != null) {
      _recoveryStatusByKey[_switchRecoveryKey] = _switchRecoveryWarning;
    } else {
      _recoveryStatusByKey.remove(_switchRecoveryKey);
    }
  }

  @override
  Future<CheckpointRecoveryCopies?> readCheckpointRecoveryCopies(
    String account, {
    required Future<bool> Function() canCommit,
  }) => _serialized(() async {
    if (!await canCommit()) return null;
    final prefs = await SharedPreferences.getInstance();
    if (!crossEngineLockEnabled) await prefs.reload();
    if (!await canCommit()) return null;
    return AccountSwitchRecoveryMachine.buildRecoveryCopies(
      _driver(prefs),
      _owner(account),
    );
  });

  @override
  bool get hasActiveScopeFence => _hasActiveScopeFence;

  @override
  Future<bool> checkActiveScopeFence() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    _refreshCheckpointRecovery(prefs, includePending: true);
    return _hasActiveScopeFence;
  });

  @override
  Future<void> deactivateActiveScopePreservingRecords() => _serialized(
    () async {
      final prefs = await SharedPreferences.getInstance();
      await AccountSwitchRecoveryMachine.deactivateActiveScopePreservingRecords(
        _driver(prefs),
      );
    },
  );

  @override
  Future<void> clearOnLogout({
    Future<bool> Function()? revokeCredentials,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final preserve = hasQuarantineOrRecoveryZoneInPrefs(prefs);
    if (preserve) {
      await AccountSwitchRecoveryMachine.deactivateActiveScopePreservingRecords(
        _driver(prefs),
      );
    }
    if (revokeCredentials != null && !await revokeCredentials()) return;
    if (!preserve) await _clearAllInPrefs(prefs);
  });

  @override
  Future<bool> dismissUnverifiedRecoveryCopy(
    String account, {
    required int slot,
    required String bundleFingerprint,
    required Future<bool> Function() canCommit,
  }) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    return AccountSwitchRecoveryMachine.dismissUnverifiedRecoveryCopy(
      _driver(prefs),
      account,
      slot: slot,
      bundleFingerprint: bundleFingerprint,
      canCommit: canCommit,
    );
  });

  @override
  Future<SettingsRollbackBaseline?> readPendingSettingsRollbackBaseline(
    String account,
  ) => runScopedRead(
    (prefs) async =>
        AccountSwitchRecoveryMachine.readPendingSettingsRollbackBaseline(
          _driver(prefs),
          account,
        ),
    account: account,
  );

  @override
  Future<PendingPinReconcileIntent?> readPendingPinReconcileIntent(
    String account,
  ) => runScopedRead(
    (prefs) async => AccountSwitchRecoveryMachine.readPendingPinReconcileIntent(
      _driver(prefs),
      account,
    ),
    account: account,
  );

  @override
  Future<void> savePendingPinReconcileIntent(
    String account,
    PendingPinReconcileIntent intent, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) => AccountSwitchRecoveryMachine.savePendingPinReconcileIntent(
      _driver(prefs),
      account,
      intent,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> clearStagedPinReconcileIntent(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) => AccountSwitchRecoveryMachine.clearStagedPinReconcileIntent(
      _driver(prefs),
      account,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> markSettingsRollbackReconciled(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) => AccountSwitchRecoveryMachine.markSettingsRollbackReconciled(
      _driver(prefs),
      account,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> clearPendingPinUnhideKeys(
    String account, {
    required Future<bool> Function() canCommit,
  }) => runScopedWrite(
    (prefs) => AccountSwitchRecoveryMachine.clearPendingPinUnhideKeys(
      _driver(prefs),
      account,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> acknowledgeObservedPinKeys(
    String account,
    Set<String> observedPinKeys, {
    Future<bool> Function()? canCommit,
  }) => runScopedWrite(
    (prefs) => AccountSwitchRecoveryMachine.acknowledgeObservedPinKeys(
      _driver(prefs),
      account,
      observedPinKeys,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<bool> clearCloudCheckpointRecoveryBackup(
    String account, {
    required String fingerprint,
    required Future<bool> Function() canCommit,
  }) => _serialized(() async {
    await _checkSyncCommit(canCommit);
    final prefs = await SharedPreferences.getInstance();
    if (!crossEngineLockEnabled) await prefs.reload();
    return AccountSwitchRecoveryMachine.clearCloudCheckpointRecoveryBackup(
      _driver(prefs),
      account,
      fingerprint: fingerprint,
      currentAckFingerprint: () => checkpointRecoveryFingerprint,
      currentNeedsRecovery: () => syncCheckpointNeedsRecovery,
      checkCommit: () => _checkSyncCommit(canCommit),
    );
  });
  @override
  String? get recoveryWarning => _recoveryStatusByKey.isEmpty
      ? null
      : _recoveryStatusByKey.values.join('；');
  @override
  set recoveryWarning(String? value) {
    _recoveryStatusByKey.clear();
    if (value != null && value.isNotEmpty) {
      _recoveryStatusByKey['_external'] = value;
    }
  }

  @override
  Future<List<CourseRef>> loadCourses({String? account}) =>
      _serialized(() => _loadCourses(account: account));

  Future<List<CourseRef>> _loadCourses({String? account}) async {
    final p = await SharedPreferences.getInstance();
    await _recoverNotebookCheckpoint(p);
    if (account != null) {
      _checkOwner(p, account);
    } else {
      ensureActiveScopeReadableInPrefs(p);
    }
    final raw = p.get(StorageKeyRegistry.courseRefs);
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
      if (!p.containsKey(StorageKeyRegistry.courseRefsRecoveryBackup)) {
        await _require(
          p.setString(
            StorageKeyRegistry.courseRefsRecoveryBackup,
            raw is String ? raw : jsonEncode(raw),
          ),
        );
      }
      _setRecoveryStatus(
        StorageKeyRegistry.courseRefs,
        '部分课程资料无法读取，原始资料已备份；已保留可读取的作业，请重新同步。',
      );
    }
    return valid;
  }

  @override
  Future<void> saveCourses(
    List<CourseRef> courses, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _serialized(() async {
    final p = await SharedPreferences.getInstance();
    if (!crossEngineLockEnabled) {
      await p.reload();
    }
    if (canCommit != null && !await canCommit()) {
      throw StaleSessionWriteException('账号会话已变化，旧课程结果已拒绝提交');
    }
    await _recoverNotebookCheckpoint(p);
    if (account != null) {
      _checkOwner(p, account);
    } else {
      ensureActiveScopeReadableInPrefs(
        p,
        throwStale: true,
        message: '账号本机记录切换未完成，请重新登录后恢复',
      );
    }
    await _writeVerified(
      p,
      StorageKeyRegistry.courseRefs,
      jsonEncode(courses.map((c) => c.toJson()).toList()),
      '课程保存失败',
    );
  });

  @override
  Future<List<Assignment>> loadHiddenAssignments() => _serialized(() async {
    final state = await _read();
    return state.byId.values.where((a) => state.hidden.contains(a.id)).toList()
      ..sort(Assignment.compareByDeadline);
  });

  Future<void>? _tail;

  Future<void> _reloadPrefsClearingDirtyFlag(SharedPreferences prefs) async {
    await prefs.reload();
    _prefsCacheDirtyAfterFailedReload = false;
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    // Seed lazily in the caller's zone, including WidgetTester's fake clock.
    final result = (_tail ?? Future<void>.value()).then((_) async {
      if (!crossEngineLockEnabled) {
        if (_prefsCacheDirtyAfterFailedReload) {
          final prefs = await SharedPreferences.getInstance();
          await _reloadPrefsClearingDirtyFlag(prefs);
        }
        return action();
      }
      final acquired = await _backgroundReminderGateway.acquireWriteLease(
        _writeOwner,
      );
      if (!acquired) {
        throw StateError('本机数据正在被另一后台任务更新，请稍后重试');
      }
      Object? primaryError;
      StackTrace? primaryStack;
      try {
        final prefs = await SharedPreferences.getInstance();
        await _reloadPrefsClearingDirtyFlag(prefs);
        return await action();
      } catch (error, stack) {
        primaryError = error;
        primaryStack = stack;
        rethrow;
      } finally {
        try {
          await _backgroundReminderGateway.releaseWriteLease(_writeOwner);
        } catch (releaseError, releaseStack) {
          _backgroundReminderGateway.schedulePendingWriteReleaseRetry(
            _writeOwner,
          );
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

  @override
  void dispose() {
    _backgroundReminderGateway.cancelPendingWriteReleaseRetry(_writeOwner);
  }

  @override
  Future<List<Assignment>> loadJournal() =>
      _serialized(() async => (await _read()).journal);

  @override
  Future<List<Assignment>> loadAssignments() =>
      _serialized(() async => (await _read()).pending);

  @override
  Future<DateTime?> lastSyncAt() =>
      _serialized(() async => (await _read()).lastSync);

  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) => _serialized(() async {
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

  @override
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
  @override
  Future<List<Assignment>> updateCompletionMany(
    Iterable<String> ids,
    bool hidden, {
    Future<bool> Function()? canCommit,
  }) => _serialized(() async {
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
    List<Assignment> existing,
    List<Assignment> incoming, {
    Set<String> hiddenCompletedIds = const {},
    bool includeCompleted = false,
  }) {
    final state = LocalJournalState(existing, {...hiddenCompletedIds}, null);
    state.merge(incoming);
    return includeCompleted ? state.journal : state.pending;
  }

  @override
  Future<void> clear() => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    if (hasQuarantineOrRecoveryZoneInPrefs(prefs)) {
      await AccountSwitchRecoveryMachine.deactivateActiveScopePreservingRecords(
        _driver(prefs),
      );
      return;
    }
    await _clearAllInPrefs(prefs);
  });

  Future<void> _clearAllInPrefs(SharedPreferences prefs) async {
    _lastVerifiedRawByKey.clear();
    var failures = 0;
    for (final key in {
      StorageKeyRegistry.syncAttemptAt,
      StorageKeyRegistry.syncDataAt,
      StorageKeyRegistry.courseRefs,
      StorageKeyRegistry.unfollowedCourses,
      _oldItems,
      _oldHidden,
      _oldSync,
      _key,
      StorageKeyRegistry.chaoxingJournalV2RecoveryBackup,
      StorageKeyRegistry.chaoxingJournalV2RecoveryBackups,
      ..._scopedKeys,
      _ownerKey,
      _switchKey,
      _switchRecoveryKey,
      _switchRecoveryHistoryKey,
      _switchRecoveryOwnerKey,
      _recoveryStateKey,
      StorageKeyRegistry.journalAccountSwitchRecoveryScopes,
      ...prefs.getKeys().where(
        (key) =>
            key.startsWith(_archivePrefix) ||
            key.startsWith(_unverifiedActivePrefix) ||
            key.startsWith(_unverifiedHistoryPrefix),
      ),
    }) {
      try {
        await _removeVerified(prefs, key);
      } on Object {
        failures++;
      }
    }
    _refreshCheckpointRecovery(prefs);
    if (failures != 0) {
      debugPrint('[JournalRecovery] logout_cleanup_failed=$failures');
      throw const LocalStorageWriteException('待办同步本机记录删除失败');
    }
  }

  Future<LocalJournalState> _read() async {
    final prefs = await SharedPreferences.getInstance();
    await _recoverNotebookCheckpoint(prefs);
    ensureActiveScopeReadableInPrefs(prefs);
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
        final valid = await _readRecords(
          records,
          prefs,
          encoded,
          courseTaskKeys: courseTaskKeys,
        );
        return LocalJournalState(
          valid,
          Set<String>.from(decoded['hidden'] as List),
          DateTime.tryParse(decoded['lastSync'] as String? ?? '')?.toLocal(),
          courseTaskKeys: courseTaskKeys,
        );
      } on FormatException {
        await _backupDamaged(prefs, encoded);
        return LocalJournalState([], {}, null);
      } on TypeError {
        await _backupDamaged(prefs, encoded);
        return LocalJournalState([], {}, null);
      }
    }
    if (!prefs.containsKey(_oldItems) &&
        !prefs.containsKey(_oldHidden) &&
        !prefs.containsKey(_oldSync)) {
      return LocalJournalState([], {}, null);
    }
    final rawLegacy = prefs.getString(_oldItems) ?? '[]';
    List<Assignment> items;
    try {
      items = await _readRecords(
        jsonDecode(rawLegacy) as List,
        prefs,
        rawLegacy,
      );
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
    final state = LocalJournalState(
      retained,
      hidden,
      foreignOnly
          ? null
          : DateTime.tryParse(prefs.getString(_oldSync) ?? '')?.toLocal(),
    );
    await _save(state);
    for (final key in [_oldItems, _oldHidden, _oldSync]) {
      await prefs.remove(key);
    }
    return state;
  }

  Future<List<Assignment>> _readRecords(
    List<Object?> records,
    SharedPreferences prefs,
    String raw, {
    Map<String, String>? courseTaskKeys,
  }) async {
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
    final key = StorageKeyRegistry.singleRecoveryBackupOf(dataKey);
    if (!prefs.containsKey(key) && !await prefs.setString(key, raw)) {
      _setRecoveryStatus(dataKey, _recoveryWriteFailedWarning);
      await prefs.reload();
      throw StateError(_recoveryWriteFailedWarning);
    }
    if (prefs.getString(key) != raw) {
      final additionalKey = StorageKeyRegistry.historyRecoveryBackupsOf(
        dataKey,
      );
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
    LocalJournalState state, {
    Future<bool> Function()? canCommit,
    String rejectedMessage = '账号会话已变化，旧写入已拒绝提交',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = await _encodeVerifiedPayload(
      state.toJson(),
      AccountSwitchRecoveryCodec.encodeJournalStatic,
    );
    if (canCommit != null && !await canCommit()) {
      throw StaleSessionWriteException(rejectedMessage);
    }
    final timing = SyncTimingRecorder.current;
    final changed = timing != null && prefs.get(_key) != raw;
    await _writeVerified(prefs, _key, raw, '未能保存本机作业记录');
    if (changed) timing.journalChanged = true;
  }
}

class _PrefsDriver implements ScopedPrefDriver {
  const _PrefsDriver(this._repo, this._prefs);

  final LocalAssignmentRepository _repo;
  final SharedPreferences _prefs;

  @override
  Object? readRaw(String key) => _prefs.get(key);

  @override
  String? readString(String key) => _prefs.getString(key);

  @override
  bool hasKey(String key) => _prefs.containsKey(key);

  @override
  Set<String> allKeys() => _prefs.getKeys();

  @override
  Future<bool> putString(String key, String value) =>
      _prefs.setString(key, value);

  @override
  Future<bool> deleteKey(String key) => _prefs.remove(key);

  @override
  Future<void> writeVerified(String key, String value, String failureMessage) =>
      _repo._writeVerified(_prefs, key, value, failureMessage);

  @override
  Future<void> removeVerified(String key) => _repo._removeVerified(_prefs, key);

  @override
  Future<void> restoreScope(Map<String, dynamic> snapshot) =>
      LocalAssignmentRepository._restoreScope(_prefs, snapshot);

  @override
  Future<void> backupDamagedSwitchRaw(Object pending) =>
      _repo._backupDamagedSwitchRaw(_prefs, pending);

  @override
  void refreshCheckpointRecovery({bool includePending = false}) =>
      _repo._refreshCheckpointRecovery(_prefs, includePending: includePending);

  @override
  void clearVerifiedCache() => _repo._lastVerifiedRawByKey.clear();
}
