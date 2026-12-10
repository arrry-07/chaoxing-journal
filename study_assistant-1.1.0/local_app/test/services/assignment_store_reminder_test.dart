import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'schedule failures enter the diagnostic log without user data',
    () async {
      TestStorageSeeder.empty();
      final dir = await Directory.systemTemp.createTemp('reminder_error_test');
      addTearDown(() => dir.delete(recursive: true));
      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPathProvider(dir.path);
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _FailingScheduleService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.refreshAssignments();
      await AppLogRecorder.foreground.flush();

      final log = File('${dir.path}/app_logs/fg.jsonl');
      expect(await log.exists(), isTrue);
      final raw = await log.readAsString();
      final entries = const LineSplitter()
          .convert(raw)
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(entries.map((entry) => entry['code']).toSet(), {
        'deadline_schedule_failed',
        'summary_schedule_failed',
        'manual_schedule_failed',
      });
      for (final entry in entries) {
        expect(entry['level'], 'error');
        expect(
          entry['frames'],
          contains(contains('reminder_controller.dart:')),
        );
      }
      expect(raw, isNot(contains('Synthetic course title')));
      expect(raw, isNot(contains('Synthetic personal event')));
      expect(raw, isNot(contains('Synthetic deadline')));
      expect(raw, isNot(contains('C:/private')));
    },
  );

  test(
    'background reminder warnings and incomplete migration log deadline_schedule_failed to bg recorder',
    () async {
      TestStorageSeeder.empty();
      final dir = await Directory.systemTemp.createTemp('reminder_bg_log_test');
      addTearDown(() => dir.delete(recursive: true));
      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPathProvider(dir.path);
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      final bgRecorder = AppLogRecorder(background: true);
      final notificationService = _WarningAndUnmigratedNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
        logRecorder: bgRecorder,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.refreshAssignments();
      await bgRecorder.flush();

      final bgLog = File('${dir.path}/app_logs/bg.jsonl');
      final fgLog = File('${dir.path}/app_logs/fg.jsonl');
      expect(await bgLog.exists(), isTrue);
      expect(await fgLog.exists(), isFalse);
      final entries = const LineSplitter()
          .convert(await bgLog.readAsString())
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(entries.map((entry) => entry['code']).toSet(), {
        'deadline_schedule_failed',
        'summary_schedule_failed',
        'manual_schedule_failed',
      });
      expect(
        entries.map((entry) => entry['message']).toSet(),
        contains('Legacy channel upgrade deadline reschedule incomplete'),
      );
      expect(entries.every((entry) => entry['level'] == 'warn'), isTrue);
    },
  );

  test(
    'saveReminderRule persists custom offsets and reschedules assignments',
    () async {
      TestStorageSeeder.empty();
      final notificationService = _RecordingNotificationService();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      store.replaceAssignmentsForTest([_assignment(id: 'work-1')]);

      await store.reminders.saveReminderRule([30, 1440, 30, 5]);

      expect(store.reminders.reminderOffsetsMinutes, [1440, 30, 5]);
      expect(notificationService.lastOffsets, [1440, 30, 5]);

      final restored = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(restored.dispose);
      await restored.restoreSession();

      expect(restored.reminders.reminderOffsetsMinutes, [1440, 30, 5]);
    },
  );

  test(
    'Phase 2C locallyCompleted clears scheduled deadline reminders and undo restores them',
    () async {
      TestStorageSeeder.empty();
      final notificationService = _RecordingNotificationService();
      final assembly = JournalTestHarness.assembleControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      final store = assembly.controllers;
      addTearDown(store.dispose);
      await store.restoreSession();
      final pending = _assignment(id: 'cx:work:1:2:rem1');
      await assembly.repository.mergeAndSave([pending], completeSync: true);
      await store.refreshAssignments();

      expect(notificationService.lastScheduledIds, [pending.id]);
      expect(await store.home.setLocallyCompleted(pending, true), isTrue);
      expect(notificationService.lastScheduledIds, isEmpty);

      expect(await store.home.setLocallyCompleted(pending, false), isTrue);
      expect(notificationService.lastScheduledIds, [pending.id]);
    },
  );

  test(
    'Phase 4B new user uses recommended preset while existing stored rules survive restart',
    () async {
      TestStorageSeeder.empty();
      final notificationService = _RecordingNotificationService();
      final freshStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: notificationService,
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(freshStore.dispose);
      await freshStore.restoreSession();
      expect(
        freshStore.reminders.reminderOffsetsMinutes,
        ReminderFrequencyPreset.recommended.offsetsMinutes,
      );

      // Existing legacy default [1440, 180, 30] must remain untouched across restore.
      await TestStorageSeeder.seedThroughRepositories(
        reminderOffsetsMinutes: const [1440, 180, 30],
      );
      final legacyStore = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(account: 'student'),
        notificationService: _RecordingNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(legacyStore.dispose);
      await legacyStore.restoreSession();
      expect(legacyStore.reminders.reminderOffsetsMinutes, [1440, 180, 30]);
    },
  );
}

final _fixedNow = DateTime.utc(2026, 11, 20, 4);

Assignment _assignment({required String id, DateTime? now}) {
  final reference = now ?? _fixedNow;
  return Assignment(
    id: id,
    courseName: '大学英语',
    title: '章节作业',
    deadlineAt: reference.add(const Duration(days: 2)),
    requirementsText: '完成后提交',
    status: 'pending',
    lastSyncedAt: reference,
  );
}

class _RecordingNotificationService extends LocalNotificationService {
  _RecordingNotificationService({DateTime Function()? clock})
    : _clock = clock ?? (() => _fixedNow),
      super(clock: clock ?? (() => _fixedNow));

  final DateTime Function() _clock;

  @override
  Future<void> cancelPrivateSchedules() async {}
  List<int>? lastOffsets;
  List<String> lastScheduledIds = const [];

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {
    lastOffsets = offsetsMinutes;
    final now = _clock();
    lastScheduledIds = [
      for (final a in assignments)
        if (!a.isCompleted &&
            courseworkState.entryForAliases([
                  a.courseTaskKey ?? a.id,
                  a.id,
                ])?.locallyCompleted !=
                true &&
            a.deadlineAt != null &&
            a.deadlineAt!.isAfter(now))
          a.id,
    ];
  }
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _FailingScheduleService extends _RecordingNotificationService {
  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {
    throw StateError('Synthetic deadline C:/private');
  }

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace workspace,
    DateTime? lastSyncAt,
  ) async {
    throw StateError('Synthetic course title C:/private');
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> entries) async {
    throw StateError('Synthetic personal event C:/private');
  }
}

class _WarningAndUnmigratedNotificationService
    extends _RecordingNotificationService {
  @override
  Future<bool> isLegacyAssignmentMigrationComplete() async => false;

  @override
  Future<void> retireLegacyUpdatesAndDeadlineChannelsIfNeeded({
    required bool retireDeadlineV1,
    Future<bool> Function()? beforeRetireDeadlineV1,
  }) async {
    if (retireDeadlineV1) {
      await beforeRetireDeadlineV1?.call();
    }
  }

  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {
    lastDeadlineScheduleFailed = true;
    lastWarning = '精确提醒不可用';
  }

  @override
  Future<void> rescheduleSummary(
    List<Assignment> assignments,
    PersonalWorkspace workspace,
    DateTime? lastSyncAt,
  ) async {
    lastWarning = '精确提醒不可用';
  }

  @override
  Future<void> rescheduleManual(List<ManualEntry> entries) async {
    lastWarning = '精确提醒不可用';
  }
}

class _MemorySessionStore extends SecureSessionStore {
  _MemorySessionStore({this.account});

  final String? account;

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => 'pw';

  @override
  Future<String?> readChaoxingDisplayName() async => null;

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
}
