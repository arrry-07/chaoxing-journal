import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/domain/personal/personal_controller.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_personal_state_direct_writes_repository.dart';

import '../../support/test_assembler.dart';

Assignment _homework(String workId, {String title = '编译原理作业'}) => Assignment(
  id: 'cx:work:501:602:$workId',
  courseName: '编译原理',
  title: title,
  deadlineAt: DateTime.utc(2026, 12, 22, 12),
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
}

class _ControllablePersonalRepo extends LocalAssignmentRepository {
  _ControllablePersonalRepo({super.clock});

  bool failPinSaves = false;
  bool failFilterSaves = false;
  int pinSaveCalls = 0;

  @override
  Future<void> savePinnedAssignments(
    PinnedAssignments pins,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    pinSaveCalls++;
    if (failPinSaves) {
      throw const LocalStorageWriteException('模拟置顶写盘失败');
    }
    await super.savePinnedAssignments(pins, account, canCommit: canCommit);
  }

  @override
  Future<void> saveHomeFilters(HomeFilters filters, String account) async {
    if (failFilterSaves) {
      throw const LocalStorageWriteException('筛选设置保存失败');
    }
    await super.saveHomeFilters(filters, account);
  }
}

class _ControllableDeviceSettings extends SharedPrefsDeviceSettingsRepository {
  _ControllableDeviceSettings({super.repository});

  Completer<void>? saveDisplayStarted;
  Completer<void>? saveDisplayRelease;

  @override
  Future<DisplayPreferencesSaveResult> saveDisplayPreferences(
    DisplayPreferences preferences,
  ) async {
    if (saveDisplayStarted != null && !saveDisplayStarted!.isCompleted) {
      saveDisplayStarted!.complete();
    }
    if (saveDisplayRelease != null) {
      await saveDisplayRelease!.future;
    }
    return super.saveDisplayPreferences(preferences);
  }
}

void main() {
  group('DisplayPreferencesController & PersonalController standalone (C3.4)', () {
    test(
      'DisplayPreferencesController serializes writes on independent _displayWrites queue without toggling global SerialOperationQueue.isBusy and syncs widget range/theme',
      () async {
        TestStorageSeeder.empty();
        DateTime clock() => DateTime.utc(2026, 12, 8, 10);
        final queue = SerialOperationQueue();
        final repo = _ControllablePersonalRepo(clock: clock);
        final device = _ControllableDeviceSettings(repository: repo);
        final widgetFake = FakeWidgetSnapshotService();
        final session = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          accountSessionRepository: repo,
          chaoxingClient: _StubChaoxingClient(clock: clock),
          widgetSnapshotService: widgetFake,
          clock: clock,
          operationQueue: queue,
        );
        JournalThemeMode? syncedTheme;
        final displayCtrl =
            JournalTestHarness.createDisplayPreferencesController(
              session: session,
              deviceSettings: device,
              widgetSnapshotService: widgetFake,
              clock: clock,
              hooks: DisplayPreferencesCollaborationHooks(
                readCourseAssignments: () => <Assignment>[_homework('1')],
                syncWidgetThemeOnDisplayChange:
                    (mode, {required isCurrentTheme}) async {
                      if (isCurrentTheme()) syncedTheme = mode;
                      return null;
                    },
              ),
            );
        addTearDown(() {
          displayCtrl.dispose();
          session.dispose();
          queue.dispose();
        });
        await repo.activateAccount('student-a');
        await session.restoreSession();

        var sawBusy = false;
        queue.isBusyListenable.addListener(() {
          if (queue.isBusy) sawBusy = true;
        });

        device.saveDisplayStarted = Completer<void>();
        device.saveDisplayRelease = Completer<void>();
        final nextPrefs = DisplayPreferences(
          compact: true,
          widgetRange: WidgetRange.week,
          themeMode: JournalThemeMode.dark,
        );
        final saveFuture = displayCtrl.saveDisplay(nextPrefs);
        await device.saveDisplayStarted!.future;
        expect(
          sawBusy,
          isFalse,
          reason:
              'DisplayPreferencesController must keep its own _displayWrites queue separate from SerialOperationQueue.isBusy (P3-1)',
        );
        expect(displayCtrl.displayListenable.value.compact, isTrue);

        device.saveDisplayRelease!.complete();
        expect(await saveFuture, isNull);
        expect(syncedTheme, JournalThemeMode.dark);
        expect(widgetFake.saveCount, 1);

        // Non-const structural equality on DisplayPreferences.
        final dA = DisplayPreferences(
          compact: bool.parse('true'),
          widgetRange: WidgetRange.week,
          themeMode: JournalThemeMode.dark,
        );
        final dB = DisplayPreferences(
          compact: true,
          widgetRange: WidgetRange.values.firstWhere((r) => r.name == 'week'),
          themeMode: JournalThemeMode.dark,
        );
        expect(identical(dA, dB), isFalse);
        expect(dA, equals(dB));
        expect(dA.hashCode, equals(dB.hashCode));
      },
    );

    test(
      'enforces optimistic pin queue, isolated pinSaveError, _prunePins recovery/damage fence, and 500-entry PersonalManualEntryLimitReachedError',
      () async {
        TestStorageSeeder.empty();
        DateTime clock() => DateTime.utc(2026, 12, 8, 10);
        final queue = SerialOperationQueue();
        final repo = _ControllablePersonalRepo(clock: clock);
        final direct = SharedPrefsPersonalStateDirectWritesRepository(
          repository: repo,
        );
        final hw = _homework('7');
        final visibleAssignments = <Assignment>[hw];
        final session = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          accountSessionRepository: repo,
          chaoxingClient: _StubChaoxingClient(clock: clock),
          clock: clock,
          operationQueue: queue,
        );
        final personal = JournalTestHarness.createPersonalController(
          session: session,
          personalStateRepository: repo,
          personalStateDirectWrites: direct,
          courseworkRepository: repo,
          accountSessionRepository: repo,
          clock: clock,
          operationQueue: queue,
          hooks: PersonalCollaborationHooks(
            readVisibleRawAssignments: () => visibleAssignments,
            readVisibleAssignments: () => visibleAssignments,
          ),
        );
        session.bindHooks(
          SessionCollaborationHooks(
            restoreAccountData: ({afterBackupImport = false}) async {
              personal.resetAccountMemoryState();
              await personal.restorePinnedAssignmentsStage();
              await personal.restoreNotebookStage();
              return true;
            },
            resetAccountMemoryState: personal.resetAccountMemoryState,
            onLogoutImmediateReset: personal.handleLogoutImmediateReset,
          ),
        );
        addTearDown(() {
          personal.dispose();
          session.dispose();
          queue.dispose();
        });
        await repo.activateAccount('student-a');
        await session.restoreSession();

        // 1. Successful pin toggle, then pin save failure sets pinSaveError without touching general PersonalController.error.
        expect(await personal.togglePin(hw), isTrue);
        expect(personal.isPinned(hw), isTrue);
        expect(personal.pinSaveError, isNull);

        repo.failPinSaves = true;
        expect(await personal.togglePin(hw), isFalse);
        expect(personal.pinSaveError, const PersonalPinSaveError());
        expect(personal.pinSaveErrorMessage, '置顶更改未保存，请稍后重试');
        expect(personal.error, isNull);
        expect(
          personal.isPinned(hw),
          isTrue,
          reason:
              'Failed unpin must roll back optimistic intent to committed _pinned',
        );

        // 2. _prunePins fence: when recoveryWarning != null or journalRestoreFailed == true, prunePins performs ZERO saves and retains existing pins!
        repo.failPinSaves = false;
        final savesBeforeFence = repo.pinSaveCalls;
        visibleAssignments.clear(); // hw would be pruned if not fenced!
        // Mark hw completed in local coursework state or test recoveryWarning fence directly with a deleted manual pin:
        await personal.saveNotebook(
          (nb) => nb.withEntries(<ManualEntry>[
            ManualEntry(id: 'm-pin', title: '置顶手记', kind: 'todo'),
          ]),
          session.epoch,
        );
        expect(
          await personal.toggleManualPin(personal.notebook.entries.single),
          isTrue,
        );
        await personal.saveNotebook(
          (nb) => nb.withEntries(const <ManualEntry>[]),
          session.epoch,
        );
        // Set recoveryWarning fence and attempt explicit prunePins on another pinned manual key:
        final pinnedBefore = personal.committedPins;
        await personal.saveNotebook(
          (nb) => nb.withEntries(<ManualEntry>[
            ManualEntry(id: 'm-fenced', title: '受保护置顶', kind: 'todo'),
          ]),
          session.epoch,
        );
        expect(
          await personal.toggleManualPin(personal.notebook.entries.single),
          isTrue,
        );
        // Simulate damaged journal / recovery warning before pruning:
        session.setJournalRestoreFailed(true);
        final savesAtDamage = repo.pinSaveCalls;
        await personal.prunePins(knownRemovedManual: <String>{'m-fenced'});
        expect(repo.pinSaveCalls, savesAtDamage);
        expect(personal.committedPins.keys, contains('manual:m-fenced'));
        expect(pinnedBefore, isNot(equals(personal.committedPins)));
        session.setJournalRestoreFailed(false);

        repo.recoveryWarning = '模拟恢复告警围栏';
        await personal.prunePins(knownRemovedManual: <String>{'m-fenced'});
        expect(repo.pinSaveCalls, savesAtDamage);
        expect(personal.committedPins.keys, contains('manual:m-fenced'));
        repo.recoveryWarning = null;
        expect(savesBeforeFence, lessThan(repo.pinSaveCalls));

        // 3. 500 manual-entry limit surfaces PersonalManualEntryLimitReachedError with exact baseline copy.
        final fullEntries = List<ManualEntry>.generate(
          500,
          (i) => ManualEntry(id: 'm-cap-$i', title: '条目$i', kind: 'todo'),
        );
        expect(
          await personal.saveNotebook(
            (nb) => nb.withEntries(fullEntries),
            session.epoch,
          ),
          isTrue,
        );
        final notice = CourseNotice(
          id: 'cx:notice:${'a' * 64}',
          courseName: '编译原理',
          title: '补交提醒',
          lastSyncedAt: DateTime.utc(2026, 12, 8, 9),
        );
        final created = await personal.createReminderFromNotice(
          notice,
          remindAt: DateTime.utc(2026, 12, 9, 10),
        );
        expect(created, isNull);
        expect(personal.error, const PersonalManualEntryLimitReachedError());
        expect(personal.errorMessage, '待办已达 500 条上限，请清理后再添加');
      },
    );

    test(
      'caller mutating its own input collections does not affect published PersonalStateView or persistence; mutating published snapshot collections throws UnsupportedError; non-const structural equality holds',
      () async {
        TestStorageSeeder.empty();
        final callerSteps = <PersonalStep>[
          PersonalStep('步骤一', done: bool.parse('false')),
        ];
        final callerAttachments = <ManualAttachment>[
          ManualAttachment(
            id: 'att-1',
            kind: ManualAttachment.kindFile,
            name: 'notes.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 1024,
            relativePath: 'manual_attachments/notes.pdf',
            addedAt: DateTime.utc(2026, 12, 8, 8),
          ),
        ];
        final callerAck = <String>{'chg-1', 'chg-2'};
        final callerUnfollowed = <String>{'101:201', '102:202'};

        final viewA = PersonalStateView(
          personal: PersonalWorkspace(
            work: <String, PersonalWork>{
              'w1': PersonalWork(note: '笔记', steps: callerSteps),
              'w2': PersonalWork(note: '笔记二'),
            },
          ),
          notebook: StudyNotebook(
            entries: <ManualEntry>[
              ManualEntry(
                id: 'm-1',
                title: '整理提纲',
                kind: 'todo',
                attachments: callerAttachments,
              ),
            ],
          ),
          homeFilters: HomeFilters(query: String.fromCharCodes('实验'.codeUnits)),
          acknowledgedDeadlineChangeIds: callerAck,
          unfollowedCourseKeys: callerUnfollowed,
          courseworkState: LocalCourseworkState(
            entries: <String, LocalCourseworkEntry>{
              'cx:work:1:1:1': LocalCourseworkEntry(locallyCompleted: true),
              'cx:work:1:1:2': LocalCourseworkEntry(locallyCompleted: true),
            },
          ),
          courseTermPreferences: CourseTermPreferences(
            entries: <String, CourseTermOverride>{
              '101:201': CourseTermOverride(
                archiveMode: CourseArchiveMode.archived,
              ),
              '102:202': CourseTermOverride(blockMode: CourseBlockMode.blocked),
            },
          ),
        );

        // Caller mutates its own lists/sets outside try/catch:
        callerSteps.clear();
        callerAttachments.clear();
        callerAck.add('chg-tampered');
        callerUnfollowed.clear();

        expect(viewA.personal.work['w1']!.steps, hasLength(1));
        expect(viewA.notebook.entries.single.attachments, hasLength(1));
        expect(viewA.acknowledgedDeadlineChangeIds, <String>{'chg-1', 'chg-2'});
        expect(viewA.unfollowedCourseKeys, <String>{'101:201', '102:202'});

        // Mutating published snapshot collections throws UnsupportedError:
        expect(
          () => viewA.personal.work['w1']!.steps.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => viewA.notebook.entries.single.attachments.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => viewA.acknowledgedDeadlineChangeIds.add('x'),
          throwsUnsupportedError,
        );
        expect(
          () => viewA.unfollowedCourseKeys.remove('101:201'),
          throwsUnsupportedError,
        );

        // Non-const distinct instance with reversed Map & Set insertion order matches structurally on == and hashCode!
        final viewB = PersonalStateView(
          personal: PersonalWorkspace(
            work: <String, PersonalWork>{
              'w2': PersonalWork(note: '笔记二'),
              'w1': PersonalWork(
                note: '笔记',
                steps: <PersonalStep>[PersonalStep('步骤一', done: false)],
              ),
            },
          ),
          notebook: StudyNotebook(
            entries: <ManualEntry>[
              ManualEntry(
                id: 'm-1',
                title: '整理提纲',
                kind: 'todo',
                attachments: <ManualAttachment>[
                  ManualAttachment(
                    id: 'att-1',
                    kind: ManualAttachment.kindFile,
                    name: 'notes.pdf',
                    mimeType: 'application/pdf',
                    sizeBytes: 1024,
                    relativePath: 'manual_attachments/notes.pdf',
                    addedAt: DateTime.utc(2026, 12, 8, 8),
                  ),
                ],
              ),
            ],
          ),
          homeFilters: HomeFilters(query: '实验'),
          acknowledgedDeadlineChangeIds: <String>{'chg-2', 'chg-1'},
          unfollowedCourseKeys: <String>{'102:202', '101:201'},
          courseworkState: LocalCourseworkState(
            entries: <String, LocalCourseworkEntry>{
              'cx:work:1:1:2': LocalCourseworkEntry(locallyCompleted: true),
              'cx:work:1:1:1': LocalCourseworkEntry(locallyCompleted: true),
            },
          ),
          courseTermPreferences: CourseTermPreferences(
            entries: <String, CourseTermOverride>{
              '102:202': CourseTermOverride(blockMode: CourseBlockMode.blocked),
              '101:201': CourseTermOverride(
                archiveMode: CourseArchiveMode.archived,
              ),
            },
          ),
        );
        expect(identical(viewA, viewB), isFalse);
        expect(viewA, equals(viewB));
        expect(viewA.hashCode, equals(viewB.hashCode));
      },
    );
  });

  group('AssignmentStore facade error slot source == 4 isolation (C3.4)', () {
    test(
      'preserves cold-start source == 1 notice across personal resets, isolates source == 3 <-> source == 4 bidirectionally, keeps pinSaveError independent, and clears all on logout',
      () async {
        const missingCopy = '该提醒对应的课业已不存在';
        TestStorageSeeder.seed(
          autoSyncIntervalMinutes: 0,
          extra: const <String, Object>{
            StorageKeyRegistry.notificationClickMissingV1: missingCopy,
          },
        );
        final repo = _ControllablePersonalRepo(
          clock: () => DateTime(2026, 12, 8, 12),
        );
        await repo.activateAccount('student-a');
        final homework = _homework('11', title: '体系结构实验');
        await repo.mergeAndSave(<Assignment>[homework]);
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          repository: repo,
          chaoxingClient: _StubChaoxingClient(
            clock: () => DateTime(2026, 12, 8, 12),
          ),
          clock: () => DateTime(2026, 12, 8, 12),
        );
        addTearDown(store.dispose);

        await store.restoreSession();

        // 1. Cold-start notice (source == 1) survives PersonalController.resetAccountMemoryState() and successful saveHomeFilters!
        expect(store.home.operationError, missingCopy);
        expect(
          await store.home.saveHomeFilters(
            HomeFilters(query: '体系结构'),
            store.session.accountEpoch,
          ),
          isTrue,
        );
        expect(
          store.home.operationError,
          missingCopy,
          reason:
              'Successful saveHomeFilters clears source == 4 only and must not wipe cold-start source == 1 notice',
        );

        // 2. Pin save error populates pinSaveError without erasing source == 1; personal filter save failure switches facade to source == 4 while keeping pinSaveError.
        repo.failPinSaves = true;
        expect(await store.home.togglePin(homework), isFalse);
        expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');
        expect(store.home.operationError, missingCopy);

        repo.failFilterSaves = true;
        expect(
          await store.home.saveHomeFilters(
            const HomeFilters(),
            store.session.accountEpoch,
          ),
          isFalse,
        );
        expect(store.home.operationError, '筛选设置保存失败');
        expect(store.home.pinSaveError, '置顶更改未保存，请稍后重试');

        // 3. Bidirectional isolation: resetting reminder/sync does NOT clear source == 4, and resetting personal does NOT clear source == 3!
        store.reminderController.resetAccountMemoryState();
        store.syncController.resetAccountMemoryState();
        expect(store.home.operationError, '筛选设置保存失败');

        expect(
          await store.reminders.saveDeadlineChannelId('invalid_ch'),
          isFalse,
        );
        expect(
          store.reminderController.error,
          const ReminderUnknownDeadlineChannelError(),
        );
        expect(store.home.operationError, '未知的截止提醒通知渠道');
        store.personalController.clearError();
        expect(
          store.home.operationError,
          '未知的截止提醒通知渠道',
          reason:
              'Clearing personal error (source == 4) must not wipe active reminder error (source == 3)',
        );

        // 4. Logout clears personal error, reminder error, and pinSaveError.
        await store.session.logout();
        expect(store.home.operationError, isNull);
        expect(store.home.pinSaveError, isNull);
        expect(store.personalController.error, isNull);
        expect(store.personalController.pinSaveError, isNull);
      },
    );
  });

  group('DisplayPreferencesController reentrant save ordering (C3.4 R2)', () {
    test(
      'synchronous displayListenable listener calling saveDisplay(dark) during saveDisplay(light) persists dark on disk and in memory',
      () async {
        TestStorageSeeder.empty();
        final repo = LocalAssignmentRepository(
          clock: () => DateTime(2026, 12, 8, 12),
        );
        addTearDown(repo.dispose);
        final deviceRepo = SharedPrefsDeviceSettingsRepository(
          repository: repo,
        );
        final session = JournalTestHarness.createSessionController(
          sessionStore: FakeSecureSessionStore(),
          accountSessionRepository: repo,
        );
        addTearDown(session.dispose);
        final controller =
            JournalTestHarness.createDisplayPreferencesController(
              session: session,
              deviceSettings: deviceRepo,
            );
        addTearDown(controller.dispose);

        Future<String?>? innerSave;
        controller.displayListenable.addListener(() {
          if (innerSave == null &&
              controller.displayListenable.value.themeMode ==
                  JournalThemeMode.light) {
            innerSave = controller.saveDisplay(
              const DisplayPreferences(themeMode: JournalThemeMode.dark),
            );
          }
        });

        final outerError = await controller.saveDisplay(
          const DisplayPreferences(themeMode: JournalThemeMode.light),
        );
        expect(innerSave, isNotNull);
        final innerError = await innerSave!;

        expect(outerError, isNull);
        expect(innerError, isNull);
        expect(controller.display.themeMode, JournalThemeMode.dark);
        expect(
          controller.displayListenable.value.themeMode,
          JournalThemeMode.dark,
        );
        final reloaded = await deviceRepo.loadDisplayPreferences();
        expect(reloaded.themeMode, JournalThemeMode.dark);
      },
    );

    test(
      'synchronous JournalControllers display.displayListenable listener calling saveDisplay(dark) during saveDisplay(light) persists dark on disk and in memory',
      () async {
        TestStorageSeeder.empty();
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(),
          clock: () => DateTime(2026, 12, 8, 12),
        );
        addTearDown(store.dispose);

        Future<String?>? innerSave;
        store.display.displayListenable.addListener(() {
          if (innerSave == null &&
              store.display.display.themeMode == JournalThemeMode.light) {
            innerSave = store.display.saveDisplay(
              const DisplayPreferences(themeMode: JournalThemeMode.dark),
            );
          }
        });

        final outerError = await store.display.saveDisplay(
          const DisplayPreferences(themeMode: JournalThemeMode.light),
        );
        expect(innerSave, isNotNull);
        final innerError = await innerSave!;

        expect(outerError, isNull);
        expect(innerError, isNull);
        expect(store.display.display.themeMode, JournalThemeMode.dark);
        final reloaded = await store.displayPreferencesController.deviceSettings
            .loadDisplayPreferences();
        expect(reloaded.themeMode, JournalThemeMode.dark);
      },
    );
  });
}
