import 'package:journal_core/journal_core.dart';

/// Narrow class-B contract for reminder-setting writes, reminder offset rules,
/// and background-check settings (planned to merge into
/// `ReminderSettingsRepository` in P2 part 2).
///
/// Invariants:
/// 1. Notification channel stability (master plan #4): channel selection and
///    v3 auto-migration marker writes execute in original order within one
///    scoped write lock without recreating registered OS channels.
/// 2. Post-logout ownerless cleanup (ruling P2-6): [clearOffsets] may run
///    after `AccountSessionRepository.clear()` has deleted the account owner,
///    guarded solely by the logout generation [canCommit].
/// 3. Conditional migration reload (ruling P2-6): [loadAndMigrateBackgroundCheck]
///    preserves existing listener and new-assignment toggles and skips inner
///    reload when already inside an outer repository lease.
abstract interface class ReminderSettingsDirectWritesRepository {
  Future<void> saveAllowUrgentNightBreakthrough(
    bool enabled,
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<void> saveDeadlineChannelSelection(
    String channelId,
    String account, {
    bool markV3AutoMigrated = false,
    Future<bool> Function()? canCommit,
  });

  Future<bool> loadDeadlineChannelV3AutoMigrated(String account);

  Future<void> markDeadlineChannelV3AutoMigrated(
    String account, {
    Future<bool> Function()? canCommit,
  });

  Future<List<int>> loadOffsetsMinutes();

  Future<List<int>> saveOffsetsMinutes(
    List<int> offsetsMinutes, {
    String? account,
    Future<bool> Function()? canCommit,
  });

  Future<void> clearOffsets({Future<bool> Function()? canCommit});

  Future<BackgroundCheckSettings> loadAndMigrateBackgroundCheck({
    String? account,
    Future<bool> Function()? canCommit,
    bool reloadIfUnlocked = true,
  });

  Future<void> saveBackgroundCheck(
    BackgroundCheckSettings settings, {
    String? account,
    Future<bool> Function()? canCommit,
  });
}
