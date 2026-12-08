import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shared unlocked persistence helpers for reminder offset rules and
/// background-check settings, invoked both inside outer repository write leases
/// (for example backup snapshot assembly) and by
/// `SharedPrefsReminderSettingsDirectWritesRepository`.
abstract final class ReminderAndBackgroundPrefsCodec {
  static const String _offsetsPref = StorageKeyRegistry.reminderOffsetsMinutes;
  static const String _bgEnabledPref =
      StorageKeyRegistry.backgroundCheckEnabledV1;
  static const String _bgIntervalPref =
      StorageKeyRegistry.backgroundCheckIntervalMinutesV1;
  static const String _bgListenerPref =
      StorageKeyRegistry.notificationListenerEnabledV1;
  static const String _bgNewAssignmentPref =
      StorageKeyRegistry.newAssignmentReminderEnabledV1;
  static const String _bgLegacyIntervalPref =
      StorageKeyRegistry.autoSyncIntervalMinutes;
  static const String _bgLegacyMigrationPref =
      StorageKeyRegistry.backgroundCheckLegacyMigrationV1;

  static Future<List<int>> loadOffsetsMinutesUnlocked({
    SharedPreferences? prefs,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    return ReminderRulePolicy.normalizeStoredOffsets(
      store
          .getStringList(_offsetsPref)
          ?.map((item) => int.tryParse(item))
          .whereType<int>()
          .toList(),
    );
  }

  static Future<List<int>> saveOffsetsMinutesUnlocked(
    List<int> offsetsMinutes, {
    SharedPreferences? prefs,
  }) async {
    if (offsetsMinutes.any(
      (item) => item < 1 || item > ReminderRuleLimits.maxOffsetMinutes,
    )) {
      throw ArgumentError.value(
        offsetsMinutes,
        'offsetsMinutes',
        '提醒时间必须为 1 至 525600 分钟',
      );
    }
    final normalized = ReminderRulePolicy.normalizeOffsets(offsetsMinutes);
    if (normalized.length > ReminderRuleLimits.maxRuleCount) {
      throw ArgumentError.value(
        offsetsMinutes,
        'offsetsMinutes',
        '最多保存 32 条提醒规则',
      );
    }
    final store = prefs ?? await SharedPreferences.getInstance();
    final expected = normalized.map((item) => item.toString()).toList();
    final saved = await store.setStringList(_offsetsPref, expected);
    if (!saved) {
      try {
        await store.reload();
      } on Object {
        throw StateError('提醒设置保存结果无法确认，请稍后重试');
      }
      final persisted = store.getStringList(_offsetsPref);
      if (persisted == null ||
          persisted.length != expected.length ||
          Iterable<int>.generate(
            expected.length,
          ).any((index) => persisted[index] != expected[index])) {
        throw StateError('提醒设置未能保存，请重试');
      }
    }
    return normalized;
  }

  static Future<void> clearOffsetsUnlocked({SharedPreferences? prefs}) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.remove(_offsetsPref);
  }

  static Future<BackgroundCheckSettings> loadAndMigrateUnlocked({
    SharedPreferences? prefs,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    if (prefs == null) await p.reload();
    final migrated = p.getBool(_bgLegacyMigrationPref) == true;
    final hasNewInterval = p.containsKey(_bgIntervalPref);

    if (!migrated || !hasNewInterval) {
      final legacy = p.get(_bgLegacyIntervalPref);
      final enabled = legacy is! int || legacy != 0;
      final interval = _readInterval(legacy);
      await _writeVerifiedBackgroundPref(p, _bgEnabledPref, enabled);
      await _writeVerifiedBackgroundPref(p, _bgIntervalPref, interval);
      if (!p.containsKey(_bgListenerPref)) {
        await _writeVerifiedBackgroundPref(p, _bgListenerPref, false);
      }
      if (!p.containsKey(_bgNewAssignmentPref)) {
        await _writeVerifiedBackgroundPref(p, _bgNewAssignmentPref, true);
      }
      await _writeVerifiedBackgroundPref(p, _bgLegacyMigrationPref, true);
      // Keep the legacy value for backup and older-client compatibility.
      await _writeVerifiedBackgroundPref(
        p,
        _bgLegacyIntervalPref,
        enabled ? interval : 0,
      );
      return BackgroundCheckSettings(
        enabled: enabled,
        intervalMinutes: interval,
        notificationListenerEnabled: p.getBool(_bgListenerPref) ?? false,
        newAssignmentReminderEnabled: p.getBool(_bgNewAssignmentPref) ?? true,
        migratedFromLegacy: !migrated,
      );
    }

    return BackgroundCheckSettings(
      enabled: p.getBool(_bgEnabledPref) ?? true,
      intervalMinutes: _readInterval(p.get(_bgIntervalPref)),
      notificationListenerEnabled: p.getBool(_bgListenerPref) ?? false,
      newAssignmentReminderEnabled: p.getBool(_bgNewAssignmentPref) ?? true,
      migratedFromLegacy: false,
    );
  }

  static Future<void> saveBackgroundCheckUnlocked(
    BackgroundCheckSettings settings, {
    SharedPreferences? prefs,
  }) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final interval = DaytimeCheckPolicy.normalizeIntervalMinutes(
      settings.intervalMinutes,
    );
    await _writeVerifiedBackgroundPref(p, _bgEnabledPref, settings.enabled);
    await _writeVerifiedBackgroundPref(p, _bgIntervalPref, interval);
    await _writeVerifiedBackgroundPref(
      p,
      _bgListenerPref,
      settings.notificationListenerEnabled,
    );
    await _writeVerifiedBackgroundPref(
      p,
      _bgNewAssignmentPref,
      settings.newAssignmentReminderEnabled,
    );
    await _writeVerifiedBackgroundPref(p, _bgLegacyMigrationPref, true);
    await _writeVerifiedBackgroundPref(
      p,
      _bgLegacyIntervalPref,
      settings.enabled ? interval : 0,
    );
  }

  static int _readInterval(Object? raw) =>
      DaytimeCheckPolicy.normalizeIntervalMinutes(
        raw is int ? raw : DaytimeCheckPolicy.defaultIntervalMinutes,
      );

  static Future<void> _writeVerifiedBackgroundPref(
    SharedPreferences prefs,
    String prefName,
    Object value,
  ) async {
    bool saved;
    try {
      saved = switch (value) {
        bool item => await prefs.setBool(prefName, item),
        int item => await prefs.setInt(prefName, item),
        _ => throw ArgumentError.value(value, 'value'),
      };
    } on Object {
      saved = false;
    }
    if (saved) return;
    await prefs.reload();
    final durable = prefs.get(prefName);
    if (durable != value) {
      throw StateError('后台检查设置未能保存，请重试');
    }
  }
}
