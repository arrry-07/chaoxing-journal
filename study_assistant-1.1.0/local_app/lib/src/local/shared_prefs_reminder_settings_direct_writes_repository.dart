import 'package:flutter/foundation.dart' show protected;
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_assignment_repository.dart';
import 'reminder_and_background_prefs_codec.dart';

/// [SharedPreferences]-backed implementation of
/// [ReminderSettingsDirectWritesRepository] sharing the single
/// [LocalAssignmentRepository] write queue and cross-engine lease.
class SharedPrefsReminderSettingsDirectWritesRepository
    implements ReminderSettingsDirectWritesRepository {
  const SharedPrefsReminderSettingsDirectWritesRepository({
    required LocalAssignmentRepository repository,
  }) : _repository = repository;

  final LocalAssignmentRepository _repository;

  static const String _deadlineChannelV3AutoMigratedPref =
      StorageKeyRegistry.deadlineChannelV3AutoMigratedV1;

  @override
  Future<void> saveAllowUrgentNightBreakthrough(
    bool enabled,
    String? account, {
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) =>
        _repository.writeAllowUrgentNightBreakthroughInPrefs(prefs, enabled),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> saveDeadlineChannelSelection(
    String channelId,
    String? account, {
    bool markV3AutoMigrated = false,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      await _repository.writeDeadlineChannelIdInPrefs(prefs, channelId);
      if (markV3AutoMigrated) {
        await prefs.setBool(_deadlineChannelV3AutoMigratedPref, true);
      }
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<bool> loadDeadlineChannelV3AutoMigrated([String? account]) =>
      _repository.runScopedRead(
        (prefs) async =>
            prefs.getBool(_deadlineChannelV3AutoMigratedPref) ?? false,
        account: account,
      );

  @override
  Future<void> markDeadlineChannelV3AutoMigrated(
    String? account, {
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) async {
      await prefs.setBool(_deadlineChannelV3AutoMigratedPref, true);
    },
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<List<int>> loadOffsetsMinutes() => _repository.runScopedRead(
    (prefs) => ReminderAndBackgroundPrefsCodec.loadOffsetsMinutesUnlocked(
      prefs: prefs,
    ),
  );

  @override
  Future<List<int>> saveOffsetsMinutes(
    List<int> offsetsMinutes, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) => ReminderAndBackgroundPrefsCodec.saveOffsetsMinutesUnlocked(
      offsetsMinutes,
      prefs: prefs,
    ),
    account: account,
    canCommit: canCommit,
  );

  @override
  Future<void> clearOffsets({Future<bool> Function()? canCommit}) =>
      _repository.runScopedWrite(
        (prefs) =>
            ReminderAndBackgroundPrefsCodec.clearOffsetsUnlocked(prefs: prefs),
        canCommit: canCommit,
      );

  @override
  Future<BackgroundCheckSettings> loadAndMigrateBackgroundCheck({
    String? account,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    loadAndMigrateInPrefs,
    account: account,
    canCommit: canCommit,
  );

  @protected
  Future<BackgroundCheckSettings> loadAndMigrateInPrefs(
    SharedPreferences prefs,
  ) => ReminderAndBackgroundPrefsCodec.loadAndMigrateUnlocked(prefs: prefs);

  @override
  Future<void> saveBackgroundCheck(
    BackgroundCheckSettings settings, {
    String? account,
    Future<bool> Function()? canCommit,
  }) => _repository.runScopedWrite(
    (prefs) => ReminderAndBackgroundPrefsCodec.saveBackgroundCheckUnlocked(
      settings,
      prefs: prefs,
    ),
    account: account,
    canCommit: canCommit,
  );
}
