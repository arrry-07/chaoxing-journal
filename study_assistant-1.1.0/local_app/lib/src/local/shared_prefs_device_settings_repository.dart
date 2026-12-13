import 'package:flutter/foundation.dart' show listEquals;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_assignment_repository.dart';

/// [SharedPreferences]-backed implementation of
/// [DeviceSettingsAndFenceRepository].
class SharedPrefsDeviceSettingsRepository
    implements DeviceSettingsAndFenceRepository {
  const SharedPrefsDeviceSettingsRepository({
    LocalAssignmentRepository? repository,
  }) : _repository = repository;

  final LocalAssignmentRepository? _repository;

  static const String _displayPreferencesPref =
      StorageKeyRegistry.displayPreferencesV1;
  static const String _lastLaunchedAppVersionCodePref =
      StorageKeyRegistry.lastLaunchedAppVersionCodeV1;
  static const String _syncReportPref = StorageKeyRegistry.syncReportV1;
  static const String _notificationDetailsPref =
      StorageKeyRegistry.notificationDetailsV1;
  static const String _privacyVerifiedHiddenPref =
      StorageKeyRegistry.notificationPrivacyVerifiedHiddenV1;
  static const String _privacyCleanupPendingPref =
      StorageKeyRegistry.notificationPrivacyCleanupPendingV1;
  static const String _nativeCleanupAccountsPref =
      StorageKeyRegistry.nativeAccountCleanupPendingV1;
  static const String _legacyScheduleCleanupPref =
      StorageKeyRegistry.legacyAssignmentScheduleCleanupV2;
  static const String _historyPurgeRequestPref =
      StorageKeyRegistry.reminderHistoryPurgeRequestV1;
  static const String _historyPurgeGenerationPref =
      StorageKeyRegistry.reminderHistoryPurgeGenerationV1;
  static const String _ignoredUpdateVersionPref =
      StorageKeyRegistry.updateIgnoredVersion;

  @override
  Future<DisplayPreferences> loadDisplayPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    return DisplayPreferences.decode(prefs.getString(_displayPreferencesPref));
  }

  @override
  Future<DisplayPreferencesSaveResult> saveDisplayPreferences(
    DisplayPreferences preferences,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = DisplayPreferences.decode(
      prefs.getString(_displayPreferencesPref),
    );
    if (!await prefs.setString(_displayPreferencesPref, preferences.encode())) {
      throw StateError('显示设置未能保存');
    }
    return (
      rangeChanged: previous.widgetRange != preferences.widgetRange,
      themeChanged: previous.themeMode != preferences.themeMode,
    );
  }

  @override
  Future<LaunchVersionState> loadLaunchVersionState() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      versionCode: prefs.getInt(_lastLaunchedAppVersionCodePref),
      hasPersistedSyncReport: prefs.containsKey(_syncReportPref),
    );
  }

  @override
  Future<void> saveLastLaunchedVersionCode(int versionCode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastLaunchedAppVersionCodePref, versionCode);
  }

  @override
  Future<NotificationPrivacyFenceState> loadPrivacyState({
    bool reload = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (reload) await _reloadPreferences(prefs);
    return (
      showDetails: _showNotificationDetails(prefs),
      verifiedHidden: prefs.getBool(_privacyVerifiedHiddenPref) ?? false,
      privacyCleanupPending: prefs.getBool(_privacyCleanupPendingPref) ?? false,
      pendingNativeCleanupAccounts: Set<String>.unmodifiable(
        prefs.getStringList(_nativeCleanupAccountsPref) ?? const <String>[],
      ),
    );
  }

  bool _showNotificationDetails(SharedPreferences prefs) =>
      prefs.getBool(_notificationDetailsPref) ?? false;

  Future<void> _reloadPreferences(SharedPreferences prefs) => prefs.reload();

  void _requireCurrentPrivacyWrite(bool Function()? isCurrent) {
    if (isCurrent?.call() == false) {
      throw StaleSessionWriteException('账号会话已变化，旧隐私清理已停止');
    }
  }

  @override
  Future<void> saveNotificationDetailsSetting({
    required bool showDetails,
    required bool verifiedHidden,
    String? account,
    Future<bool> Function()? canCommit,
  }) {
    final repo = _repository;
    if (repo == null) {
      throw StateError(
        'SharedPrefsDeviceSettingsRepository requires a '
        'LocalAssignmentRepository for saveNotificationDetailsSetting',
      );
    }
    return repo.runScopedWrite(
      (prefs) async {
        if (showDetails &&
            !await _writeBoolPreferenceAndVerify(
              prefs,
              _privacyVerifiedHiddenPref,
              null,
            )) {
          throw StateError('通知隐私旧核验状态未能清除');
        }
        if (canCommit != null && !await canCommit()) {
          throw StaleSessionWriteException('账号会话已变化，旧隐私清理已停止');
        }
        if (!await _writeBoolPreferenceAndVerify(
          prefs,
          _notificationDetailsPref,
          showDetails,
        )) {
          throw StateError('通知隐私设置未能保存');
        }
        if (!showDetails && verifiedHidden) {
          if (canCommit != null && !await canCommit()) {
            throw StaleSessionWriteException('账号会话已变化，旧隐私清理已停止');
          }
          await markPrivacyVerifiedHiddenIfDetailsDisabled();
        }
      },
      account: account,
      canCommit: canCommit,
    );
  }

  @override
  Future<void> markPrivacyVerifiedHiddenIfDetailsDisabled({
    bool Function()? isCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _requireCurrentPrivacyWrite(isCurrent);
    if (prefs.getStringList(_nativeCleanupAccountsPref)?.isNotEmpty ?? false) {
      throw StateError('旧账号原生提醒清理状态未确认');
    }
    if (!_showNotificationDetails(prefs) &&
        prefs.getBool(_privacyVerifiedHiddenPref) != true &&
        !await _writeBoolPreferenceAndVerify(
          prefs,
          _privacyVerifiedHiddenPref,
          true,
        )) {
      throw StateError('通知隐私核验未能保存');
    }
  }

  @override
  Future<void> setPrivacyCleanupPending(
    bool pending, {
    bool Function()? isCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _requireCurrentPrivacyWrite(isCurrent);
    if (pending) {
      if (prefs.getBool(_privacyCleanupPendingPref) != true) {
        final saved = await prefs.setBool(_privacyCleanupPendingPref, true);
        if (!saved) {
          await prefs.reload();
          if (prefs.getBool(_privacyCleanupPendingPref) != true) {
            throw StateError('通知隐私待清理状态未能保存');
          }
        }
      }
      return;
    }
    final removed = await prefs.remove(_privacyCleanupPendingPref);
    if (!removed) {
      await prefs.reload();
      if (prefs.getBool(_privacyCleanupPendingPref) == true) {
        throw StateError('通知隐私待清理状态未能清除');
      }
    }
  }

  @override
  Future<void> savePendingNativeCleanupAccounts(
    Set<String> accountHashes, {
    bool Function()? isCurrent,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    _requireCurrentPrivacyWrite(isCurrent);
    if (accountHashes.isEmpty) {
      final removed = await prefs.remove(_nativeCleanupAccountsPref);
      if (!removed) {
        await prefs.reload();
        if (prefs.getStringList(_nativeCleanupAccountsPref) != null) {
          throw StateError('旧账号原生提醒清理目标未能清除');
        }
      }
      return;
    }
    final values = accountHashes.toList()..sort();
    if (!await prefs.setStringList(_nativeCleanupAccountsPref, values)) {
      await prefs.reload();
      if (!listEquals(
        prefs.getStringList(_nativeCleanupAccountsPref),
        values,
      )) {
        throw StateError('旧账号原生提醒清理目标未能保存');
      }
    }
  }

  @override
  Future<Set<String>> addPendingNativeCleanupAccount(
    String accountHash, {
    required bool Function() isCurrent,
  }) {
    final repo = _repository;
    if (repo == null) {
      throw StateError('原生提醒待清目标缺少设备写入仓储');
    }
    return repo.runDeviceSettingsWrite((prefs) async {
      _requireCurrentPrivacyWrite(isCurrent);
      final accounts = {
        ...?prefs.getStringList(_nativeCleanupAccountsPref),
        accountHash,
      };
      await savePendingNativeCleanupAccounts(accounts, isCurrent: isCurrent);
      return accounts;
    });
  }

  @override
  Future<bool> markLegacyScheduleCleanupDone() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_legacyScheduleCleanupPref) == true) {
      return true;
    }
    return _writeBoolPreferenceAndVerify(
      prefs,
      _legacyScheduleCleanupPref,
      true,
    );
  }

  Future<bool> _writeBoolPreferenceAndVerify(
    SharedPreferences prefs,
    String key,
    bool? value,
  ) async {
    try {
      final saved = value == null
          ? await prefs.remove(key)
          : await prefs.setBool(key, value);
      if (saved) return true;
    } catch (_) {
      // Verify the durable value; the plugin can fail after updating memory.
    }
    try {
      await _reloadPreferences(prefs);
      return prefs.getBool(key) == value;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<({String? requestId, int? generation})>
  loadHistoryPurgeIntent() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      requestId: prefs.getString(_historyPurgeRequestPref),
      generation: prefs.getInt(_historyPurgeGenerationPref),
    );
  }

  @override
  Future<void> saveHistoryPurgeIntent({
    required String requestId,
    required int generation,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_historyPurgeRequestPref, requestId);
    await prefs.setInt(_historyPurgeGenerationPref, generation);
  }

  @override
  Future<void> clearHistoryPurgeIntent() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyPurgeRequestPref);
    await prefs.remove(_historyPurgeGenerationPref);
  }

  @override
  Future<String?> loadIgnoredUpdateVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_ignoredUpdateVersionPref);
  }

  @override
  Future<bool> saveIgnoredUpdateVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(_ignoredUpdateVersionPref, version);
  }
}
