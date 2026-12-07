import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_assembler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TestStorageSeeder', () {
    test(
      'empty seeds zero preference keys without injecting hidden defaults',
      () async {
        TestStorageSeeder.empty();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), isEmpty);
        expect(
          prefs.getInt(TestStorageSeeder.autoSyncIntervalMinutesPref),
          isNull,
        );
      },
    );

    test(
      'autoSyncDisabled sets only auto_sync_interval_minutes=0 plus explicit extras',
      () async {
        TestStorageSeeder.autoSyncDisabled();
        var prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), {
          TestStorageSeeder.autoSyncIntervalMinutesPref,
        });
        expect(prefs.getInt(TestStorageSeeder.autoSyncIntervalMinutesPref), 0);

        TestStorageSeeder.autoSyncDisabled(const {
          'notification_details_v1': true,
        });
        prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), {
          TestStorageSeeder.autoSyncIntervalMinutesPref,
          TestStorageSeeder.notificationDetailsPref,
        });
        expect(
          prefs.getBool(TestStorageSeeder.notificationDetailsPref),
          isTrue,
        );
      },
    );

    test('seed writes only explicitly provided semantic fields', () async {
      TestStorageSeeder.seed(
        autoSyncIntervalMinutes: 60,
        showNotificationDetails: true,
        unfollowedCourses: const ['c1:k1'],
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {
        TestStorageSeeder.autoSyncIntervalMinutesPref,
        TestStorageSeeder.notificationDetailsPref,
        TestStorageSeeder.unfollowedCoursesPref,
      });
      expect(prefs.getInt(TestStorageSeeder.autoSyncIntervalMinutesPref), 60);
      expect(prefs.getBool(TestStorageSeeder.notificationDetailsPref), isTrue);
      expect(prefs.getStringList(TestStorageSeeder.unfollowedCoursesPref), [
        'c1:k1',
      ]);
    });

    test(
      'seedSecureStorage populates in-memory FlutterSecureStorage',
      () async {
        TestStorageSeeder.seedSecureStorage(const {'chaoxingAccount': 'synth'});
        const storage = FlutterSecureStorage();
        expect(await storage.read(key: 'chaoxingAccount'), 'synth');
      },
    );
  });

  group('JournalTestHarness', () {
    test('wires configurable fakes into AssignmentStore cleanly', () async {
      final harness = JournalTestHarness(
        sessionStore: FakeSecureSessionStore(account: 'synth', password: 'pw'),
        seedAutoSyncDisabled: true,
      );
      final store = harness.buildStore(manageBackgroundSchedule: false);
      expect(store.sessionStore, same(harness.sessionStore));
      expect(store.notificationService, same(harness.notificationService));
      expect(store.widgetSnapshotService, same(harness.widgetSnapshotService));
      expect(store.chaoxingClient, same(harness.chaoxingClient));
      expect(
        store.backgroundReminderGateway,
        same(harness.backgroundReminderGateway),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(TestStorageSeeder.autoSyncIntervalMinutesPref), 0);
    });
  });
}
