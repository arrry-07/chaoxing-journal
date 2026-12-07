import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';

import '../local/reminder_and_background_prefs_codec.dart';

export 'package:journal_core/journal_core.dart' show BackgroundCheckSettings;

class BackgroundCheckSettingsStore {
  static const legacyIntervalKey = StorageKeyRegistry.autoSyncIntervalMinutes;
  static const legacyMigrationKey =
      StorageKeyRegistry.backgroundCheckLegacyMigrationV1;

  const BackgroundCheckSettingsStore();

  Future<BackgroundCheckSettings> loadAndMigrate() =>
      ReminderAndBackgroundPrefsCodec.loadAndMigrateUnlocked();

  Future<void> save(BackgroundCheckSettings settings) =>
      ReminderAndBackgroundPrefsCodec.saveBackgroundCheckUnlocked(settings);
}
