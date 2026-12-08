import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class Notifications extends LocalNotificationService {
  bool fail = true;
  int cleared = 0;
  final policies = <bool>[];
  @override
  Future<void> cancelPrivateSchedules() async {
    if (fail) throw StateError('synthetic cancel failure');
    cleared++;
  }

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> a, {
    List<int>? offsetsMinutes,
  }) async {
    policies.add(showDetails);
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> a) async {}
  @override
  Future<void> rescheduleSummary(
    List<Assignment> a,
    PersonalWorkspace p,
    DateTime? d,
  ) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'failed startup cleanup never reopens detailed scheduling and can retry',
    () async {
      SharedPreferences.setMockInitialValues({
        'notification_details_v1': false,
      });
      final n = Notifications();
      final s = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: n,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(s.dispose);
      await s.restoreSession();
      expect(n.showDetails, false);
      expect(s.reminders.notificationPrivacyPending, true);
      expect(n.policies, isEmpty);
      n.fail = false;
      await s.refreshAssignments();
      expect(s.reminders.notificationPrivacyPending, false);
      expect(n.policies, [false]);
    },
  );
  test(
    'failed privacy tightening preserves the old switch and durable preference',
    () async {
      SharedPreferences.setMockInitialValues({'notification_details_v1': true});
      final n = Notifications()..showDetails = true;
      final s = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: n,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(s.dispose);
      await s.reminders.saveNotificationDetails(false);
      expect(s.reminders.notificationDetails, true);
      expect(s.reminders.error, contains('尚未关闭'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('notification_details_v1'), true);
      n.fail = false;
      await s.reminders.saveNotificationDetails(false);
      expect(s.reminders.notificationDetails, false);
      expect(prefs.getBool('notification_details_v1'), false);
      expect(n.cleared, 1);
      expect(s.reminders.error, isNull);
    },
  );

  test(
    'B1: verified hidden privacy skips redundant startup and headless cleanup until re-enabled',
    () async {
      SharedPreferences.setMockInitialValues({
        'notification_details_v1': false,
      });
      final firstNotifications = Notifications()..fail = false;
      final firstStore = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: firstNotifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(firstStore.dispose);
      await firstStore.restoreSession();
      expect(firstNotifications.cleared, 1);

      // Second cold start with verified hidden state must not wipe schedules again.
      final secondNotifications = Notifications()..fail = false;
      final secondStore = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: secondNotifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(secondStore.dispose);
      await secondStore.restoreSession();
      expect(secondNotifications.cleared, 0);

      // Headless background worker must not set or repeat startup privacy cleanup.
      final headlessNotifications = Notifications()..fail = false;
      final headlessStore = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: headlessNotifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        manageBackgroundSchedule: false,
      );
      addTearDown(headlessStore.dispose);
      await headlessStore.restoreSession();
      expect(headlessStore.reminders.notificationPrivacyPending, isFalse);

      // Turning details on and back off triggers cleanup again.
      await secondStore.reminders.saveNotificationDetails(true);
      secondNotifications.cleared = 0;
      await secondStore.reminders.saveNotificationDetails(false);
      expect(secondNotifications.cleared, 1);
    },
  );

  test(
    'restoreSession privacy stage ignores unrelated damaged legacy schedule cleanup marker',
    () async {
      TestStorageSeeder.seedRaw(const <String, Object>{
        'legacy_assignment_schedule_cleanup_v2': 'damaged',
        'notification_details_v1': true,
      });
      final notifications = Notifications()
        ..fail = false
        ..showDetails = false;
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);

      await store.restoreSession();

      expect(notifications.showDetails, isTrue);
      expect(store.reminders.notificationDetails, isTrue);
      expect(store.reminders.error, isNull);
    },
  );
}
