import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/services/background_check_settings.dart';

void main() {
  const store = BackgroundCheckSettingsStore();

  test('new installs default to enabled four-hour checks', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await store.loadAndMigrate();
    expect(settings.enabled, isTrue);
    expect(settings.intervalMinutes, 240);
    expect(settings.notificationListenerEnabled, isFalse);
    expect(settings.newAssignmentReminderEnabled, isTrue);
  });

  test('legacy disabled remains disabled', () async {
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 0});
    final settings = await store.loadAndMigrate();
    expect(settings.enabled, isFalse);
    expect(settings.intervalMinutes, 240);
  });

  test('legacy and current interval values map to the supported cadence',
      () async {
    for (final entry in {60: 60, 120: 60, 240: 240, 360: 240}.entries) {
      SharedPreferences.setMockInitialValues(
          {'auto_sync_interval_minutes': entry.key});
      final settings =
          await const BackgroundCheckSettingsStore().loadAndMigrate();
      expect(settings.enabled, isTrue);
      expect(settings.intervalMinutes, entry.value);
    }
  });

  test('already migrated settings keep the off switch and use the new cadence',
      () async {
    SharedPreferences.setMockInitialValues({
      BackgroundCheckSettingsStore.legacyMigrationKey: true,
      'background_check_enabled_v1': false,
      'background_check_interval_minutes_v1': 120,
      'auto_sync_interval_minutes': 0,
      'notification_listener_enabled_v1': true,
    });
    final settings = await store.loadAndMigrate();
    expect(settings.enabled, isFalse);
    expect(settings.intervalMinutes, 60);
    expect(settings.notificationListenerEnabled, isTrue);
    await store.save(settings.copyWith(enabled: true));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('background_check_interval_minutes_v1'), 60);
  });

  test('other positive legacy intervals migrate to four hours', () async {
    for (final legacy in [1, 15, 30, 180, 1440]) {
      SharedPreferences.setMockInitialValues(
          {'auto_sync_interval_minutes': legacy});
      final settings =
          await const BackgroundCheckSettingsStore().loadAndMigrate();
      expect(settings.enabled, isTrue);
      expect(settings.intervalMinutes, 240);
    }
  });

  test('listener and new-reminder settings are independent', () async {
    SharedPreferences.setMockInitialValues({});
    final initial = await store.loadAndMigrate();
    await store.save(initial.copyWith(
      notificationListenerEnabled: true,
      newAssignmentReminderEnabled: false,
    ));

    final loaded = await store.loadAndMigrate();
    expect(loaded.enabled, isTrue);
    expect(loaded.notificationListenerEnabled, isTrue);
    expect(loaded.newAssignmentReminderEnabled, isFalse);
  });
}
