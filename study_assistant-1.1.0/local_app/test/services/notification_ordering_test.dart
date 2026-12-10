import 'dart:async';
import 'dart:convert';
// Flutter's notification plugin uses this zone clock to validate schedules.
// ignore: depend_on_referenced_packages
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import '../support/core_test_fakes.dart' as f;
import '../support/reminder_health_fixtures.dart' as h;

import 'package:study_assistant_mobile/src/platform/generated/interaction_and_migration.g.dart';
import '../support/pigeon_test_helper.dart';
import '../support/test_assembler.dart';

// Keep the real show/cleanup queue and Store identity transitions. Unrelated
// schedule creation is covered by reminder_health_test, not this race fixture.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<Map<String, Object?>> active, pending;
  late List<String> events;
  late Set<int> nativeActiveIds, deliveredLegacyIds;
  late bool migrationCompleted;
  late List<Map<Object?, Object?>> migrationCalls;
  Completer<void>? showing, release;
  late bool failShow, failCancel, failActive;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    TestStorageSeeder.autoSyncDisabled();
    active = [];
    pending = [];
    events = [];
    nativeActiveIds = {};
    deliveredLegacyIds = {};
    migrationCompleted = true;
    migrationCalls = [];
    showing = release = null;
    failShow = failCancel = failActive = false;
    PigeonMockRegistry.mockLegacyAssignmentMigration((method, args) {
      if (method == 'isMigrationComplete') return migrationCompleted;
      if (method != 'retireLegacyAssignments') return null;
      final ownedList = (args[0]! as List<Object?>).cast<int>();
      final excludeList = (args[1]! as List<Object?>).cast<int>();
      migrationCalls.add({'ownedIds': ownedList, 'excludeIds': excludeList});
      final owned = ownedList.toSet();
      final exclude = excludeList.toSet();
      final retire = <int>{
        ...owned.where((id) => !nativeActiveIds.contains(id)),
        ...deliveredLegacyIds,
      }..removeAll(exclude);
      final preserved = <int>[];
      for (final id in active.map((item) => item['id'] as int).toList()) {
        if (retire.contains(id) && !nativeActiveIds.contains(id)) {
          active.removeWhere((item) => item['id'] == id);
        } else if (!exclude.contains(id)) {
          preserved.add(id);
        }
      }
      pending.removeWhere((item) => retire.contains(item['id'] as int));
      return LegacyMigrationOutcomeDto(
        completed: migrationCompleted,
        retiredIds: retire.toList(),
        preservedUnknownIds: migrationCompleted
            ? <int>[]
            : preserved.take(1).toList(),
        cacheChanged: retire.isNotEmpty,
        warning: migrationCompleted ? null : 'synthetic migration pending',
      );
    });
    PigeonMockRegistry.mockPermissions(
      (method, _) => method == 'getAndroidSdkInt' ? 35 : true,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getNotificationAppLaunchDetails':
              return {'notificationLaunchedApp': false};
            case 'areNotificationsEnabled':
            case 'canScheduleExactNotifications':
              return true;
            case 'getNotificationChannels':
              return [
                for (final id in [
                  'assignment_deadlines_v3',
                  'daily_summary_v3',
                  'personal_schedule_v3',
                ])
                  h.channelRow(id, id, 4),
              ];
            case 'pendingNotificationRequests':
              return pending.toList();
            case 'getActiveNotifications':
              if (failActive) {
                throw PlatformException(code: 'synthetic-active-failure');
              }
              return active.toList();
            case 'zonedSchedule':
              final args = call.arguments as Map;
              pending.add({
                'id': args['id'],
                'title': args['title'],
                'body': args['body'],
                'payload': args['payload'],
              });
              return true;
            case 'show':
              events.add('show-start');
              showing?.complete();
              if (release != null) {
                await release!.future;
              }
              if (failShow) {
                throw PlatformException(code: 'synthetic-show-failure');
              }
              final args = call.arguments as Map;
              active.removeWhere((n) => n['id'] == args['id']);
              // v18 Android getActiveNotifications returns channelId/tag, NOT
              // payload. Keep this seam faithful to the shipped native plugin.
              active.add({
                'id': args['id'],
                'channelId': 'assignment_deadlines_v3',
                'tag': null,
              });
              events.add('show-done');
              return true;
            case 'cancel':
              if (failCancel) {
                throw PlatformException(code: 'synthetic-cancel-failure');
              }
              final id = (call.arguments as Map)['id'];
              active.removeWhere((n) => n['id'] == id);
              pending.removeWhere((n) => n['id'] == id);
              events.add('cancel');
              return true;
            default:
              return true;
          }
        });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    PigeonMockRegistry.mockLegacyAssignmentMigration(null);
    PigeonMockRegistry.mockPermissions(null);
  });
  for (final switching in [false, true]) {
    test(
      'in-flight platform show is retired before ${switching ? 'switch' : 'logout'} completes',
      () async {
        final service = FakeNotificationService(
          stubCancelPrivateSchedules: false,
          stubCancelCampusDetails: false,
          stubRemoveLegacyAssignmentSchedules: false,
        );
        final store = JournalTestHarness.createControllers(
          sessionStore: f.Session(),
          notificationService: service,
          widgetSnapshotService: f.WidgetService(),
          chaoxingClient: f.Client(),
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        pending.add({
          'id': 730123,
          'title': 'synthetic',
          'body': '',
          'payload': 'a:synthetic',
        });
        showing = Completer<void>();
        release = Completer<void>();
        final oldRequest = service.showTestNotification();
        await showing!.future.timeout(const Duration(seconds: 3));
        var ended = false;
        final transition =
            (switching
                    ? store.session.loginChaoxing(
                        account: 'B',
                        password: 'dummy',
                        agreementAccepted: true,
                      )
                    : store.session.logout())
                .then((_) {
                  ended = true;
                  events.add('identity-done');
                });
        await Future<void>.delayed(Duration.zero);
        expect(ended, false);
        release!.complete();
        expect(await oldRequest, true);
        await transition;
        expect(active, isEmpty);
        expect(pending, isEmpty);
        expect(
          events.indexOf('show-done'),
          lessThan(events.indexOf('identity-done')),
        );
        expect(store.session.account, switching ? 'B' : null);
        if (switching) {
          showing = release = null;
          expect(await service.showTestNotification(), true);
          expect(active.single['id'], 1900000008);
          await service.cancelPrivateSchedules();
        }
      },
    );
  }
  test(
    'show failure reports false without poisoning later show or cleanup',
    () async {
      final service = FakeNotificationService(
        stubCancelPrivateSchedules: false,
        stubCancelCampusDetails: false,
        stubRemoveLegacyAssignmentSchedules: false,
      );
      failShow = true;
      expect(await service.showTestNotification(), false);
      expect(active, isEmpty);
      failShow = false;
      expect(await service.showTestNotification(), true);
      await service.cancelPrivateSchedules();
      expect(active, isEmpty);
    },
  );
  test(
    'deleting a delivered manual reminder uses native channel ownership without payload',
    () async {
      final fixedNow = DateTime(2026, 11, 20, 12, 0);
      final service = LocalNotificationService(clock: () => fixedNow);
      await withClock(Clock.fixed(fixedNow), () async {
        await service.rescheduleManual([
          ManualEntry(
            id: 'qa-manual',
            title: 'QA',
            kind: 'exam',
            at: fixedNow.add(const Duration(hours: 1)),
            remind: true,
          ),
        ]);
        final id = pending.single['id'];
        pending.clear();
        active.add({
          'id': id,
          'channelId': 'personal_schedule_v3',
          'tag': null,
        });
        await service.rescheduleManual([]);
        expect(active, isEmpty);
        expect(pending, isEmpty);
        expect(await service.hasPendingScheduleRecovery(), false);
      });
    },
  );
  test(
    'active query failure still cancels provable pending manual reminders',
    () async {
      final fixedNow = DateTime(2026, 11, 20, 12, 0);
      final service = LocalNotificationService(clock: () => fixedNow);
      ManualEntry entry(String id) => ManualEntry(
        id: id,
        title: id,
        kind: 'todo',
        at: fixedNow.add(const Duration(hours: 1)),
        remind: true,
      );
      await withClock(Clock.fixed(fixedNow), () async {
        await service.rescheduleManual([entry('qa-delete'), entry('qa-keep')]);
        final deleteId =
            pending.firstWhere((item) => item['payload'] == 'p:qa-delete')['id']
                as int;

        failActive = true;
        await service.rescheduleManual([entry('qa-keep')]);

        expect(pending.any((item) => item['id'] == deleteId), false);
        expect(
          pending.where((item) => item['payload'] == 'p:qa-keep').length,
          1,
        );
        expect(service.lastWarning, contains('完整性未确认'));
        failActive = false;
        expect(await service.hasPendingScheduleRecovery(), false);
      });
    },
  );
  test(
    'active query failure keeps journal for delivered manual reminder without payload',
    () async {
      final fixedNow = DateTime(2026, 11, 20, 12, 0);
      final service = LocalNotificationService(clock: () => fixedNow);
      ManualEntry entry(String id) => ManualEntry(
        id: id,
        title: id,
        kind: 'todo',
        at: fixedNow.add(const Duration(hours: 1)),
        remind: true,
      );
      await withClock(Clock.fixed(fixedNow), () async {
        await service.rescheduleManual([
          entry('qa-delete'),
          entry('qa-delivered'),
        ]);
        final deleteId =
            pending.firstWhere((item) => item['payload'] == 'p:qa-delete')['id']
                as int;
        final deliveredId =
            pending.firstWhere(
                  (item) => item['payload'] == 'p:qa-delivered',
                )['id']
                as int;
        pending.removeWhere((item) => item['id'] == deliveredId);
        active.add({
          'id': deliveredId,
          'channelId': 'personal_schedule_v3',
          'tag': null,
        });
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'notification_schedule_v2_journal_manual',
          jsonEncode({
            'version': 2,
            'category': 'manual',
            'phase': 'committed',
            'oldIds': [deleteId, deliveredId],
            'newIds': <int>[],
          }),
        );

        failActive = true;
        await expectLater(service.rescheduleManual([]), throwsStateError);

        expect(pending.any((item) => item['id'] == deleteId), false);
        expect(active.single['id'], deliveredId);
        expect(await service.hasPendingScheduleRecovery(), true);
        expect(service.lastWarning, contains('1 条旧提醒仍待核对'));
        final journal =
            jsonDecode(
                  prefs.getString('notification_schedule_v2_journal_manual')!,
                )
                as Map;
        expect(journal['oldIds'], [deliveredId]);
      });
    },
  );
  test('active query failure does not cancel an invalid p payload', () async {
    final now = DateTime(2026, 11, 20, 12, 0);
    final service = LocalNotificationService(clock: () => now);
    await withClock(Clock.fixed(now), () async {
      await service.rescheduleManual([
        ManualEntry(
          id: 'qa-invalid',
          title: 'QA',
          kind: 'todo',
          at: now.add(const Duration(hours: 1)),
          remind: true,
        ),
      ]);
      final id = pending.single['id'] as int;
      pending.single['payload'] = 'p:';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'notification_schedule_v2_journal_manual',
        jsonEncode({
          'version': 2,
          'category': 'manual',
          'phase': 'committed',
          'oldIds': [id],
          'newIds': <int>[],
        }),
      );

      failActive = true;
      await expectLater(service.rescheduleManual([]), throwsStateError);

      expect(pending.single['id'], id);
      expect(await service.hasPendingScheduleRecovery(), true);
      expect(service.lastWarning, contains('1 条旧提醒仍待核对'));
    });
  });
  for (final category in ['assignments', 'summary']) {
    test(
      'retiring delivered $category uses native channel ownership',
      () async {
        final fixedNow = DateTime(2026, 11, 20, 12, 0);
        final service = LocalNotificationService(clock: () => fixedNow);
        await withClock(Clock.fixed(fixedNow), () async {
          if (category == 'assignments') {
            await service.rescheduleAssignments(
              [
                f
                    .sample('shared')
                    .copyWith(
                      deadlineAt: fixedNow.add(const Duration(days: 2)),
                    ),
              ],
              offsetsMinutes: [30],
            );
          } else {
            await service.rescheduleSummary(
              [f.sample('shared')],
              PersonalWorkspace(summaryEnabled: true),
              fixedNow,
            );
          }
          expect(pending, isNotEmpty);
          final first = pending.removeAt(0);
          active.add({
            'id': first['id'],
            'channelId': category == 'assignments'
                ? 'assignment_deadlines'
                : 'daily_summary',
            'tag': null,
          });
          if (category == 'assignments') {
            await service.rescheduleAssignments([], offsetsMinutes: [30]);
          } else {
            await service.rescheduleSummary([], PersonalWorkspace(), fixedNow);
          }
          expect(active, isEmpty);
          expect(pending, isEmpty);
          expect(await service.hasPendingScheduleRecovery(), false);
        });
      },
    );
  }
  for (final evidence in [
    {'channelId': 'assignment_deadlines', 'tag': null},
    {'channelId': 'unknown-channel', 'tag': null},
    {'channelId': 'personal_schedule_v3', 'tag': 'foreign-tag'},
    {
      'channelId': 'assignment_deadlines',
      'tag': null,
      'payload': 'p:qa-manual',
    },
  ]) {
    test(
      'v2 manual recovery rejects conflicting native evidence $evidence',
      () async {
        final now = DateTime(2026, 11, 20, 12, 0);
        final service = LocalNotificationService(clock: () => now);
        await withClock(Clock.fixed(now), () async {
          await service.rescheduleManual([
            ManualEntry(
              id: 'qa-manual',
              title: 'QA',
              kind: 'exam',
              at: now.add(const Duration(hours: 1)),
              remind: true,
            ),
          ]);
          final id = pending.single['id'];
          pending.clear();
          active.add({'id': id, ...evidence});
          await expectLater(
            service.rescheduleManual([]),
            throwsFormatException,
          );
          expect(active.single['id'], id);
          expect(await service.hasPendingScheduleRecovery(), true);
        });
      },
    );
  }
  test(
    'native delivered channels are cleaned while unrelated or tagged notices remain',
    () async {
      final service = FakeNotificationService(
        stubCancelPrivateSchedules: false,
        stubCancelCampusDetails: false,
        stubRemoveLegacyAssignmentSchedules: false,
      );
      active.addAll([
        for (var i = 0; i < 3; i++)
          {
            'id': 700 + i,
            'channelId': [
              'assignment_deadlines_v3',
              'daily_summary_v3',
              'personal_schedule_v3',
            ][i],
            'tag': null,
          },
        {'id': 800, 'channelId': 'unrelated', 'tag': null},
        {
          'id': 801,
          'channelId': 'assignment_deadlines',
          'tag': 'unrelated-tag',
        },
      ]);
      await service.cancelPrivateSchedules();
      expect(active.map((n) => n['id']), [800, 801]);
    },
  );
  test(
    'cancel failure is visible and retry clears both pending and delivered',
    () async {
      final service = FakeNotificationService(
        stubCancelPrivateSchedules: false,
        stubCancelCampusDetails: false,
        stubRemoveLegacyAssignmentSchedules: false,
      );
      expect(await service.showTestNotification(), true);
      pending.add({
        'id': 730124,
        'title': 'synthetic',
        'body': '',
        'payload': 'a:synthetic',
      });
      failCancel = true;
      await expectLater(service.cancelPrivateSchedules(), throwsStateError);
      expect(service.lastWarning, contains('清理未完成'));
      expect(active, isNotEmpty);
      expect(pending, isNotEmpty);
      failCancel = false;
      await service.cancelPrivateSchedules();
      expect(active, isEmpty);
      expect(pending, isEmpty);
      expect(service.lastWarning, isNull);
    },
  );
  test(
    'legacy assignment cleanup keeps untagged native deadline notifications',
    () async {
      final service = FakeNotificationService(
        stubCancelPrivateSchedules: false,
        stubCancelCampusDetails: false,
        stubRemoveLegacyAssignmentSchedules: false,
      );
      pending.add({
        'id': 730123,
        'title': 'legacy',
        'body': '',
        'payload': 'a:synthetic',
      });
      active.add({
        'id': 1100000123,
        'channelId': 'assignment_deadlines',
        'tag': null,
      });
      nativeActiveIds.add(1100000123);
      await service.removeLegacyAssignmentSchedules();
      expect(pending.any((n) => n['id'] == 730123), isFalse);
      expect(active.map((n) => n['id']), [1100000123]);
      expect((migrationCalls.single['ownedIds'] as List), contains(730123));
    },
  );
  test(
    'delivered legacy notification without pending or manifest is retired',
    () async {
      final service = FakeNotificationService(
        stubCancelPrivateSchedules: false,
        stubCancelCampusDetails: false,
        stubRemoveLegacyAssignmentSchedules: false,
      );
      active.addAll([
        {'id': 730500, 'channelId': 'assignment_deadlines', 'tag': null},
        {'id': 1100000125, 'channelId': 'assignment_deadlines', 'tag': null},
      ]);
      nativeActiveIds.add(1100000125);
      deliveredLegacyIds.add(730500);
      await service.removeLegacyAssignmentSchedules();
      expect(active.map((n) => n['id']), [1100000125]);
      expect(
        (migrationCalls.single['ownedIds'] as List),
        isNot(contains(730500)),
      );
    },
  );
  test('incomplete native migration is reported and keeps manifests', () async {
    final service = FakeNotificationService(
      stubCancelPrivateSchedules: false,
      stubCancelCampusDetails: false,
      stubRemoveLegacyAssignmentSchedules: false,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('notification_schedule_v2_active_assignments', [
      '730501',
    ]);
    active.add({
      'id': 730501,
      'channelId': 'assignment_deadlines',
      'tag': null,
    });
    deliveredLegacyIds.add(730501);
    migrationCompleted = false;
    await expectLater(
      service.removeLegacyAssignmentSchedules(),
      throwsStateError,
    );
    expect(prefs.getStringList('notification_schedule_v2_active_assignments'), [
      '730501',
    ]);
  });
}
