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
import 'package:study_assistant_mobile/src/platform/generated/permissions_and_links.g.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import '../support/pigeon_test_helper.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';
import 'package:timezone/data/latest.dart' as timezone_data;
import 'package:timezone/timezone.dart' as tz;

import '../support/reminder_health_fixtures.dart' as fixture;
import '../support/test_assembler.dart';

class _InvalidSchedulePlugin extends AndroidFlutterLocalNotificationsPlugin {
  final modes = <AndroidScheduleMode>[];

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    AndroidNotificationDetails? notificationDetails, {
    required AndroidScheduleMode scheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    modes.add(scheduleMode);
    if (scheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
      throw ArgumentError('synthetic invalid schedule');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android notification plugin behavior', () {
    const notifications = MethodChannel(
      'dexterous.com/flutter/local_notifications',
    );
    final calls = <MethodCall>[];
    String? failingQuery;

    setUp(() {
      calls.clear();
      failingQuery = null;
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      PigeonMockRegistry.mockPermissions((method, _) {
        if (method == 'getAndroidSdkInt') return 35;
        throw MissingPluginException(method);
      });
      messenger.setMockMethodCallHandler(notifications, (call) async {
        calls.add(call);
        if (call.method == failingQuery) {
          throw PlatformException(code: 'synthetic_query_error');
        }
        return switch (call.method) {
          'getNotificationAppLaunchDetails' => {
            'notificationLaunchedApp': false,
          },
          'getNotificationChannels' => [
            fixture.channelRow('assignment_deadlines_v3', '作业截止提醒', 4),
            fixture.channelRow('personal_schedule_v3', '待办与考试提醒', 4),
          ],
          'pendingNotificationRequests' || 'getActiveNotifications' => [],
          _ => true,
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(notifications, null);
        PigeonMockRegistry.mockPermissions(null);
        FlutterLocalNotificationsPlatform.instance =
            AndroidFlutterLocalNotificationsPlugin();
        debugDefaultTargetPlatformOverride = null;
      });
    });

    final fixedNow = DateTime(2026, 11, 20, 12);

    ManualEntry entry() => ManualEntry(
      id: 'sample',
      title: '合成提醒详情',
      kind: 'todo',
      at: fixedNow.add(const Duration(hours: 6)),
      remind: true,
    );

    test(
      'scheduled details keep private Android lock screen visibility',
      () async {
        final service = LocalNotificationService(clock: () => fixedNow)
          ..showDetails = true;
        await withClock(
          Clock.fixed(fixedNow),
          () => service.rescheduleManual([entry()]),
        );
        final args =
            calls
                    .singleWhere((call) => call.method == 'zonedSchedule')
                    .arguments
                as Map;
        expect(args['body'], contains('合成提醒详情'));
        expect(
          (args['platformSpecifics'] as Map)['visibility'],
          NotificationVisibility.private.index,
        );
      },
    );

    test(
      'campus callbacks deduplicate quiet-hours delivery and keep records private',
      () async {
        timezone_data.initializeTimeZones();
        final china = tz.getLocation('Asia/Shanghai');
        final now = DateTime.utc(2026, 12, 7, 8);
        final service = LocalNotificationService(
          clock: () => now,
          location: china,
        );
        final start = DateTime.utc(2026, 12, 8, 0);
        final events = [
          CampusEntry(
            id: 'b' * 32,
            title: '合成实验名称',
            startAt: start,
            endAt: start.add(const Duration(hours: 2)),
            eventKind: CampusEventKind.phy,
          ),
        ];
        await withClock(
          Clock.fixed(now),
          () => service.rescheduleCampus(events, clearVisible: true),
        );
        final schedule = calls
            .where((call) => call.method == 'zonedSchedule')
            .toList();
        expect(schedule, hasLength(1));
        final args = schedule.single.arguments as Map;
        expect(
          DateTime.parse(args['scheduledDateTimeISO8601'] as String),
          DateTime.utc(2026, 12, 7, 23, 30),
        );
        expect(args['payload'], 'c:phy:${'b' * 32}');
        expect(args['body'], isNot(contains('合成实验名称')));
        expect(
          (args['platformSpecifics'] as Map)['channelId'],
          'campus_schedule_v1',
        );
        expect(
          calls.any((call) => call.method == 'getActiveNotifications'),
          isTrue,
        );
      },
    );

    test('test notification explicitly uses private visibility', () async {
      final service = LocalNotificationService()..showDetails = true;
      expect(await service.showTestNotification(), isTrue);
      final args =
          calls.singleWhere((call) => call.method == 'show').arguments as Map;
      expect(
        (args['platformSpecifics'] as Map)['visibility'],
        NotificationVisibility.private.index,
      );
    });

    test(
      'campus privacy cleanup cancels pending and payload-free campus alerts',
      () async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(notifications, (call) async {
          calls.add(call);
          return switch (call.method) {
            'getNotificationAppLaunchDetails' => {
              'notificationLaunchedApp': false,
            },
            'getNotificationChannels' => [],
            'pendingNotificationRequests' => [
              {'id': 2000000001, 'payload': 'c:exam:${'a' * 32}'},
              {'id': 2000000002, 'payload': 'p:fixture'},
            ],
            'getActiveNotifications' => [
              {'id': 2000000003, 'channelId': 'campus_schedule_v1'},
              {'id': 2000000004, 'channelId': 'personal_schedule_v3'},
            ],
            _ => true,
          };
        });
        await LocalNotificationService().cancelCampusDetails();
        expect(
          calls
              .where((call) => call.method == 'cancel')
              .map((call) => (call.arguments as Map)['id']),
          unorderedEquals([2000000001, 2000000003]),
        );
      },
    );

    test('invalid schedule arguments do not retry with inexact mode', () async {
      final plugin = _InvalidSchedulePlugin();
      FlutterLocalNotificationsPlatform.instance = plugin;
      final service = LocalNotificationService(clock: () => fixedNow);
      await withClock(
        Clock.fixed(fixedNow),
        () => expectLater(
          service.rescheduleManual([entry()]),
          throwsArgumentError,
        ),
      );
      expect(plugin.modes, [AndroidScheduleMode.exactAllowWhileIdle]);
    });

    test(
      'partial health channel failure is disclosed by reminder explanation',
      () async {
        failingQuery = 'getNotificationChannels';
        final service = LocalNotificationService();
        final health = await service.inspectHealth();
        expect(health.queryErrors, ['通知渠道状态读取失败']);
        final store = JournalTestHarness.createControllers(
          sessionStore: SecureSessionStore(),
          notificationService: service,
          widgetSnapshotService: WidgetSnapshotService(),
          manageBackgroundSchedule: false,
        );
        addTearDown(store.dispose);
        final result = await store.reminders.explainReminder(
          kind: 'assignment',
          id: 'gone',
        );
        expect(result.queryWarnings, contains('通知渠道状态读取失败'));
        expect(
          result.queryWarnings.join(),
          isNot(contains('synthetic_query_error')),
        );
      },
    );

    test(
      'manual and assignment schedules obey quiet hours and night breakthrough',
      () async {
        timezone_data.initializeTimeZones();
        final shanghai = tz.getLocation('Asia/Shanghai');
        final now = tz.TZDateTime(shanghai, 2026, 11, 20, 20, 0);
        final service = LocalNotificationService(
          clock: () => now,
          location: shanghai,
        )..showDetails = true;

        await withClock(Clock.fixed(now), () async {
          await service.rescheduleManual([
            ManualEntry(
              id: 'night-todo',
              title: '凌晨待办',
              kind: 'todo',
              at: tz.TZDateTime(shanghai, 2026, 11, 21, 0, 45),
              remind: true,
            ),
            ManualEntry(
              id: 'shiftable-todo',
              title: '八点待办',
              kind: 'todo',
              at: tz.TZDateTime(shanghai, 2026, 11, 21, 7, 50),
              remind: true,
            ),
          ]);
          var scheduledTimes = calls
              .where((call) => call.method == 'zonedSchedule')
              .map(
                (call) => DateTime.parse(
                  (call.arguments as Map)['scheduledDateTime'] as String,
                ),
              )
              .toList();
          expect(scheduledTimes, hasLength(1));
          // The plugin receives wall-clock time; compare it without assuming the
          // host process timezone matches Asia/Shanghai.
          expect(scheduledTimes.single, DateTime(2026, 11, 21, 7, 30));

          calls.clear();
          service.allowUrgentNightBreakthrough = true;
          await service.rescheduleManual([
            ManualEntry(
              id: 'night-todo',
              title: '凌晨待办',
              kind: 'todo',
              at: tz.TZDateTime(shanghai, 2026, 11, 21, 0, 45),
              remind: true,
            ),
          ]);
          scheduledTimes = calls
              .where((call) => call.method == 'zonedSchedule')
              .map(
                (call) => DateTime.parse(
                  (call.arguments as Map)['scheduledDateTime'] as String,
                ),
              )
              .toList();
          expect(scheduledTimes.single, DateTime(2026, 11, 21, 0, 15));

          calls.clear();
          await service.rescheduleAssignments(
            [
              Assignment(
                id: 'cx:work:1:2:night',
                courseName: '计算机网络',
                title: '实验报告',
                deadlineAt: tz.TZDateTime(shanghai, 2026, 11, 21, 0, 30),
                requirementsText: '',
                status: 'pending',
                lastSyncedAt: now,
                deadlineTrusted: true,
              ),
            ],
            offsetsMinutes: [30],
          );
          scheduledTimes = calls
              .where((call) => call.method == 'zonedSchedule')
              .map(
                (call) => DateTime.parse(
                  (call.arguments as Map)['scheduledDateTime'] as String,
                ),
              )
              .toList();
          expect(scheduledTimes, [
            DateTime(2026, 11, 20, 22, 30),
            DateTime(2026, 11, 21, 0, 0),
          ]);
        });
      },
    );

    test(
      'resolveDefaultDeadlineChannel defaults to v3 and honors explicit stored selection',
      () async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var channels = <Map<String, Object?>>[];
        var failChannelQuery = false;
        messenger.setMockMethodCallHandler(notifications, (call) async {
          calls.add(call);
          if (call.method == 'getNotificationChannels') {
            if (failChannelQuery) {
              throw PlatformException(code: 'channels_unavailable');
            }
            return channels;
          }
          return switch (call.method) {
            'getNotificationAppLaunchDetails' => {
              'notificationLaunchedApp': false,
            },
            'pendingNotificationRequests' || 'getActiveNotifications' => [],
            _ => true,
          };
        });

        SharedPreferences.setMockInitialValues({});
        final freshService = LocalNotificationService();
        await freshService.initializeSafely();
        channels = [fixture.channelRow('assignment_deadlines', '作业截止提醒', 4)];
        expect(
          await freshService.resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );

        SharedPreferences.setMockInitialValues({});
        channels = [fixture.channelRow('assignment_deadlines', '作业截止提醒', 4)];
        final upgradeByChannel = LocalNotificationService();
        await upgradeByChannel.initializeSafely();
        expect(
          await upgradeByChannel.resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );
        expect(
          await upgradeByChannel.resolveDefaultDeadlineChannel(
            storedChannelId: LocalNotificationService.assignmentChannel,
          ),
          LocalNotificationService.assignmentChannel,
        );
        expect(
          await upgradeByChannel.resolveDefaultDeadlineChannel(
            storedChannelId: LocalNotificationService.assignmentV2Channel,
          ),
          LocalNotificationService.assignmentV2Channel,
        );
        expect(
          await upgradeByChannel.resolveDefaultDeadlineChannel(
            storedChannelId: LocalNotificationService.assignmentV3Channel,
          ),
          LocalNotificationService.assignmentV3Channel,
        );

        SharedPreferences.setMockInitialValues({
          'notification_details_v1': false,
        });
        channels = <Map<String, Object?>>[];
        final upgradeByLegacyKey = LocalNotificationService();
        await upgradeByLegacyKey.initializeSafely();
        expect(
          await upgradeByLegacyKey.resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );

        SharedPreferences.setMockInitialValues({});
        failChannelQuery = true;
        expect(
          await LocalNotificationService().resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );

        final failedInit = LocalNotificationService();
        await failedInit.initializeSafely();
        expect(
          await failedInit.resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );

        failChannelQuery = false;
        SharedPreferences.setMockInitialValues({});
        PigeonMockRegistry.mockPermissions((_, _) {
          throw MissingPluginException('missing permissions in worker');
        });
        expect(
          await LocalNotificationService().resolveDefaultDeadlineChannel(),
          LocalNotificationService.assignmentV3Channel,
        );
        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'getAndroidSdkInt') return 35;
          throw MissingPluginException(method);
        });
      },
    );

    test(
      'inspectHealth merges native channel details silently without polluting queryErrors',
      () async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'getAndroidSdkInt') return 35;
          if (method == 'inspectNotificationHealthDetails') {
            return NotificationHealthDetailsDto(
              channels: {
                'assignment_deadlines': NotificationChannelHealthDto(
                  exists: true,
                  importance: 4,
                  soundMuted: true,
                  customSound: false,
                  vibrationEnabled: false,
                  lockscreenVisibility: 0,
                ),
                'assignment_deadlines_v3': NotificationChannelHealthDto(
                  exists: true,
                  importance: 4,
                  soundMuted: false,
                  customSound: true,
                  vibrationEnabled: true,
                  lockscreenVisibility: 1,
                ),
                'assignment_silent': NotificationChannelHealthDto(
                  exists: true,
                  importance: 2,
                  soundMuted: true,
                  customSound: false,
                  vibrationEnabled: false,
                  lockscreenVisibility: 0,
                ),
              },
              ignoringBatteryOptimizations: false,
              lockscreenShowNotifications: true,
              lockscreenAllowPrivateNotifications: false,
              ringerMode: 'normal',
              notificationStreamVolume: 0,
              notificationStreamMaxVolume: 7,
              notificationStreamMuted: false,
            );
          }
          throw MissingPluginException(method);
        });
        messenger.setMockMethodCallHandler(notifications, (call) async {
          calls.add(call);
          return switch (call.method) {
            'getNotificationChannels' => [
              fixture.channelRow('assignment_deadlines', '作业截止提醒', 4),
              fixture.channelRow('assignment_deadlines_v3', '作业截止提醒', 4),
              fixture.channelRow('assignment_silent', '静默作业通知', 2),
              fixture.channelRow('assignment_updates_v3', '新增作业提醒', 4),
              fixture.channelRow('daily_summary_v3', '每日课业摘要', 4),
              fixture.channelRow('personal_schedule_v3', '待办与考试提醒', 4),
            ],
            'areNotificationsEnabled' ||
            'canScheduleExactNotifications' => true,
            'pendingNotificationRequests' || 'getActiveNotifications' => [],
            _ => true,
          };
        });

        final service = LocalNotificationService()
          ..activeDeadlineChannelId =
              LocalNotificationService.assignmentV3Channel;
        final health = await service.inspectHealth();
        expect(health.queryErrors, isEmpty);
        expect(
          health.activeDeadlineChannelId,
          LocalNotificationService.assignmentV3Channel,
        );
        expect(
          health.assignmentChannel?.channelId,
          LocalNotificationService.assignmentV3Channel,
        );
        expect(health.assignmentChannel?.customSound, isTrue);
        expect(health.legacyDeadlineChannel?.soundMuted, isTrue);
        expect(health.legacyDeadlineChannel?.vibrationEnabled, isFalse);
        expect(health.silentChannel?.importance, 2);
        expect(health.ignoringBatteryOptimizations, isFalse);
        expect(health.lockscreenShowNotifications, isTrue);
        expect(health.lockscreenAllowPrivateNotifications, isFalse);
        expect(health.isPhoneMutedOrVibrate, isFalse);
        expect(health.isNotificationVolumeZero, isTrue);
        expect(health.notificationStreamVolume, 0);
        expect(health.notificationStreamMaxVolume, 7);

        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'getAndroidSdkInt') return 35;
          if (method == 'inspectNotificationHealthDetails') {
            throw MissingPluginException('missing details handler');
          }
          throw MissingPluginException(method);
        });
        final fallbackHealth = await service.inspectHealth();
        expect(fallbackHealth.queryErrors, isEmpty);
        expect(
          fallbackHealth.assignmentChannel?.status,
          ReminderChannelStatus.enabled,
        );
      },
    );

    test(
      'previewNotificationChime returns volume/mute state and degrades cleanly when unsupported',
      () async {
        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'previewNotificationChime') {
            return NotificationChimePreviewDto(
              played: false,
              notificationStreamVolume: 0,
              notificationStreamMaxVolume: 7,
              notificationStreamMuted: false,
              ringerMode: 'normal',
              interruptionFilter: 'all',
            );
          }
          return 35;
        });
        final zeroResult = await LocalNotificationService()
            .previewNotificationChime();
        expect(zeroResult.supported, isTrue);
        expect(zeroResult.played, isFalse);
        expect(zeroResult.isNotificationVolumeZero, isTrue);
        expect(zeroResult.isPhoneMutedOrVibrate, isFalse);
        expect(zeroResult.isDoNotDisturbActive, isFalse);

        for (final dndFilter in ['none', 'alarms', 'priority']) {
          PigeonMockRegistry.mockPermissions((method, _) {
            if (method == 'previewNotificationChime') {
              return NotificationChimePreviewDto(
                played: false,
                notificationStreamVolume: 5,
                notificationStreamMaxVolume: 7,
                notificationStreamMuted: false,
                ringerMode: 'normal',
                interruptionFilter: dndFilter,
              );
            }
            return 35;
          });
          final dndResult = await LocalNotificationService()
              .previewNotificationChime();
          expect(dndResult.supported, isTrue);
          expect(dndResult.played, isFalse);
          expect(dndResult.interruptionFilter, dndFilter);
          expect(dndResult.isDoNotDisturbActive, isTrue);
        }

        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'previewNotificationChime') {
            throw MissingPluginException('not available');
          }
          return 35;
        });
        final unsupported = await LocalNotificationService()
            .previewNotificationChime();
        expect(unsupported.supported, isFalse);
        expect(unsupported.played, isFalse);
        PigeonMockRegistry.mockPermissions((method, _) {
          if (method == 'getAndroidSdkInt') return 35;
          throw MissingPluginException(method);
        });
      },
    );

    test(
      'showTestNotification uses activeDeadlineChannelId and keeps private visibility',
      () async {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final channelList = <Map<String, Object?>>[
          fixture.channelRow('assignment_deadlines', '作业截止提醒', 4),
          fixture.channelRow('personal_schedule_v3', '待办与考试提醒', 4),
        ];
        messenger.setMockMethodCallHandler(notifications, (call) async {
          calls.add(call);
          if (call.method == 'createNotificationChannel') {
            final args = call.arguments as Map;
            final id = args['id'] as String;
            if (!channelList.any((item) => item['id'] == id)) {
              channelList.add(
                fixture.channelRow(
                  id,
                  args['name'] as String? ?? '',
                  args['importance'] as int? ?? 4,
                ),
              );
            }
            return null;
          }
          return switch (call.method) {
            'getNotificationAppLaunchDetails' => {
              'notificationLaunchedApp': false,
            },
            'getNotificationChannels' => channelList,
            'pendingNotificationRequests' || 'getActiveNotifications' => [],
            _ => true,
          };
        });

        final service = LocalNotificationService()
          ..activeDeadlineChannelId =
              LocalNotificationService.assignmentV3Channel;
        expect(await service.showTestNotification(), isTrue);

        final createdChannels = calls
            .where((call) => call.method == 'createNotificationChannel')
            .map((call) => (call.arguments as Map)['id'])
            .toList();
        expect(
          createdChannels,
          contains(LocalNotificationService.assignmentV3Channel),
        );
        final showArgs =
            calls.singleWhere((call) => call.method == 'show').arguments as Map;
        final specifics = showArgs['platformSpecifics'] as Map;
        expect(
          specifics['channelId'],
          LocalNotificationService.assignmentV3Channel,
        );
        expect(specifics['visibility'], NotificationVisibility.private.index);
      },
    );
  });

  test('exam start reminder text never describes a deadline', () {
    expect(
      LocalNotificationService.formatDeadlineRemainingText(90, examStart: true),
      '还剩 1 小时 30 分钟开考',
    );
    expect(
      LocalNotificationService.formatDeadlineRemainingText(30, examStart: true),
      '还剩 30 分钟开考',
    );
  });
  test('formats deadline remaining text with days hours and minutes', () {
    expect(
      LocalNotificationService.formatDeadlineRemainingText(5945),
      '还剩 4 天 3 小时 5 分钟截止',
    );
    expect(
      LocalNotificationService.formatDeadlineRemainingText(90),
      '还剩 1 小时 30 分钟截止',
    );
    expect(
      LocalNotificationService.formatDeadlineRemainingText(30),
      '还剩 30 分钟截止',
    );
  });

  group('notification privacy, Darwin details, payload prefix and tap routing', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'defaults to private lock-screen visibility and reminder category',
      () async {
        final plugin = _RecordingNotificationsPlugin();
        final now = DateTime.utc(2026, 12, 7, 2, 0);
        final service = LocalNotificationService(
          plugin: plugin,
          clock: () => now,
        );
        expect(service.showDetails, isFalse);

        await service.rescheduleAssignments(
          [
            Assignment(
              id: 'cx:work:1:2:hw-1',
              courseName: '计算机网络',
              title: '实验三报告',
              deadlineAt: now.add(const Duration(hours: 6)),
              deadlineTrusted: true,
              requirementsText: '',
              status: 'pending',
              lastSyncedAt: now,
            ),
          ],
          offsetsMinutes: const [60],
        );

        expect(service.lastWarning, isNull);
        expect(plugin.zonedSchedules, isNotEmpty);
        for (final scheduled in plugin.zonedSchedules) {
          expect(scheduled.body, isNot(contains('计算机网络')));
          expect(scheduled.body, isNot(contains('实验三报告')));
          expect(
            scheduled.details?.android?.visibility,
            NotificationVisibility.private,
          );
          expect(
            scheduled.details?.android?.category,
            AndroidNotificationCategory.reminder,
          );
          expect(scheduled.details?.iOS?.presentBanner, isTrue);
          expect(scheduled.details?.iOS?.presentList, isTrue);
          expect(
            scheduled.details?.iOS?.interruptionLevel,
            InterruptionLevel.active,
          );
          expect(
            scheduled.payload,
            'a:studyassistant:///assignments/${Uri.encodeComponent('cx:work:1:2:hw-1')}',
          );
        }
      },
    );

    test(
      'cancelPrivateSchedules removes a: payloads and keeps unrelated ones',
      () async {
        final plugin = _RecordingNotificationsPlugin()
          ..pending = [
            const PendingNotificationRequest(
              101,
              '作业提醒',
              '内容',
              'a:studyassistant:///assignments/hw-1',
            ),
            const PendingNotificationRequest(
              102,
              '系统提示',
              '内容',
              'other:keep-me',
            ),
          ];
        final service = LocalNotificationService(plugin: plugin);
        await service.cancelPrivateSchedules();

        expect(plugin.cancelledIds, contains(101));
        expect(plugin.cancelledIds, isNot(contains(102)));
      },
    );

    test(
      'initialize wires tap responses and launch details into payload handler',
      () async {
        final plugin = _RecordingNotificationsPlugin()
          ..launchDetails = const NotificationAppLaunchDetails(
            true,
            notificationResponse: NotificationResponse(
              notificationResponseType:
                  NotificationResponseType.selectedNotification,
              payload: 'a:studyassistant:///assignments/launch-1',
            ),
          );
        final received = <String>[];
        final service = LocalNotificationService(plugin: plugin);
        await service.initialize(onPayload: received.add);

        expect(received, ['studyassistant:///assignments/launch-1']);
        expect(plugin.onTap, isNotNull);

        plugin.onTap!(
          const NotificationResponse(
            notificationResponseType:
                NotificationResponseType.selectedNotification,
            payload: 'a:studyassistant:///assignments/tap-2',
          ),
        );
        expect(received, [
          'studyassistant:///assignments/launch-1',
          'studyassistant:///assignments/tap-2',
        ]);
      },
    );

    test(
      'orphan cleanup blocks cross-category cancellation when damaged legacy journal stores version as 1.0',
      () async {
        const oldAssignmentId = 720;
        const oldManualId = 721;
        const newAssignmentId = 2000000720;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(
          'notification_schedule_v2_active_assignments',
          const <String>['$oldAssignmentId'],
        );
        await prefs.setStringList(
          'notification_schedule_v2_active_manual',
          const <String>['$oldManualId'],
        );
        await prefs.setString(
          'notification_schedule_v2_journal_manual',
          jsonEncode(<String, Object>{
            'version': 1.0,
            'phase': 'committed',
            'oldIds': const <int>[oldAssignmentId],
            'newIds': const <int>[newAssignmentId],
          }),
        );
        final plugin = _RecordingNotificationsPlugin()
          ..pending = const <PendingNotificationRequest>[
            PendingNotificationRequest(oldAssignmentId, '作业旧提醒', '', 'a:old'),
            PendingNotificationRequest(newAssignmentId, '作业新提醒', '', 'a:new'),
            PendingNotificationRequest(oldManualId, '个人旧提醒', '', 'p:old'),
          ];

        final service = LocalNotificationService(plugin: plugin);
        await expectLater(service.recoverPendingSchedules(), throwsStateError);

        expect(plugin.cancelledIds, isEmpty);
        expect(await service.hasPendingScheduleRecovery(), isTrue);
      },
    );
  });
}

class _RecordedSchedule {
  const _RecordedSchedule({
    required this.id,
    required this.title,
    required this.body,
    required this.details,
    required this.payload,
  });

  final int id;
  final String? title;
  final String? body;
  final NotificationDetails? details;
  final String? payload;
}

class _RecordingNotificationsPlugin implements FlutterLocalNotificationsPlugin {
  final zonedSchedules = <_RecordedSchedule>[];
  final cancelledIds = <int>[];
  List<PendingNotificationRequest> pending = const [];
  NotificationAppLaunchDetails? launchDetails =
      const NotificationAppLaunchDetails(false);
  DidReceiveNotificationResponseCallback? onTap;

  @override
  Future<bool?> initialize(
    InitializationSettings initializationSettings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async {
    onTap = onDidReceiveNotificationResponse;
    return true;
  }

  @override
  Future<NotificationAppLaunchDetails?>
  getNotificationAppLaunchDetails() async => launchDetails;

  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async => pending;

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => const [];

  @override
  Future<void> cancel(int id, {String? tag}) async {
    cancelledIds.add(id);
  }

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    NotificationDetails notificationDetails, {
    required UILocalNotificationDateInterpretation
    uiLocalNotificationDateInterpretation,
    required AndroidScheduleMode androidScheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    zonedSchedules.add(
      _RecordedSchedule(
        id: id,
        title: title,
        body: body,
        details: notificationDetails,
        payload: payload,
      ),
    );
  }

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
