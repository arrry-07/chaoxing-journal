import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class _Session extends SecureSessionStore {
  String? account = 'A';
  String? password = 'dummy';
  String? displayName;
  String? avatarUrl;

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<String?> readChaoxingDisplayName() async => displayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => avatarUrl;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    this.password = password;
    this.displayName = displayName;
    this.avatarUrl = avatarUrl;
  }

  @override
  Future<void> clear() async {
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
  }

  @override
  Future<void> clearWebSession() async {}
}

class _RecordingNotifications extends LocalNotificationService {
  int privateCleanupCalls = 0;
  bool failCleanup = false;

  @override
  Future<void> cancelPrivateSchedules() async {
    privateCleanupCalls++;
    if (failCleanup) throw StateError('synthetic cleanup failure');
  }

  @override
  Future<void> recoverPendingSchedules() async {}

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}

  @override
  Future<void> rescheduleManual(List<ManualEntry> items) async {}

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace personal,
    DateTime? lastSync,
  ) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const notifications = MethodChannel(
    'dexterous.com/flutter/local_notifications',
  );
  const permissions = MethodChannel('study_assistant/permissions');

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    TestStorageSeeder.empty();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, (call) async {
          if (call.method == 'getAndroidSdkInt') return 35;
          return true;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notifications, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, null);
  });

  test(
    'account switch cancels delivered legacy private notifications',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final active = <Map<String, Object?>>[
        {
          'id': 730001,
          'title': '作业即将截止',
          'body': '旧账号课程与作业标题',
          'payload': 'a:studyassistant:///assignments/old-private',
        },
      ];
      final cancelled = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifications, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'getNotificationAppLaunchDetails':
                return {'notificationLaunchedApp': false};
              case 'pendingNotificationRequests':
                return <Map<String, Object?>>[];
              case 'getActiveNotifications':
                return active;
              case 'cancel':
                final id = (call.arguments as Map)['id'] as int;
                cancelled.add(id);
                active.removeWhere((item) => item['id'] == id);
                return null;
              case 'getNotificationChannels':
                return <Map<String, Object?>>[];
              case 'createNotificationChannel':
                return null;
              case 'zonedSchedule':
                return null;
              default:
                return true;
            }
          });

      final store = JournalTestHarness.createControllers(
        sessionStore: _Session(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );

      expect(store.session.account, 'B');
      expect(cancelled, contains(730001));
      expect(active, isEmpty);
    },
  );

  test(
    'active notification read failure keeps the old account selected',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifications, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'getNotificationAppLaunchDetails':
                return {'notificationLaunchedApp': false};
              case 'pendingNotificationRequests':
                return <Map<String, Object?>>[];
              case 'getActiveNotifications':
                throw PlatformException(code: 'active-read-failed');
              default:
                return true;
            }
          });
      final session = _Session();
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );

      expect(store.session.account, 'A');
      expect(session.account, 'A');
      expect(store.reminders.notificationPrivacyPending, isTrue);
      expect(store.session.error, contains('系统通知状态读取失败'));
    },
  );

  test(
    'first login also clears private notifications left from an old session',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final active = <Map<String, Object?>>[
        {
          'id': 730002,
          'title': '个人考试提醒',
          'body': '升级前遗留的私人通知',
          'payload': 'p:old-manual',
        },
      ];
      final cancelled = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifications, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'getNotificationAppLaunchDetails':
                return {'notificationLaunchedApp': false};
              case 'pendingNotificationRequests':
                return <Map<String, Object?>>[];
              case 'getActiveNotifications':
                return active;
              case 'cancel':
                final id = (call.arguments as Map)['id'] as int;
                cancelled.add(id);
                active.removeWhere((item) => item['id'] == id);
                return null;
              default:
                return true;
            }
          });
      final session = _Session()..account = null;
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );

      expect(store.session.account, 'B');
      expect(session.account, 'B');
      expect(cancelled, contains(730002));
      expect(active, isEmpty);
    },
  );

  test(
    'logout performs full privacy cleanup when details are enabled',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final active = <Map<String, Object?>>[
        {
          'id': 730003,
          'title': '作业即将截止',
          'body': '退出前的私人通知',
          'payload': 'a:studyassistant:///assignments/logout-private',
        },
        {
          'id': 1900000008,
          'title': '课业手记测试通知',
          'body': '如果看到了这条通知，当前显示链路可用',
          'payload': 't:notification-test',
        },
      ];
      final cancelled = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifications, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'getNotificationAppLaunchDetails':
                return {'notificationLaunchedApp': false};
              case 'pendingNotificationRequests':
                return <Map<String, Object?>>[];
              case 'getActiveNotifications':
                return active;
              case 'cancel':
                final id = (call.arguments as Map)['id'] as int;
                cancelled.add(id);
                active.removeWhere((item) => item['id'] == id);
                return null;
              default:
                return true;
            }
          });
      final service = LocalNotificationService()..showDetails = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: _Session(),
        notificationService: service,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.session.logout();

      expect(store.session.isAuthenticated, isFalse);
      expect(service.showDetails, isTrue);
      expect(cancelled, containsAll([730003, 1900000008]));
      expect(active, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('notification_details_v1'), isTrue);
    },
  );

  test(
    'logout performs full privacy cleanup when details are hidden',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: false,
      );
      final notifications = _RecordingNotifications();
      final store = JournalTestHarness.createControllers(
        sessionStore: _Session(),
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      notifications.privateCleanupCalls = 0;
      await store.session.logout();

      expect(store.session.isAuthenticated, isFalse);
      expect(notifications.showDetails, isFalse);
      expect(notifications.privateCleanupCalls, 1);
    },
  );

  test('same-account reauthentication preserves existing reminders', () async {
    await TestStorageSeeder.seedThroughRepositories(
      showNotificationDetails: true,
    );
    final notifications = _RecordingNotifications()..showDetails = true;
    final session = _Session();
    final store = JournalTestHarness.createControllers(
      sessionStore: session,
      notificationService: notifications,
      widgetSnapshotService: FakeWidgetSnapshotService(),
      chaoxingClient: FakeChaoxingClient(),
    );
    addTearDown(store.dispose);

    await store.restoreSession();
    await store.session.loginChaoxing(
      account: 'A',
      password: 'dummy',
      agreementAccepted: true,
    );

    expect(store.session.account, 'A');
    expect(session.account, 'A');
    expect(notifications.privateCleanupCalls, 0);
  });

  test(
    'cleanup failure blocks account replacement and remains retryable',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final notifications = _RecordingNotifications()
        ..showDetails = true
        ..failCleanup = true;
      final session = _Session();
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: notifications,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.session.loginChaoxing(
        account: 'B',
        password: 'dummy',
        agreementAccepted: true,
      );

      expect(store.session.account, 'A');
      expect(session.account, 'A');
      expect(store.session.error, contains('synthetic cleanup failure'));
      expect(store.reminders.notificationPrivacyPending, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);
    },
  );

  test(
    'logout completes after cleanup failure and retries after restart',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
      );
      final session = _Session();
      final failing = _RecordingNotifications()
        ..showDetails = true
        ..failCleanup = true;
      final store = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: failing,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await store.session.logout();

      expect(store.session.isAuthenticated, isFalse);
      expect(session.account, isNull);
      expect(store.reminders.notificationPrivacyPending, isTrue);
      expect(store.session.error, contains('账号已退出'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isTrue);

      final retry = _RecordingNotifications()..showDetails = true;
      final restarted = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: retry,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      addTearDown(restarted.dispose);
      await restarted.restoreSession();

      expect(restarted.reminders.notificationPrivacyPending, isFalse);
      expect(retry.privateCleanupCalls, 1);
      expect(prefs.getBool('notification_privacy_cleanup_pending_v1'), isNull);
    },
  );

  test(
    'test deadline notification leaks no coursework details and channel resets on logout',
    () async {
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: true,
        autoSyncIntervalMinutes: 0,
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      FlutterLocalNotificationsPlatform.instance =
          AndroidFlutterLocalNotificationsPlugin();
      const notificationsChannel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      const permissionsChannel = MethodChannel('study_assistant/permissions');
      final shownNotifications = <Map<Object?, Object?>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        permissionsChannel,
        (call) async => 35,
      );
      messenger.setMockMethodCallHandler(notificationsChannel, (call) async {
        if (call.method == 'show') {
          shownNotifications.add(call.arguments as Map<Object?, Object?>);
        }
        return switch (call.method) {
          'getNotificationAppLaunchDetails' => {
            'notificationLaunchedApp': false,
          },
          'getNotificationChannels' => [
            {
              'id': 'assignment_deadlines',
              'name': '作业截止提醒',
              'description': '',
              'groupId': null,
              'showBadge': true,
              'importance': 4,
              'sound': null,
              'playSound': true,
              'enableLights': false,
              'enableVibration': true,
              'vibrationPattern': null,
              'ledColor': 0,
              'audioAttributesUsage': 5,
            },
            {
              'id': 'assignment_deadlines_v3',
              'name': '作业截止提醒',
              'description': '',
              'groupId': null,
              'showBadge': true,
              'importance': 4,
              'sound': null,
              'playSound': true,
              'enableLights': false,
              'enableVibration': true,
              'vibrationPattern': null,
              'ledColor': 0,
              'audioAttributesUsage': 5,
            },
          ],
          'areNotificationsEnabled' || 'canScheduleExactNotifications' => true,
          'pendingNotificationRequests' || 'getActiveNotifications' => [],
          _ => true,
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(notificationsChannel, null);
        messenger.setMockMethodCallHandler(permissionsChannel, null);
        FlutterLocalNotificationsPlatform.instance =
            AndroidFlutterLocalNotificationsPlugin();
        debugDefaultTargetPlatformOverride = null;
      });

      final client = _PrivacyAssignmentClient();
      final store = JournalTestHarness.createControllers(
        sessionStore: _Session(),
        notificationService: LocalNotificationService(
          clock: () => DateTime(2030, 11, 20, 10, 0),
        )..showDetails = true,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: client,
        clock: () => DateTime(2030, 11, 20, 10, 0),
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.sync.syncAssignments();
      expect(
        await store.reminders.saveDeadlineChannelId(
          LocalNotificationService.assignmentV3Channel,
        ),
        isTrue,
      );
      expect(store.reminders.isUsingV3DeadlineChannel, isTrue);

      final outcome = await store.reminders.sendTestDeadlineNotification();
      expect(outcome.status, TestDeadlineNotificationStatus.posted);
      expect(outcome.channelId, LocalNotificationService.assignmentV3Channel);
      expect(shownNotifications, hasLength(1));
      final args = shownNotifications.single;
      expect(args['title'], isNot(contains('高等数学')));
      expect(args['body'], isNot(contains('高等数学')));
      expect(args['title'], isNot(contains('机密作业')));
      expect(args['body'], isNot(contains('机密作业')));

      await store.session.logout();
      expect(store.reminders.isUsingV3DeadlineChannel, isTrue);
      expect(
        store.reminders.activeDeadlineChannelId,
        LocalNotificationService.assignmentV3Channel,
      );
    },
  );

  testWidgets(
    'pending privacy cleanup retry cancels plaintext campus alerts and re-queues masked campus reminders',
    (tester) async {
      const student = 'fixture01';
      final exam = CampusEntry(
        id: '11223344556677889900112233445566',
        title: '期末考试',
        startAt: DateTime.utc(2030, 12, 10, 2),
        endAt: DateTime.utc(2030, 12, 10, 4),
        eventKind: CampusEventKind.exam,
      );
      await TestStorageSeeder.seedThroughRepositories(
        showNotificationDetails: false,
        privacyCleanupPending: true,
        campusSnapshot: CampusLocalSnapshot(
          epoch: 0,
          owner: AccountIdentity.hash(student),
          unbindingPending: false,
          showSchedule: true,
          datasets: {
            CampusSource.exams: (
              at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
              data: CampusDataset(entries: [exam]),
            ),
          },
        ),
      );
      final recorder = _RecordingNotifications()..failCleanup = true;
      var campusCleanups = 0;
      final replanned = <({int count, bool clearVisible})>[];
      final store = JournalTestHarness.createControllers(
        sessionStore: _Session(),
        notificationService: recorder,
        cancelCampusDetails: () async {
          campusCleanups++;
        },
        widgetSnapshotService: FakeWidgetSnapshotService(),
        chaoxingClient: FakeChaoxingClient(),
      );
      final campus = createLocalCampusController(
        credentials: _FixedCampusCredentials(
          const CampusCredentials(studentId: student, password: 'fixture'),
        ),
        writeNotifications: (events, {required clearVisible}) async {
          replanned.add((count: events.length, clearVisible: clearVisible));
        },
      );
      addTearDown(store.dispose);
      addTearDown(campus.dispose);

      await campus.restore();
      await store.restoreSession();
      expect(store.reminders.notificationPrivacyPending, isTrue);
      expect(campusCleanups, greaterThanOrEqualTo(1));

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: store,
          notificationService: recorder,
          campusController: campus,
        ),
      );
      await tester.pump();
      expect(replanned, isNotEmpty);

      campusCleanups = 0;
      replanned.clear();
      recorder.failCleanup = false;
      await store.reminders.retryReminderRecovery();
      await tester.pump();

      expect(store.reminders.notificationPrivacyPending, isFalse);
      expect(campusCleanups, 1);
      expect(replanned, [(count: 1, clearVisible: true)]);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

class _FixedCampusCredentials extends CampusCredentialStore {
  const _FixedCampusCredentials(this._value);
  final CampusCredentials _value;

  @override
  Future<CampusCredentials?> read() async => _value;
}

class _PrivacyAssignmentClient extends ChaoxingLocalClient {
  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async => [
    Assignment(
      id: 'cx:work:1:2:secret',
      courseName: '高等数学',
      title: '机密作业',
      deadlineAt: DateTime(2030, 11, 21, 12, 0),
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime(2030, 11, 20, 10, 0),
      deadlineTrusted: true,
    ),
  ];
}
