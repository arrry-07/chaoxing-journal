// Runtime storage-key registration guarantee suite.
//
// Complements `StorageKeyRegistry` companion debug `assert`s (`packages/journal_data`)
// and the static literal/import guard (`test/guards/architecture_guard_test.dart`)
// by exercising representative public write and corruption-recovery entrypoints
// across the production `SharedPreferences`-backed repositories and asserting
// at each sampling checkpoint that every physical key currently present in
// `SharedPreferences.getKeys()` belongs to the expanded `StorageKeyRegistry.allSpecs`
// inventory (fixed/companion slot or non-empty suffix under one of the 4
// registered `dynamicMapPrefix` entries).
//
// Covered write paths in this file:
// 1. Damaged `course_refs` single-backup recovery via `loadCourses()` (the
//    limited re-acceptance counterexample) and all 10 `singleAndHistoryBackups`
//    damaged-slot single + history recovery paths (`chaoxing_journal_v2`,
//    `journal_account_switch` + `journal_account_switch_recovery_owner`,
//    `notebook_v1`, `personal_workspace_v1`, `pinned_assignments_v2`,
//    `local_coursework_state_v1`, `course_notices_v1`, `course_chapters_v1`,
//    `course_term_preferences_v1`, `acknowledged_deadline_changes_v1`).
// 2. `LocalAssignmentRepository` class-A public write paths: account activation,
//    account switching (`journal_account_archive_*`), unverified active scope
//    preservation (`journal_account_unverified_active_*`), coursework merge &
//    completion updates, courses, sync watermarks, home filters, v2 pins + v1
//    legacy mirror, coursework state & mutation, course term preferences,
//    notebook & tracked notebook, personal workspace & update, course notices,
//    course chapters, two-key cloud notebook CAS commit, multi-key cloud
//    settings CAS progress/commit/clear, whole-account `restoreBackupSnapshot`,
//    legacy sweep purge, and `clear()`.
// 3. Class-B & boundary repositories: `SharedPrefsPersonalStateDirectWritesRepository`,
//    `SharedPrefsReminderSettingsDirectWritesRepository` (including legacy
//    `auto_sync_interval_minutes` migration), `SharedPrefsSyncMetadataRepository`,
//    `SharedPrefsDeviceSettingsRepository`, `SharedPrefsCampusCacheRepository`,
//    `SharedPrefsNotificationLedgerRepository` (`notification_schedule_v2_journal_*`,
//    `notification_schedule_v2_active_*`, `notification_summary_evidence_v1`),
//    `NativeSharedPrefsAdapter` (`notification_click_missing_v1`), and all 20
//    `DemoDataCatalog` scenario x theme initial preference bundles.
//
// Write paths & blind spots intentionally NOT covered by this Dart runtime suite:
// - Transient intra-call or inter-checkpoint writes that are removed before
//   `expectPrefsSubsetOfRegistry` samples `prefs.getKeys()` (e.g., keys written
//   and deleted within the same public call).
// - Legacy archive/checkpoint write-back of the 4 registered compatibility slots
//   (`local_assignments`, `local_last_sync_at`,
//   `local_hidden_completed_assignment_ids`,
//   `deadline_channel_v2_auto_migrated_v1`) via `_restoreScope` when restoring
//   an older account archive/checkpoint containing them (not fed here; v1
//   migration is covered in `legacy_prefs_format_contract_test.dart`), as well
//   as retired sweep/scope slots that current Dart code only deletes or
//   reads/removes (`historical_sweep_state_v1` + companions,
//   `journal_account_switch_recovery_scopes`).
// - Fault-injected mid-transaction rollbacks (covered by
//   `repository_behavior_contract_test.dart` `CT-09` / `CT-10`) and >4 MiB
//   damaged switch-checkpoint `checkpoint_backup_unavailable` marker +
//   fingerprint-gated `clearCloudCheckpointRecoveryBackup` (covered by
//   `test/services/local_assignment_repository_test.dart`
//   `"oversized damage enters a durable and clearable recovery state"`).
// - Android Kotlin native writers (e.g., `ReminderClickRouter.kt` writing
//   `flutter.notification_click_missing_v1`): runtime behavior is verified by
//   Android instrumented test `ReminderClickRoutingTest.kt` (`androidTest` on
//   device/emulator), whereas `scripts/run_android_tests.py --local-fast` only
//   runs host unit tests, compiles `androidTest` Kotlin
//   (`:app:compileDebugAndroidTestKotlin`), and runs `lintDebug`.

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/demo/demo_data_catalog.dart';
import 'package:study_assistant_mobile/src/demo/demo_memory_storage.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/native_shared_prefs_adapter.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_campus_cache_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_device_settings_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_notification_ledger_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_personal_state_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';

import '../support/test_assembler.dart';

Future<bool> _alwaysCommit() async => true;

Assignment _sampleAssignment(String id) => Assignment(
  id: id,
  courseName: '计算机网络',
  title: '实验报告-$id',
  deadlineAt: DateTime.utc(2030, 11, 6, 10, 0),
  deadlineTrusted: true,
  deadlineRawText: '2030-11-06 18:00',
  requirementsText: '按时提交',
  status: 'pending',
  lastSyncedAt: DateTime.utc(2026, 12, 1, 8, 0),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Set<String> exactRegisteredKeys = <String>{
    for (final StorageKeySpec spec in StorageKeyRegistry.allSpecs)
      if (spec.valueKind != StorageValueKind.dynamicMapPrefix) spec.key,
  };
  final List<String> dynamicPrefixes = <String>[
    for (final StorageKeySpec spec in StorageKeyRegistry.allSpecs)
      if (spec.valueKind == StorageValueKind.dynamicMapPrefix) spec.key,
  ];

  bool isRegisteredRuntimeKey(String key) {
    if (exactRegisteredKeys.contains(key)) return true;
    for (final String prefix in dynamicPrefixes) {
      if (key.startsWith(prefix) && key.length > prefix.length) {
        return true;
      }
    }
    return false;
  }

  Set<String> findUnregisteredKeys(Iterable<String> keys) => <String>{
    for (final String key in keys)
      if (!isRegisteredRuntimeKey(key)) key,
  };

  void expectPrefsSubsetOfRegistry(
    SharedPreferences prefs, {
    required String context,
    Set<String>? recordObservedInto,
  }) {
    final Set<String> present = prefs.getKeys();
    recordObservedInto?.addAll(present);
    final Set<String> unregistered = findUnregisteredKeys(present);
    expect(
      unregistered,
      isEmpty,
      reason:
          'Unregistered SharedPreferences keys materialized during $context: '
          '$unregistered (present=${present.toList()..sort()})',
    );
  }

  test(
    'runtime key classifier rejects unregistered companions and bare dynamic prefixes',
    () {
      expect(
        isRegisteredRuntimeKey(StorageKeyRegistry.courseRefsRecoveryBackup),
        isTrue,
      );
      expect(isRegisteredRuntimeKey('course_refs_recovery_backups'), isFalse);
      expect(
        isRegisteredRuntimeKey(StorageKeyRegistry.journalAccountArchivePrefix),
        isFalse,
      );
      expect(
        isRegisteredRuntimeKey(
          '${StorageKeyRegistry.journalAccountArchivePrefix}acct_hash',
        ),
        isTrue,
      );
      expect(
        findUnregisteredKeys(<String>[
          StorageKeyRegistry.notebookV1,
          'course_refs_recovery_backups',
          'unregistered_runtime_key_v1',
        ]),
        equals(<String>{
          'course_refs_recovery_backups',
          'unregistered_runtime_key_v1',
        }),
      );
    },
  );

  test(
    'damaged course_refs recovery probe writes only registered single backup key',
    () async {
      TestStorageSeeder.seed(courseRefsJson: '{');
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final LocalAssignmentRepository repo = LocalAssignmentRepository(
        clock: () => DateTime.utc(2026, 12, 7, 10, 0),
      );
      addTearDown(repo.dispose);

      final List<CourseRef> loaded = await repo.loadCourses();
      expect(loaded, isEmpty);
      expect(repo.recoveryWarning, isNotNull);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'damaged course_refs loadCourses() recovery',
      );
      expect(
        prefs.containsKey(StorageKeyRegistry.courseRefsRecoveryBackup),
        isTrue,
      );
    },
  );

  test(
    'all 10 singleAndHistoryBackups damaged-slot recovery paths and unverified-active switch write only registered keys',
    () async {
      const String accountA = 'runtime-student-a';
      const String accountB = 'runtime-student-b';
      final Set<String> observed = <String>{};

      TestStorageSeeder.empty();
      final LocalAssignmentRepository bootstrapRepo = LocalAssignmentRepository(
        clock: () => DateTime.utc(2026, 12, 7, 10, 0),
      );
      await bootstrapRepo.activateAccount(accountA);
      await bootstrapRepo.saveNotebook(
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'm1',
              title: 'archived-v1',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        accountA,
      );
      await bootstrapRepo.activateAccount(accountB, previousAccount: accountA);
      await bootstrapRepo.activateAccount(accountA, previousAccount: accountB);
      await bootstrapRepo.saveNotebook(
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'm2',
              title: 'active-v2',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        accountA,
      );
      SharedPreferences prefs = await SharedPreferences.getInstance();
      final Map<String, Object> baseSnapshot = <String, Object>{
        for (final String k in prefs.getKeys()) k: prefs.get(k)!,
      };
      bootstrapRepo.dispose();

      // Seed first wave of damaged payloads across the 9 single-domain
      // singleAndHistoryBackups primary keys (acknowledgedDeadlineChangesV1 is
      // a StringList slot so a non-List String triggers TypeError inside
      // _readProtected -> _backupDamagedValue) and trigger recovery.
      // `journal_account_switch` is exercised separately via `activateAccount`
      // below because v2.7.0 fences scoped reads while a Class D switch
      // checkpoint is unresolved on a multi-account device.
      TestStorageSeeder.seed(
        extra: <String, Object>{
          ...baseSnapshot,
          StorageKeyRegistry.chaoxingJournalV2: '{damaged-journal-1',
          StorageKeyRegistry.notebookV1: '{damaged-notebook-1',
          StorageKeyRegistry.personalWorkspaceV1: '{damaged-personal-1',
          StorageKeyRegistry.pinnedAssignmentsV2: '{damaged-pins-1',
          StorageKeyRegistry.localCourseworkStateV1: '{damaged-coursework-1',
          StorageKeyRegistry.courseNoticesV1: '{damaged-notices-1',
          StorageKeyRegistry.courseChaptersV1: '{damaged-chapters-1',
          StorageKeyRegistry.courseTermPreferencesV1: '{damaged-terms-1',
          StorageKeyRegistry.acknowledgedDeadlineChangesV1: '{damaged-ack-1',
        },
      );
      prefs = await SharedPreferences.getInstance();
      final LocalAssignmentRepository wave1Repo = LocalAssignmentRepository(
        clock: () => DateTime.utc(2026, 12, 7, 10, 5),
      );
      addTearDown(wave1Repo.dispose);

      await wave1Repo.loadNotebook();
      await wave1Repo.loadAssignments();
      await wave1Repo.loadPersonalWorkspace();
      await wave1Repo.loadPinnedAssignments(accountA);
      await wave1Repo.loadCourseworkState(accountA);
      await wave1Repo.loadCourseNotices();
      await wave1Repo.loadCourseChapters();
      await wave1Repo.loadCourseTermPreferences(accountA);
      await wave1Repo.loadAcknowledgedDeadlineChangeIds(accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'first-wave damaged slot single-backup recovery',
        recordObservedInto: observed,
      );

      // Seed a second distinct damaged payload on each of the 9 single-domain
      // primaries to trigger `historyRecoveryBackupsOf(...)`.
      final Map<String, Object> afterWave1 = <String, Object>{
        for (final String k in prefs.getKeys()) k: prefs.get(k)!,
      };
      TestStorageSeeder.seed(
        extra: <String, Object>{
          ...afterWave1,
          StorageKeyRegistry.chaoxingJournalV2: '{damaged-journal-2',
          StorageKeyRegistry.notebookV1: '{damaged-notebook-2',
          StorageKeyRegistry.personalWorkspaceV1: '{damaged-personal-2',
          StorageKeyRegistry.pinnedAssignmentsV2: '{damaged-pins-2',
          StorageKeyRegistry.localCourseworkStateV1: '{damaged-coursework-2',
          StorageKeyRegistry.courseNoticesV1: '{damaged-notices-2',
          StorageKeyRegistry.courseChaptersV1: '{damaged-chapters-2',
          StorageKeyRegistry.courseTermPreferencesV1: '{damaged-terms-2',
          StorageKeyRegistry.acknowledgedDeadlineChangesV1: '{damaged-ack-2',
        },
      );
      prefs = await SharedPreferences.getInstance();
      final LocalAssignmentRepository wave2Repo = LocalAssignmentRepository(
        clock: () => DateTime.utc(2026, 12, 7, 10, 10),
      );
      addTearDown(wave2Repo.dispose);

      await wave2Repo.loadNotebook();
      await wave2Repo.loadAssignments();
      await wave2Repo.loadPersonalWorkspace();
      await wave2Repo.loadPinnedAssignments(accountA);
      await wave2Repo.loadCourseworkState(accountA);
      await wave2Repo.loadCourseNotices();
      await wave2Repo.loadCourseChapters();
      await wave2Repo.loadCourseTermPreferences(accountA);
      await wave2Repo.loadAcknowledgedDeadlineChangeIds(accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'second-wave history recovery backups before account switch',
        recordObservedInto: observed,
      );

      // Now seed the 10th damaged slot (`journal_account_switch`) twice with
      // distinct active notebooks to exercise the v2.7.0 read fence, single +
      // history switch backups, recovery state v1, and unverified primary +
      // history quarantine slots.
      await prefs.setString(
        StorageKeyRegistry.notebookV1,
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'm-doubtful-1',
              title: 'doubtful-active-1',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ).encode(),
      );
      await prefs.setString(
        StorageKeyRegistry.journalAccountSwitch,
        '{damaged-switch-1',
      );
      await expectLater(wave2Repo.loadNotebook(), throwsStateError);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'fenced read under unresolved damaged switch checkpoint',
        recordObservedInto: observed,
      );
      await wave2Repo.activateAccount(accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'first-wave damaged switch checkpoint recovery',
        recordObservedInto: observed,
      );

      await prefs.setString(
        StorageKeyRegistry.notebookV1,
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'm-doubtful-2',
              title: 'doubtful-active-2',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ).encode(),
      );
      await prefs.setString(
        StorageKeyRegistry.journalAccountSwitch,
        '{damaged-switch-2',
      );
      await wave2Repo.activateAccount(accountB, previousAccount: accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context:
            'second-wave unverified-active switch after damaged checkpoint',
        recordObservedInto: observed,
      );

      expect(
        isRegisteredRuntimeKey(
          StorageKeyRegistry.journalAccountSwitchRecoveryOwner,
        ),
        isTrue,
      );
      expect(
        observed,
        containsAll(<String>[
          StorageKeyRegistry.chaoxingJournalV2RecoveryBackup,
          StorageKeyRegistry.chaoxingJournalV2RecoveryBackups,
          StorageKeyRegistry.journalAccountSwitchRecoveryBackup,
          StorageKeyRegistry.journalAccountSwitchRecoveryBackups,
          StorageKeyRegistry.journalAccountSwitchRecoveryStateV1,
          StorageKeyRegistry.singleRecoveryBackupOf(
            StorageKeyRegistry.notebookV1,
          ),
          StorageKeyRegistry.historyRecoveryBackupsOf(
            StorageKeyRegistry.notebookV1,
          ),
          StorageKeyRegistry.singleRecoveryBackupOf(
            StorageKeyRegistry.acknowledgedDeadlineChangesV1,
          ),
          StorageKeyRegistry.historyRecoveryBackupsOf(
            StorageKeyRegistry.acknowledgedDeadlineChangesV1,
          ),
        ]),
      );
      expect(
        observed.any(
          (String k) => k.startsWith(
            StorageKeyRegistry.journalAccountUnverifiedActivePrefix,
          ),
        ),
        isTrue,
      );
      expect(
        observed.any(
          (String k) => k.startsWith(
            StorageKeyRegistry.journalAccountUnverifiedHistoryPrefix,
          ),
        ),
        isTrue,
      );
    },
  );

  test(
    'representative public repository write paths and DemoDataCatalog materialize only registered keys',
    () async {
      const String accountA = 'contract-write-a';
      const String accountB = 'contract-write-b';
      final DateTime now = DateTime.utc(2026, 12, 7, 11, 0);
      final Set<String> observed = <String>{};

      // Start with legacy auto_sync_interval_minutes + native click missing key
      // so both legacy background migration and NativeSharedPrefsAdapter run.
      TestStorageSeeder.seed(
        autoSyncIntervalMinutes: 45,
        extra: <String, Object>{
          StorageKeyRegistry.notificationClickMissingV1: '该作业记录已被清理',
        },
      );
      SharedPreferences prefs = await SharedPreferences.getInstance();
      final LocalAssignmentRepository repo = LocalAssignmentRepository(
        clock: () => now,
      );
      addTearDown(repo.dispose);

      final SharedPrefsPersonalStateDirectWritesRepository personalDirect =
          SharedPrefsPersonalStateDirectWritesRepository(repository: repo);
      final SharedPrefsReminderSettingsDirectWritesRepository reminderDirect =
          SharedPrefsReminderSettingsDirectWritesRepository(repository: repo);
      final SharedPrefsSyncMetadataRepository syncMeta =
          SharedPrefsSyncMetadataRepository(repository: repo);
      final SharedPrefsDeviceSettingsRepository deviceSettings =
          SharedPrefsDeviceSettingsRepository(repository: repo);
      const SharedPrefsCampusCacheRepository campusRepo =
          SharedPrefsCampusCacheRepository();
      const SharedPrefsNotificationLedgerRepository ledgerRepo =
          SharedPrefsNotificationLedgerRepository();
      const NativeSharedPrefsAdapter nativeAdapter = NativeSharedPrefsAdapter();

      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'initial native click-missing seed',
        recordObservedInto: observed,
      );
      expect(
        await nativeAdapter.consumeNotificationClickMissingMessage(),
        '该作业记录已被清理',
      );

      // 1) Account activation + coursework + personal state + direct writes
      await repo.activateAccount(accountA);
      final Assignment a1 = _sampleAssignment('cx:work:10:20:1');
      final Assignment a2 = _sampleAssignment('cx:work:10:20:2');
      await repo.mergeAndSave(<Assignment>[a1, a2]);
      await repo.updateCompletion(a1.id, true);
      await repo.updateCompletionMany(<String>[a2.id], true);
      await repo.saveCourses(const <CourseRef>[
        CourseRef(courseId: '10', clazzId: '20', name: '计算机网络'),
      ], account: accountA);
      await repo.saveSyncWatermarks(
        SyncWatermarkState(
          const <String, CourseSyncWatermark>{},
          v3FormalConfirmedAtUtc: now,
          v3FormalHintUpdated: true,
        ),
        accountA,
      );

      await repo.saveHomeFilters(const HomeFilters(query: '实验'), accountA);
      await repo.savePinnedAssignments(
        PinnedAssignments(keys: <String>[a1.id], manuallyOrdered: true),
        accountA,
      );
      await repo.savePinnedIds(<String>{a1.id, a2.id}, accountA);
      await repo.saveCourseworkState(
        LocalCourseworkState().withLocallyCompleted(
          a1.id,
          const <String>[],
          true,
        ),
        accountA,
      );
      await repo.mutateCourseworkState(
        accountA,
        canCommit: _alwaysCommit,
        transform: (LocalCourseworkState current, Object? _) async =>
            current.withLocallyCompleted(a2.id, const <String>[], true),
      );
      await repo.saveCourseTermPreferences(
        CourseTermPreferences(
          entries: const <String, CourseTermOverride>{
            '10:20': CourseTermOverride(manualTermKey: '2026-fall'),
          },
        ),
        accountA,
      );
      await personalDirect.saveCourseTermPreferences(
        CourseTermPreferences(
          entries: const <String, CourseTermOverride>{
            '10:20': CourseTermOverride(manualTermKey: '2026-fall'),
          },
        ),
        accountA,
      );
      await personalDirect.saveUnfollowedCourses(const <String>{
        '10:20',
      }, accountA);
      await personalDirect.acknowledgeDeadlineChange(
        normalizedChangeId: 'chg-1',
        inMemoryAcknowledgedIds: const <String>{},
        currentChangeIds: const <String>['chg-1'],
        account: accountA,
      );

      await repo.saveNotebook(
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'todo-1',
              title: '复习计网',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        accountA,
      );
      await repo.savePersonalWorkspace(
        PersonalWorkspace(
          work: <String, PersonalWork>{
            a1.id: const PersonalWork(note: '准备提交 PDF'),
          },
          summaryHour: 20,
        ),
        accountA,
      );
      await repo.updatePersonalWorkspace(
        accountA,
        (PersonalWorkspace current) => PersonalWorkspace(
          work: current.work,
          plans: current.plans,
          summaryEnabled: true,
          summaryHour: 21,
          summaryMinute: 15,
        ),
        canCommit: _alwaysCommit,
      );
      final String noticeId = 'cx:notice:${AccountIdentity.hash('n-runtime')}';
      await repo.saveCourseNotices(
        CourseNoticeCollection(
          items: <CourseNotice>[
            CourseNotice(
              id: noticeId,
              courseId: '10',
              clazzId: '20',
              courseName: '计算机网络',
              title: '实验顺延通知',
              lastSyncedAt: now,
            ),
          ],
        ),
        accountA,
      );
      await repo.saveCourseChapters(
        CourseChapterCatalog(
          byCourse: <String, CourseChapterSnapshot>{
            '10:20': CourseChapterSnapshot(
              courseId: '10',
              clazzId: '20',
              courseName: '计算机网络',
              lastSyncedAt: now,
            ),
          },
        ),
        accountA,
      );

      // 2) Cloud sync notebook & settings CAS transactions + tracked notebook
      final CloudSyncRepository cloudSync = repo;
      final CloudSyncSnapshot cloudBoot = await cloudSync.loadCloudSyncSnapshot(
        accountA,
        canCommit: _alwaysCommit,
      );
      final CloudSyncMetadata cloudMeta = CloudSyncMetadata(
        enabled: true,
        vaultId: AccountIdentity.hash('vault-runtime'),
        localWriterSeed: AccountIdentity.hash('seed-runtime'),
        lastServerSeq: 7,
      );
      await cloudSync.commitCloudSyncSnapshot(
        accountA,
        cloudBoot,
        StudyNotebook(
          entries: const <ManualEntry>[
            ManualEntry(
              id: 'todo-1',
              title: '复习计网',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        (metadata: cloudMeta, alternateKey: false),
        canCommit: _alwaysCommit,
      );
      await repo.saveTrackedNotebook(
        accountA,
        (StudyNotebook current) => StudyNotebook(
          entries: <ManualEntry>[
            ...current.entries,
            const ManualEntry(
              id: 'todo-2',
              title: '整理错题',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        now: now,
        canCommit: _alwaysCommit,
      );

      final CloudSettingsSnapshot settingsSnap1 = await cloudSync
          .loadCloudSettingsSnapshot(accountA, canCommit: _alwaysCommit);
      final CloudSettingsSnapshot settingsSnap2 = await cloudSync
          .saveCloudSettingsProgress(
            accountA,
            settingsSnap1,
            '{"seq":1}',
            canCommit: _alwaysCommit,
          );
      await cloudSync.commitCloudSettingsSnapshot(
        accountA,
        settingsSnap2,
        PinnedAssignments(keys: <String>[a1.id], manuallyOrdered: true),
        CourseTermPreferences(
          entries: const <String, CourseTermOverride>{
            '10:20': CourseTermOverride(manualTermKey: '2026-fall'),
          },
        ),
        '{"seq":2}',
        canCommit: _alwaysCommit,
        courseworkChanges: <String, CourseworkSyncChange>{
          'cx:work:10:20:3': (
            before: null,
            after: const LocalCourseworkEntry(locallyCompleted: true),
          ),
        },
      );

      // 3) Reminder settings, background check migration, sync metadata,
      //    device settings, campus cache, and notification two-phase ledger
      await reminderDirect.loadAndMigrateBackgroundCheck(account: accountA);
      await reminderDirect.saveBackgroundCheck(
        const BackgroundCheckSettings(
          enabled: true,
          intervalMinutes: 60,
          notificationListenerEnabled: true,
          newAssignmentReminderEnabled: true,
          migratedFromLegacy: true,
        ),
        account: accountA,
      );
      await reminderDirect.saveOffsetsMinutes(const <int>[
        30,
        180,
      ], account: accountA);
      await reminderDirect.saveAllowUrgentNightBreakthrough(true, accountA);
      await reminderDirect.saveDeadlineChannelSelection(
        DeadlineChannelIds.assignmentV3,
        accountA,
        markV3AutoMigrated: true,
      );
      await reminderDirect.markDeadlineChannelV3AutoMigrated(accountA);

      await syncMeta.saveSyncAttemptAt(now, account: accountA);
      await syncMeta.saveSyncDataAt(now, account: accountA);
      await syncMeta.saveSyncReport(
        DemoDataCatalog.demoSuccessSyncReport(),
        account: accountA,
      );
      await syncMeta.updateServerBackoff(
        candidateUntil: now.add(const Duration(minutes: 15)),
        inMemoryBackoffUntil: () => null,
        clock: () => now,
        account: accountA,
      );
      await syncMeta.recordAndLoadAssignmentChanges(
        <Assignment>[a1],
        <Assignment>[a1, a2],
        <String>{a1.id, a2.id},
        account: accountA,
        at: now,
      );

      await deviceSettings.saveDisplayPreferences(
        const DisplayPreferences(themeMode: JournalThemeMode.dark),
      );
      await deviceSettings.saveLastLaunchedVersionCode(175);
      await deviceSettings.saveNotificationDetailsSetting(
        showDetails: false,
        verifiedHidden: true,
        account: accountA,
      );
      await deviceSettings.markPrivacyVerifiedHiddenIfDetailsDisabled();
      await deviceSettings.setPrivacyCleanupPending(true);
      await deviceSettings.savePendingNativeCleanupAccounts(<String>{
        AccountIdentity.hash('old-student'),
      });
      await deviceSettings.markLegacyScheduleCleanupDone();
      await deviceSettings.saveHistoryPurgeIntent(
        requestId: 'purge-req-1',
        generation: 3,
      );
      await deviceSettings.saveIgnoredUpdateVersion('2.4.0');

      await campusRepo.saveCampusLocalSnapshot(
        CampusLocalSnapshot(
          epoch: 1,
          owner: AccountIdentity.hash(accountA),
          unbindingPending: false,
          showSchedule: true,
        ),
      );

      await ledgerRepo.writeJournal(
        'assignments',
        const NotificationScheduleJournal(
          version: 2,
          category: 'assignments',
          phase: 'staging',
          oldIds: <int>[1001],
          newIds: <int>[2000001002],
        ),
      );
      await ledgerRepo.writeActiveIds('assignments', const <int>[1001]);
      await ledgerRepo.writeSummaryEvidence(const <SummaryScheduleEvidence>[
        (
          logicalKey: 'daily:2026-12-07',
          scheduledAtMs: 1796644800000,
          notificationId: 3001,
        ),
      ]);

      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'full active-account + class-B + device/campus/ledger writes',
        recordObservedInto: observed,
      );

      // 4) Whole-account backup snapshot export, account switch archive, and
      //    restoreBackupSnapshot on switched back account
      final BackupSnapshot exported = await repo.createBackupSnapshot(accountA);
      await repo.activateAccount(accountB, previousAccount: accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'account switch archiving outgoing accountA',
        recordObservedInto: observed,
      );

      await repo.activateAccount(accountA, previousAccount: accountB);
      await repo.restoreBackupSnapshot(
        exported,
        accountA,
        canCommit: _alwaysCommit,
      );
      await cloudSync.clearCloudSettingsMetadata(
        accountA,
        canCommit: _alwaysCommit,
      );
      await repo.purgeLegacyHistoricalSweepKeys(accountA);
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'restoreBackupSnapshot + clearCloudSettingsMetadata + purge',
        recordObservedInto: observed,
      );

      // Cleanup write paths (remove/clear) also leave only registered keys.
      await deviceSettings.setPrivacyCleanupPending(false);
      await deviceSettings.savePendingNativeCleanupAccounts(const <String>{});
      await deviceSettings.clearHistoryPurgeIntent();
      await ledgerRepo.removeJournal('assignments');
      await ledgerRepo.clearSummaryEvidence();
      await reminderDirect.clearOffsets(canCommit: _alwaysCommit);
      await repo.clear();
      expectPrefsSubsetOfRegistry(
        prefs,
        context: 'post-cleanup & repo.clear()',
        recordObservedInto: observed,
      );

      // Verify non-trivial breadth across fixed keys and dynamic prefixes.
      expect(observed.length, greaterThanOrEqualTo(45));
      for (final String expectedPrefix in <String>[
        StorageKeyRegistry.journalAccountArchivePrefix,
        StorageKeyRegistry.notificationScheduleV2JournalPrefix,
        StorageKeyRegistry.notificationScheduleV2ActivePrefix,
      ]) {
        expect(
          observed.any((String k) => k.startsWith(expectedPrefix)),
          isTrue,
          reason: 'Expected dynamic prefix $expectedPrefix to be exercised',
        );
      }

      // 5) All 5 DemoDataCatalog scenarios x 4 theme overrides
      for (final DemoScenario scenario in DemoScenario.values) {
        final DemoScenarioData data = await DemoDataCatalog.buildScenario(
          scenario,
        );
        for (final JournalThemeMode? theme in const <JournalThemeMode?>[
          null,
          JournalThemeMode.system,
          JournalThemeMode.light,
          JournalThemeMode.dark,
        ]) {
          resetDemoMemoryPreferences(
            data.buildInitialPrefs(themeModeOverride: theme),
          );
          prefs = await SharedPreferences.getInstance();
          expectPrefsSubsetOfRegistry(
            prefs,
            context: 'DemoDataCatalog($scenario, theme=$theme)',
            recordObservedInto: observed,
          );
        }
      }
    },
  );
}
