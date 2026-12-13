import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart' show StorageKeyRegistry;
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import '../support/core_test_fakes.dart' as core;
import '../support/test_assembler.dart';

class Notifications extends LocalNotificationService {
  bool fail = true;
  int cleared = 0;
  final policies = <bool>[];
  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async => true;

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
        sessionStore: FakeSecureSessionStore(),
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
        sessionStore: FakeSecureSessionStore(),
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
        sessionStore: FakeSecureSessionStore(),
        notificationService: firstNotifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(firstStore.dispose);
      await firstStore.restoreSession();
      expect(firstNotifications.cleared, 1);

      // Second cold start with verified hidden state must not wipe schedules again.
      final secondNotifications = Notifications()..fail = false;
      final secondStore = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
        notificationService: secondNotifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(secondStore.dispose);
      await secondStore.restoreSession();
      expect(secondNotifications.cleared, 0);

      // Headless background worker must not set or repeat startup privacy cleanup.
      final headlessNotifications = Notifications()..fail = false;
      final headlessStore = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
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
    'foreground assembly waits for campus cleanup and skips it on two later boots',
    () async {
      TestStorageSeeder.empty();
      final prefs = await SharedPreferences.getInstance();
      final gateway = FakeBackgroundReminderGateway();
      final campusStarted = Completer<void>();
      final campusCompleted = Completer<void>();
      final cleaned = <(int, int)>[];
      for (var boot = 0; boot < 3; boot++) {
        final notifications = Notifications()..fail = false;
        var campusCleanups = 0;
        final store = createLocalJournalControllers(
          sessionStore: core.Session(),
          chaoxingClient: core.Client(),
          notificationService: notifications,
          cancelCampusDetails: () async {
            campusCleanups++;
            if (!campusStarted.isCompleted) campusStarted.complete();
            await campusCompleted.future;
          },
          widgetSnapshotService: FakeWidgetSnapshotService(),
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
        );
        try {
          final restoring = store.restoreSession();
          if (boot == 0) {
            try {
              await campusStarted.future;
              expect(store.reminders.notificationPrivacyPending, isTrue);
              expect(
                prefs.getBool(
                  StorageKeyRegistry.notificationPrivacyVerifiedHiddenV1,
                ),
                isNull,
              );
              expect(notifications.cleared, 0);
              expect(gateway.cancelledAccounts, isEmpty);
            } finally {
              campusCompleted.complete();
            }
          }
          await restoring;
          expect(store.reminders.notificationDetails, isFalse);
          expect(store.reminders.notificationPrivacyPending, isFalse);
          expect(gateway.cancelledAccounts, [store.session.accountHash]);
          expect(
            store.notebook.saveFeedback(
              true,
              successMessage: '保存成功',
              failureMessage: '保存失败',
            ),
            '保存成功',
          );
          cleaned.add((campusCleanups, notifications.cleared));
        } finally {
          store.dispose();
        }
      }
      expect(cleaned, [(1, 1), (0, 0), (0, 0)]);
      expect(prefs.containsKey('notification_details_v1'), isFalse);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isTrue);
      expect(
        prefs.containsKey('notification_privacy_cleanup_pending_v1'),
        isFalse,
      );
    },
  );
  test(
    'entry points wire campus cleanup according to scheduling ownership',
    () {
      final source = File('lib/main.dart').readAsStringSync();
      final controllerCalls = RegExp(
        r'createLocalJournalControllers\s*\(([\s\S]*?)\n\s*\);',
      ).allMatches(source).map((match) => match.group(1)!).toList();
      final foreground = controllerCalls.singleWhere(
        (call) => call.contains('sessionStore: sessionStore'),
      );
      final background = controllerCalls.singleWhere(
        (call) => call.contains('nativeLeaseOwner: payload.leaseOwner'),
      );
      expect(
        foreground,
        contains(
          'cancelCampusDetails: notificationService.cancelCampusDetails',
        ),
      );
      expect(background, contains('manageBackgroundSchedule: false'));
    },
  );

  for (final hasThrowingCallback in [false, true]) {
    test(
      'foreground cleanup stays pending with ${hasThrowingCallback ? 'a failed' : 'no'} campus callback',
      () async {
        TestStorageSeeder.autoSyncDisabled();
        final prefs = await SharedPreferences.getInstance();
        final notifications = Notifications()..fail = false;
        final gateway = FakeBackgroundReminderGateway();
        final store = createLocalJournalControllers(
          sessionStore: core.Session(),
          chaoxingClient: core.Client(),
          notificationService: notifications,
          widgetSnapshotService: FakeWidgetSnapshotService(),
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          cancelCampusDetails: hasThrowingCallback
              ? () async => throw StateError('synthetic campus failure')
              : null,
        );
        try {
          await store.restoreSession();
          final saved = await store.notebook.savePersonal(
            (workspace) => workspace.withSummary(true, 20, 0),
            store.session.accountEpoch,
          );
          expect(saved, isTrue);
          expect(store.notebook.personal.summaryEnabled, isTrue);
          expect(store.reminders.notificationPrivacyPending, isTrue);
          expect(
            prefs.getBool(
              StorageKeyRegistry.notificationPrivacyCleanupPendingV1,
            ),
            isTrue,
          );
          expect(
            prefs.getBool(
              StorageKeyRegistry.notificationPrivacyVerifiedHiddenV1,
            ),
            isNull,
          );
          expect(gateway.cancelledAccounts, isEmpty);
          expect(gateway.appliedPlans, isEmpty);
          expect(notifications.cleared, 0);
          expect(notifications.policies, isEmpty);
          expect(
            store.notebook.saveFeedback(
              saved,
              successMessage: '保存成功',
              failureMessage: '保存失败',
            ),
            contains(
              hasThrowingCallback ? 'synthetic campus failure' : '校园通知清理能力未确认',
            ),
          );
        } finally {
          store.dispose();
        }

        final workingNotifications = core.Notifications();
        final restored = core.makeControllers(
          core.Session(),
          notifications: workingNotifications,
        );
        addTearDown(restored.dispose);
        await restored.restoreSession();
        expect(workingNotifications.campusCleanupCalls, 1);
        expect(restored.reminders.notificationPrivacyPending, isFalse);
        expect(
          prefs.getBool(StorageKeyRegistry.notificationPrivacyCleanupPendingV1),
          isNull,
        );
        expect(
          prefs.getBool(StorageKeyRegistry.notificationPrivacyVerifiedHiddenV1),
          isTrue,
        );
        final saved = await restored.notebook.savePersonal(
          (workspace) => workspace.withSummary(true, 21, 0),
          restored.session.accountEpoch,
        );
        expect(saved, isTrue);
        expect(
          restored.notebook.saveFeedback(
            saved,
            successMessage: '保存成功',
            failureMessage: '保存失败',
          ),
          '保存成功',
        );
      },
    );
  }

  test(
    'device cleanup without campus cleanup cannot verify hidden privacy',
    () async {
      TestStorageSeeder.seedRaw({'notification_details_v1': false});
      final notifications = Notifications()..fail = false;
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
        notificationService: notifications,
        cancelCampusDetails: () => throw StateError('must not clean campus'),
      );
      addTearDown(store.dispose);
      await store.reminderController.cancelPrivateNotifications();
      final prefs = await SharedPreferences.getInstance();
      expect(notifications.cleared, 1);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
    },
  );
  test(
    'headless restore leaves unfinished full cleanup to the next foreground',
    () async {
      TestStorageSeeder.seedRaw({
        'notification_details_v1': false,
        'notification_privacy_cleanup_pending_v1': true,
      });
      final background = Notifications()..fail = false;
      final headless = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
        notificationService: background,
        manageBackgroundSchedule: false,
      );
      addTearDown(headless.dispose);
      await headless.restoreSession();
      final prefs = await SharedPreferences.getInstance();
      expect(background.cleared, 0);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
    },
  );
  test(
    'foreground cleanup rechecks when another writer enables details',
    () async {
      TestStorageSeeder.seedRaw({'notification_details_v1': false});
      final campusStarted = Completer<void>();
      final finishCampus = Completer<void>();
      final notifications = Notifications()..fail = false;
      final store = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(),
        notificationService: notifications,
        cancelCampusDetails: () async {
          campusStarted.complete();
          await finishCampus.future;
        },
      );
      addTearDown(store.dispose);
      final restoring = store.restoreSession();
      await campusStarted.future;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('notification_details_v1', true);
      finishCampus.complete();
      await restoring;
      expect(prefs.getBool('notification_details_v1'), isTrue);
      expect(prefs.getBool('notification_privacy_verified_hidden_v1'), isNull);
      expect(notifications.showDetails, isTrue);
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
