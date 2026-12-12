import 'package:journal_core/journal_core.dart';

/// Device-global notification privacy fence state.
typedef NotificationPrivacyFenceState = ({
  bool showDetails,
  bool verifiedHidden,
  bool privacyCleanupPending,
  Set<String> pendingNativeCleanupAccounts,
});

/// Device-global launch version state used by post-upgrade quick refresh.
///
/// Per Astra B5 / ruling P2-6, absence of a stored version marker must also
/// expose whether a persisted sync report already exists so first-launch vs
/// upgrade-from-older-build semantics remain identical.
typedef LaunchVersionState = ({int? versionCode, bool hasPersistedSyncReport});

/// Result comparing newly persisted display preferences against the previous
/// durable value inside the serialized display-write queue.
typedef DisplayPreferencesSaveResult = ({bool rangeChanged, bool themeChanged});

/// Device-global preferences, update-ignore state, and notification privacy /
/// history-purge fences (independent class-B domain interface).
///
/// Invariants:
/// 1. Device scope: keys persist across account switches and are excluded from
///    account archives.
/// 2. Privacy & cleanup barrier ordering (master plan #4, #8): clearing
///    visible/native notifications precedes marking [verifiedHidden] or
///    clearing [privacyCleanupPending], and write failures verify via reload.
abstract interface class DeviceSettingsAndFenceRepository {
  Future<DisplayPreferences> loadDisplayPreferences();

  Future<DisplayPreferencesSaveResult> saveDisplayPreferences(
    DisplayPreferences preferences,
  );

  Future<LaunchVersionState> loadLaunchVersionState();

  Future<void> saveLastLaunchedVersionCode(int versionCode);

  Future<NotificationPrivacyFenceState> loadPrivacyState({bool reload = false});

  Future<void> saveNotificationDetailsSetting({
    required bool showDetails,
    required bool verifiedHidden,
    String? account,
    Future<bool> Function()? canCommit,
  });

  Future<void> markPrivacyVerifiedHiddenIfDetailsDisabled({
    bool Function()? isCurrent,
  });

  Future<void> setPrivacyCleanupPending(
    bool pending, {
    bool Function()? isCurrent,
  });

  Future<void> savePendingNativeCleanupAccounts(
    Set<String> accountHashes, {
    bool Function()? isCurrent,
  });

  Future<Set<String>> addPendingNativeCleanupAccount(
    String accountHash, {
    required bool Function() isCurrent,
  });

  Future<bool> markLegacyScheduleCleanupDone();

  Future<({String? requestId, int? generation})> loadHistoryPurgeIntent();

  Future<void> saveHistoryPurgeIntent({
    required String requestId,
    required int generation,
  });

  Future<void> clearHistoryPurgeIntent();

  Future<String?> loadIgnoredUpdateVersion();

  Future<bool> saveIgnoredUpdateVersion(String version);
}
