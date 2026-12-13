import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/domain/reminders/reminder_controller.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

import '../../support/test_assembler.dart';

Assignment _homework(String workId, {String title = '操作系统实验'}) => Assignment(
  id: 'cx:work:301:402:$workId',
  courseName: '操作系统',
  title: title,
  deadlineAt: DateTime.utc(2026, 12, 20, 10),
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: DateTime.utc(2026, 12, 8, 8),
);

class _StubChaoxingClient extends ChaoxingLocalClient {
  _StubChaoxingClient({super.clock});

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => ChaoxingLoginResult(success: true, displayName: '用户$account');

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    sourceResults = const <SyncSourceResult>[
      SyncSourceResult(
        source: 'courseWork',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
    ];
    issues = const <SyncIssue>[];
    lastSyncWarning = null;
    return <Assignment>[_homework('1')];
  }
}

class _ControllableReminderDirectWrites
    extends SharedPrefsReminderSettingsDirectWritesRepository {
  _ControllableReminderDirectWrites({required super.repository});

  Completer<void>? saveOffsetsStarted;
  Completer<void>? saveOffsetsGate;

  @override
  Future<List<int>> saveOffsetsMinutes(
    List<int> offsetsMinutes, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    if (saveOffsetsStarted != null && !saveOffsetsStarted!.isCompleted) {
      saveOffsetsStarted!.complete();
    }
    if (saveOffsetsGate != null) {
      await saveOffsetsGate!.future;
    }
    return super.saveOffsetsMinutes(
      offsetsMinutes,
      account: account,
      canCommit: canCommit,
    );
  }
}

class _FailingControlsGateway extends FakeBackgroundReminderGateway {
  _FailingControlsGateway({super.available = true});

  bool failUpdateSettings = false;
  final List<int> recordedExpectedMutationVersions = <int>[];

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {
    if (failUpdateSettings) {
      throw StateError('模拟原生设置通道拒绝确认');
    }
    await super.updateSettings(
      accountHash,
      sessionEpoch,
      settings,
      showDetails: showDetails,
      reconcileSchedules: reconcileSchedules,
      allowUrgentNightBreakthrough: allowUrgentNightBreakthrough,
      deadlineChannelId: deadlineChannelId,
    );
  }

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) {
    recordedExpectedMutationVersions.add(expectedMutationVersion);
    return super.applyPlan(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
      plan: plan,
      completedAt: completedAt,
      failure: failure,
      syncCompleted: syncCompleted,
      expectedMutationVersion: expectedMutationVersion,
    );
  }
}

class _WarningCapableNotificationService extends FakeNotificationService {
  _WarningCapableNotificationService({super.legacyAssignmentMigrationComplete});

  String? manualWarningToEmit;

  @override
  String? get lastWarning => manualWarningToEmit ?? super.lastWarning;
}

class _FailingPinRepository extends LocalAssignmentRepository {
  _FailingPinRepository({super.clock});

  bool failPinSaves = false;

  @override
  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    if (failPinSaves) {
      throw const LocalStorageWriteException('模拟置顶保存失败');
    }
    await super.savePinnedAssignments(pins, account, canCommit: canCommit);
  }
}

({
  SerialOperationQueue queue,
  SessionController session,
  ReminderController reminder,
  LocalAssignmentRepository repo,
  _ControllableReminderDirectWrites directWrites,
  SharedPrefsDeviceSettingsRepository deviceSettings,
  _WarningCapableNotificationService notifications,
  _FailingControlsGateway gateway,
})
_assembleStandaloneReminder({
  DateTime Function()? clock,
  bool nativeDelivery = false,
  bool manageBackgroundSchedule = true,
  List<Assignment> Function()? readCourseAssignments,
  StudyNotebook Function()? readNotebook,
  Future<void> Function()? cancelCampusDetails,
}) {
  final effectiveClock = clock ?? () => DateTime.utc(2026, 12, 8, 10, 0);
  final gateway = _FailingControlsGateway(available: nativeDelivery);
  final queue = SerialOperationQueue();
  final repo = LocalAssignmentRepository(
    backgroundReminderGateway: gateway,
    clock: effectiveClock,
  );
  final directWrites = _ControllableReminderDirectWrites(repository: repo);
  final deviceSettings = SharedPrefsDeviceSettingsRepository(repository: repo);
  final notifications = _WarningCapableNotificationService(
    legacyAssignmentMigrationComplete: nativeDelivery ? true : null,
  );
  final client = _StubChaoxingClient(clock: effectiveClock);
  final session = JournalTestHarness.createSessionController(
    sessionStore: FakeSecureSessionStore(account: 'student-a', password: 'pw'),
    accountSessionRepository: repo,
    reminderSettingsDirectWrites: directWrites,
    chaoxingClient: client,
    backgroundReminderGateway: gateway,
    clock: effectiveClock,
    operationQueue: queue,
    manageBackgroundSchedule: manageBackgroundSchedule,
    nativeReminderDeliveryEnabled: nativeDelivery,
  );
  final reminder = JournalTestHarness.createReminderController(
    session: session,
    reminderSettingsRepository: repo,
    reminderSettingsDirectWrites: directWrites,
    deviceSettings: deviceSettings,
    notificationService: notifications,
    backgroundReminderGateway: gateway,
    cancelCampusDetails: cancelCampusDetails,
    manageBackgroundSchedule: manageBackgroundSchedule,
    nativeReminderDeliveryEnabled: nativeDelivery,
    clock: effectiveClock,
    operationQueue: queue,
    hooks: ReminderCollaborationHooks(
      readCourseAssignments: readCourseAssignments,
      readAllAccountAssignments: readCourseAssignments,
      readNotebook: readNotebook,
    ),
  );
  session.bindHooks(
    SessionCollaborationHooks(
      clearServiceWarnings: reminder.clearServiceWarnings,
      addServiceWarning: reminder.addServiceWarning,
      readServiceWarnings: () => reminder.serviceWarnings,
      prepareReminderHistorySession: reminder.prepareReminderHistorySession,
      clearReminderHistorySessionState:
          reminder.clearReminderHistorySessionState,
      retireReminderHistoryBeforeLogout:
          reminder.retireReminderHistoryBeforeLogout,
      restoreAccountData: ({afterBackupImport = false}) async {
        reminder.resetAccountMemoryState();
        await reminder.restorePrivacyStage(
          onPrivacyCleanupWarning: session.addRecoveryWarning,
        );
        await reminder.restoreReminderSettingsStage();
        await reminder.restoreBackgroundCheckSettingsStage();
        return true;
      },
      resetAccountMemoryState: reminder.resetAccountMemoryState,
      afterSessionRestored: reminder.reconcileBackgroundControls,
      cancelPrivateNotifications: () => reminder.cancelPrivateNotifications(),
      clearWidgetForAccountTransition: reminder.clearWidgetForAccountTransition,
      onLoginStarting: reminder.handleLoginStarting,
      afterLoginCommitted: reminder.reconcileBackgroundControls,
      afterAssignmentsChanged: ({updateWidget = true}) =>
          reminder.afterAssignmentsChanged(updateWidget: updateWidget),
      markReminderMutationPending: reminder.markReminderMutationPending,
      onLogoutImmediateReset: reminder.handleLogoutImmediateReset,
      recordFailedNativeLogoutCleanup: reminder.recordFailedNativeLogoutCleanup,
      markPrivacyCleanupPending: reminder.markPrivacyCleanupPending,
      hasPendingNativeCleanupAccounts: () =>
          reminder.hasPendingNativeCleanupAccounts,
      reconcileBackgroundControls: reminder.reconcileBackgroundControls,
    ),
  );
  return (
    queue: queue,
    session: session,
    reminder: reminder,
    repo: repo,
    directWrites: directWrites,
    deviceSettings: deviceSettings,
    notifications: notifications,
    gateway: gateway,
  );
}

void main() {
  group('ReminderController standalone domain behaviors (C3.3)', () {
    test(
      'saves normalized offset rules, switches deadline channels & night breakthrough, and maps unknown channels to ReminderUnknownDeadlineChannelError',
      () async {
        TestStorageSeeder.empty();
        final assignments = <Assignment>[_homework('1')];
        final h = _assembleStandaloneReminder(
          readCourseAssignments: () => assignments,
        );
        addTearDown(() {
          h.reminder.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        // 1. Offset rule normalization, persistence, and plugin reschedule.
        final savedRule = await h.reminder.saveReminderRule(<int>[60, 15, 60]);
        expect(savedRule, isTrue);
        expect(h.reminder.reminderOffsetsMinutes, <int>[60, 15]);
        expect(h.reminder.settings.reminderOffsetsMinutes, <int>[60, 15]);
        expect(await h.directWrites.loadOffsetsMinutes(), <int>[60, 15]);
        expect(h.notifications.rescheduledOffsets.last, <int>[60, 15]);

        // 2. Unknown deadline channel produces typed error with exact baseline copy.
        final savedUnknown = await h.reminder.saveDeadlineChannelId(
          'unknown_channel_v99',
        );
        expect(savedUnknown, isFalse);
        expect(h.reminder.error, isA<ReminderUnknownDeadlineChannelError>());
        expect(h.reminder.errorMessage, '未知的截止提醒通知渠道');
        expect(h.reminder.settings.errorMessage, '未知的截止提醒通知渠道');
        expect(
          h.reminder.activeDeadlineChannelId,
          DeadlineChannelIds.assignmentV3,
        );

        // 3. Valid channel switch clears error, persists per account, and updates notification service.
        final savedV2 = await h.reminder.saveDeadlineChannelId(
          DeadlineChannelIds.assignmentV2,
        );
        expect(savedV2, isTrue);
        expect(h.reminder.error, isNull);
        expect(h.reminder.settings.error, isNull);
        expect(h.reminder.isUsingV2DeadlineChannel, isTrue);
        expect(h.reminder.settings.isUsingV2DeadlineChannel, isTrue);
        expect(
          h.notifications.activeDeadlineChannelId,
          DeadlineChannelIds.assignmentV2,
        );
        expect(
          await h.repo.loadDeadlineChannelId('student-a'),
          DeadlineChannelIds.assignmentV2,
        );

        // 4. Urgent night breakthrough persists and updates notification service.
        expect(
          await h.reminder.saveAllowUrgentDeadlineNightBreakthrough(true),
          isTrue,
        );
        expect(h.reminder.allowUrgentDeadlineNightBreakthrough, isTrue);
        expect(
          h.reminder.settings.allowUrgentDeadlineNightBreakthrough,
          isTrue,
        );
        expect(h.notifications.allowUrgentNightBreakthrough, isTrue);
        expect(
          await h.repo.loadAllowUrgentNightBreakthrough('student-a'),
          isTrue,
        );
      },
    );

    test(
      'enforces optimistic concurrency expectedMutationVersion on applyPlan and fails closed with ReminderBackgroundControlsUnconfirmedError when controls reject',
      () async {
        TestStorageSeeder.empty();
        final assignments = <Assignment>[_homework('1')];
        final h = _assembleStandaloneReminder(
          nativeDelivery: true,
          readCourseAssignments: () => assignments,
        );
        addTearDown(() {
          h.reminder.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        h.gateway.mutationVersion = 41;
        h.gateway.appliedPlans.clear();
        h.gateway.recordedExpectedMutationVersions.clear();

        // markPendingUpdate bumps 41 -> 42; loadPlanState reads 42; applyPlan commits with expectedMutationVersion == 42.
        expect(await h.reminder.saveReminderRule(<int>[45]), isTrue);
        expect(h.gateway.appliedPlans, hasLength(1));
        expect(h.gateway.recordedExpectedMutationVersions, <int>[42]);

        // Fail-closed control write: saving background check fails with typed error and skips plan publication.
        h.gateway.failUpdateSettings = true;
        h.gateway.appliedPlans.clear();
        final savedBg = await h.reminder.saveBackgroundCheckEnabled(false);
        expect(savedBg, isFalse);
        expect(
          h.reminder.error,
          isA<ReminderBackgroundControlsUnconfirmedError>(),
        );
        expect(h.reminder.errorMessage, '设置已保存，但后台提醒设置未确认，请重试');

        await h.reminder.afterAssignmentsChanged();
        expect(
          h.gateway.appliedPlans,
          isEmpty,
          reason:
              'Native reminder plan must not be applied when background controls were not confirmed',
        );
        expect(h.reminder.health.serviceWarnings.single, contains('后台提醒设置未确认'));
      },
    );

    test(
      'surfaces exact baseline privacy errors for incomplete cleanup rollback and partial post-save reschedule warnings',
      () async {
        TestStorageSeeder.empty();
        var campusCancelled = 0;
        var notebook = StudyNotebook(
          entries: <ManualEntry>[
            ManualEntry(
              id: 'm-1',
              title: '复盘提醒',
              kind: 'todo',
              at: DateTime.utc(2026, 12, 9, 9),
              remind: true,
            ),
          ],
        );
        final h = _assembleStandaloneReminder(
          readNotebook: () => notebook,
          cancelCampusDetails: () async {
            campusCancelled++;
          },
        );
        addTearDown(() {
          h.reminder.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();
        expect(h.reminder.notificationDetails, isFalse);
        await h.reminder.saveNotificationDetails(true);
        expect(h.reminder.notificationDetails, isTrue);

        // 1. Cleanup failure rolls back showDetails to true and sets ReminderPrivacyCleanupIncompleteError.
        h.notifications.onCancelPrivateSchedules = () {
          throw StateError('模拟清理失败');
        };
        await h.reminder.saveNotificationDetails(false);
        expect(h.reminder.notificationDetails, isTrue);
        expect(h.reminder.notificationPrivacyPending, isTrue);
        expect(h.reminder.error, isA<ReminderPrivacyCleanupIncompleteError>());
        expect(h.reminder.errorMessage, '旧提醒未能清理，通知详情尚未关闭，请在提醒体检重试');

        // 2. Cleanup succeeds (campus revision increments), persistence succeeds, but manual reschedule emits warning.
        final revisionBefore = h.reminder.campusPrivacyCleanupRevision;
        final campusBefore = campusCancelled;
        h.notifications.onCancelPrivateSchedules = null;
        h.notifications.manualWarningToEmit = '系统精确闹钟受限';
        await h.reminder.saveNotificationDetails(false);
        expect(campusCancelled, campusBefore + 1);
        expect(h.reminder.campusPrivacyCleanupRevision, revisionBefore + 1);
        expect(h.reminder.notificationDetails, isFalse);
        expect(h.reminder.notificationPrivacyPending, isFalse);
        expect(h.reminder.error, isA<ReminderPrivacySavedPartialUpdateError>());
        expect(h.reminder.errorMessage, '隐私设置已保存，部分旧提醒未更新，请在提醒体检重试');
        expect(h.reminder.health.serviceWarnings, contains('个人日程：系统精确闹钟受限'));
        expect(h.reminder.health.manualSaveWarnings, contains('个人日程：系统精确闹钟受限'));
      },
    );

    test(
      'caller mutating its own input lists does not affect published snapshots or persistence; mutating published snapshot lists throws UnsupportedError; equality/hashCode match structurally',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneReminder();
        addTearDown(() {
          h.reminder.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        final observedSettings = <ReminderSettingsView>[];
        final observedHealth = <ReminderHealthView>[];
        h.reminder.settingsListenable.addListener(() {
          observedSettings.add(h.reminder.settingsListenable.value);
        });
        h.reminder.healthListenable.addListener(() {
          observedHealth.add(h.reminder.healthListenable.value);
        });

        final callerOffsets = <int>[180, 30];
        expect(await h.reminder.saveReminderRule(callerOffsets), isTrue);
        h.reminder.addServiceWarning('测试服务告警');

        // Caller freely mutates its own list outside try/catch.
        callerOffsets.clear();
        callerOffsets.add(999);

        expect(h.reminder.reminderOffsetsMinutes, <int>[180, 30]);
        expect(h.reminder.settings.reminderOffsetsMinutes, <int>[180, 30]);
        expect(observedSettings.last.reminderOffsetsMinutes, <int>[180, 30]);
        expect(await h.directWrites.loadOffsetsMinutes(), <int>[180, 30]);

        // Direct construction of views also defensively copies & freezes caller lists.
        final rawViewOffsets = <int>[90, 15];
        final rawService = <String>['s1'];
        final rawManual = <String>['m1'];
        final constructedSettings = ReminderSettingsView(
          reminderOffsetsMinutes: rawViewOffsets,
        );
        final constructedHealth = ReminderHealthView(
          serviceWarnings: rawService,
          manualSaveWarnings: rawManual,
        );
        rawViewOffsets.clear();
        rawService.clear();
        rawManual.add('tampered');
        expect(constructedSettings.reminderOffsetsMinutes, <int>[90, 15]);
        expect(constructedHealth.serviceWarnings, <String>['s1']);
        expect(constructedHealth.manualSaveWarnings, <String>['m1']);

        // Attempting to mutate any published snapshot list throws UnsupportedError.
        expect(
          () => h.reminder.reminderOffsetsMinutes.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => h.reminder.settings.reminderOffsetsMinutes.add(5),
          throwsUnsupportedError,
        );
        expect(
          () => observedHealth.last.serviceWarnings.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => constructedHealth.manualSaveWarnings.add('bad'),
          throwsUnsupportedError,
        );

        // Structural equality & hashCode across distinct List and BackgroundCheckSettings instances.
        final sA = ReminderSettingsView(
          reminderOffsetsMinutes: <int>[180, 30],
          backgroundCheckSettings: const BackgroundCheckSettings(
            enabled: true,
            intervalMinutes: 60,
            notificationListenerEnabled: true,
            newAssignmentReminderEnabled: false,
            migratedFromLegacy: true,
          ),
        );
        final sB = ReminderSettingsView(
          reminderOffsetsMinutes: <int>[180, 30],
          backgroundCheckSettings: const BackgroundCheckSettings(
            enabled: true,
            intervalMinutes: 60,
            notificationListenerEnabled: true,
            newAssignmentReminderEnabled: false,
            migratedFromLegacy: true,
          ),
        );
        final sDiff = ReminderSettingsView(
          reminderOffsetsMinutes: <int>[30, 180],
          backgroundCheckSettings: sA.backgroundCheckSettings,
        );
        expect(sA, equals(sB));
        expect(sA.hashCode, equals(sB.hashCode));
        expect(sA, isNot(equals(sDiff)));

        final hA = ReminderHealthView(
          backgroundWarning: 'bg',
          serviceWarnings: <String>['w1', 'w2'],
          manualSaveWarnings: <String>['m1'],
          reminderHistoryReady: true,
          reminderHistoryGeneration: 3,
        );
        final hB = ReminderHealthView(
          backgroundWarning: 'bg',
          serviceWarnings: <String>['w1', 'w2'],
          manualSaveWarnings: <String>['m1'],
          reminderHistoryReady: true,
          reminderHistoryGeneration: 3,
        );
        expect(hA, equals(hB));
        expect(hA.hashCode, equals(hB.hashCode));
      },
    );

    test(
      'isolates errors across account logout/switch and rejects late in-flight awaits from previous session epoch',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneReminder();
        addTearDown(() {
          h.reminder.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        // 1. Reminder error on Account A is cleared immediately upon logout and does not leak to Account B.
        expect(await h.reminder.saveDeadlineChannelId('invalid'), isFalse);
        expect(h.reminder.error, isA<ReminderUnknownDeadlineChannelError>());
        expect(h.reminder.settings.error, isNotNull);

        await h.session.logout();
        expect(h.reminder.error, isNull);
        expect(h.reminder.settings.error, isNull);

        await h.session.loginChaoxing(
          account: 'student-b',
          password: 'pw',
          agreementAccepted: true,
        );
        expect(h.reminder.error, isNull);
        expect(h.reminder.settings.error, isNull);

        // 2. Pause an in-flight saveReminderRule for student-b, rotate epoch via logout, then release late save.
        h.directWrites.saveOffsetsStarted = Completer<void>();
        h.directWrites.saveOffsetsGate = Completer<void>();
        final inFlightRule = h.reminder.saveReminderRule(<int>[15]);
        await h.directWrites.saveOffsetsStarted!.future;

        final logoutFuture = h.session.logout();
        h.directWrites.saveOffsetsGate!.complete();
        expect(await inFlightRule, isFalse);
        await logoutFuture;

        expect(
          h.reminder.reminderOffsetsMinutes,
          ReminderRulePolicy.defaultOffsetsMinutes,
          reason:
              'Late in-flight reminder write after session rotation must not mutate reset memory',
        );
        expect(h.reminder.error, isNull);
      },
    );
  });

  group('AssignmentStore facade error slot source == 3 isolation (C3.3)', () {
    test(
      'cold-start notificationClickMissingV1 (source == 1) survives reminder memory reset, and reminder errors (source == 3) stay isolated from sync resets and pinSaveError',
      () async {
        const missingCopy = '该提醒对应的课业已不存在';
        TestStorageSeeder.seed(
          autoSyncIntervalMinutes: 0,
          extra: const <String, Object>{
            StorageKeyRegistry.notificationClickMissingV1: missingCopy,
          },
        );
        final repository = _FailingPinRepository(
          clock: () => DateTime(2026, 12, 8, 12),
        );
        await repository.activateAccount('student-a');
        final homework = _homework('9', title: '计网实验');
        await repository.mergeAndSave(<Assignment>[homework]);
        final client = _StubChaoxingClient(
          clock: () => DateTime(2026, 12, 8, 12),
        );
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(),
          widgetSnapshotService: FakeWidgetSnapshotService(),
          repository: repository,
          chaoxingClient: client,
          manageBackgroundSchedule: true,
          clock: () => DateTime(2026, 12, 8, 12),
        );
        addTearDown(store.dispose);

        await store.restoreSession();

        // 1. Cold-start click-missing message was consumed once and NOT wiped by _reminderController.resetAccountMemoryState().
        expect(
          await const NativeSharedPrefsAdapter()
              .consumeNotificationClickMissingMessage(),
          isNull,
        );
        expect(store.home.operationError, missingCopy);
        expect(store.home.error, missingCopy);

        // 2. Pin save failure populates pinSaveError without erasing operationError; reminder error sets source == 3 without erasing pinSaveError.
        repository.failPinSaves = true;
        expect(await store.home.togglePin(homework), isFalse);
        expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
        expect(store.home.operationError, missingCopy);

        expect(
          await store.reminders.saveDeadlineChannelId('bad_channel'),
          isFalse,
        );
        expect(
          store.reminderController.error,
          isA<ReminderUnknownDeadlineChannelError>(),
        );
        expect(store.home.operationError, '未知的截止提醒通知渠道');
        expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

        // 3. Resetting sync controller memory (source == 2) does NOT clear source == 3 reminder error.
        store.syncController.resetAccountMemoryState();
        expect(store.home.operationError, '未知的截止提醒通知渠道');

        // 4. Saving a valid channel clears source == 3 while keeping pinSaveError intact until logout.
        expect(
          await store.reminders.saveDeadlineChannelId(
            DeadlineChannelIds.assignmentV2,
          ),
          isTrue,
        );
        expect(store.home.operationError, isNull);
        expect(store.reminderController.error, isNull);
        expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

        await store.session.logout();
        expect(store.home.pinSaveError, isNull);
        expect(store.home.operationError, isNull);
        expect(store.reminderController.error, isNull);
      },
    );
  });
}
