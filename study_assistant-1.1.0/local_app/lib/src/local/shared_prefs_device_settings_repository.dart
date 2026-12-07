import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [SharedPreferences]-backed implementation of
/// [DeviceSettingsAndFenceRepository].
class SharedPrefsDeviceSettingsRepository
    implements DeviceSettingsAndFenceRepository {
  const SharedPrefsDeviceSettingsRepository();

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
  Future<NotificationPrivacyFenceState> loadPrivacyState() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      showDetails: prefs.getBool(_notificationDetailsPref) ?? false,
      verifiedHidden: prefs.getBool(_privacyVerifiedHiddenPref) ?? false,
      privacyCleanupPending: prefs.getBool(_privacyCleanupPendingPref) ?? false,
      pendingNativeCleanupAccounts: Set<String>.unmodifiable(
        prefs.getStringList(_nativeCleanupAccountsPref) ?? const <String>[],
      ),
      legacyScheduleCleanupDone:
          prefs.getBool(_legacyScheduleCleanupPref) ?? false,
    );
  }

  @override
  Future<void> saveNotificationDetailsSetting({
    required bool showDetails,
    required bool verifiedHidden,
    String? account,
    Future<bool> Function()? canCommit,
  }) => throw UnimplementedError('Wired in P2.5c');

  @override
  Future<void> markPrivacyVerifiedHiddenIfDetailsDisabled() =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<void> setPrivacyCleanupPending(bool pending) =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<void> savePendingNativeCleanupAccounts(Set<String> accountHashes) =>
      throw UnimplementedError('Wired in P2.5c');

  @override
  Future<bool> markLegacyScheduleCleanupDone() =>
      throw UnimplementedError('Wired in P2.5c');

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
