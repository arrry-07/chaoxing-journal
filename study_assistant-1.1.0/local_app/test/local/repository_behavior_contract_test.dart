import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/testing.dart';

import '../support/core_test_fakes.dart' as fakes;
import '../support/shared_prefs_contract_harness.dart';
import '../support/test_assembler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final executedCases = <String>[];
  final registeredCases = registerRepositoryContractSuite(
    register: (String description, Future<void> Function() body) {
      test(description, () async {
        await body();
        executedCases.add(description);
      });
    },
    createHarness: SharedPrefsContractHarness.create,
  );

  test('behavioral contract host registers exact authoritative case list', () {
    expect(registeredCases, repositoryContractCaseNames);
  });

  test(
    'thin class-B reminder adapter forwards to baseline repository, rule store, and background settings',
    () async {
      final harness = await SharedPrefsContractHarness.create();
      addTearDown(harness.dispose);
      await harness.session.activateAccount('adapter-student');
      final adapter = harness.createReminderDirectWritesAdapter();

      await adapter.saveAllowUrgentNightBreakthrough(true, 'adapter-student');
      await adapter.saveDeadlineChannelSelection(
        DeadlineChannelIds.assignmentV3,
        'adapter-student',
        markV3AutoMigrated: true,
      );
      expect(
        await adapter.loadDeadlineChannelV3AutoMigrated('adapter-student'),
        isTrue,
      );

      final savedOffsets = await adapter.saveOffsetsMinutes(const <int>[
        30,
        120,
      ], account: 'adapter-student');
      expect(savedOffsets, const <int>[120, 30]);
      expect(await adapter.loadOffsetsMinutes(), const <int>[120, 30]);

      const nextBg = BackgroundCheckSettings(
        enabled: true,
        intervalMinutes: 60,
        notificationListenerEnabled: true,
        newAssignmentReminderEnabled: false,
        migratedFromLegacy: false,
      );
      await adapter.saveBackgroundCheck(nextBg, account: 'adapter-student');
      final loadedBg = await adapter.loadAndMigrateBackgroundCheck(
        account: 'adapter-student',
        reloadIfUnlocked: false,
      );
      expect(loadedBg.enabled, isTrue);
      expect(loadedBg.intervalMinutes, 60);
      expect(loadedBg.notificationListenerEnabled, isTrue);
      expect(loadedBg.newAssignmentReminderEnabled, isFalse);

      // Post-logout ownerless clearOffsets (ruling P2-6)
      await harness.session.clear();
      await adapter.clearOffsets(canCommit: () async => true);
      expect(
        await adapter.loadOffsetsMinutes(),
        ReminderRulePolicy.defaultOffsetsMinutes,
      );
    },
  );

  test(
    'thin class-B reminder adapter matches production negative-receipt and cache-read semantics',
    () async {
      final harness = await SharedPrefsContractHarness.create();
      final store = JournalTestHarness.createStore(
        repository: harness.baselineRepository,
        sessionStore: fakes.Session(),
        notificationService: fakes.Notifications(),
        widgetSnapshotService: fakes.WidgetService(),
        chaoxingClient: fakes.Client(),
        manageBackgroundSchedule: false,
      );
      addTearDown(() async {
        store.dispose();
        await harness.dispose();
      });

      harness.failNextDeadlineV3MarkerWrite();
      await store.restoreSession();
      expect(harness.deadlineV3MarkerNegativeReceipts, 1);
      final account = store.account!;
      final adapter = harness.createReminderDirectWritesAdapter();

      // 1) Same negative receipt on V3 migration marker: production save returns
      //    true and does not throw; adapter must complete normally without throwing.
      harness.failNextDeadlineV3MarkerWrite();
      final productionSaved = await store.saveDeadlineChannelId(
        DeadlineChannelIds.assignmentV2,
      );
      expect(productionSaved, isTrue);
      expect(harness.deadlineV3MarkerNegativeReceipts, 1);

      harness.failNextDeadlineV3MarkerWrite();
      await adapter.saveDeadlineChannelSelection(
        DeadlineChannelIds.assignmentV2,
        account,
        markV3AutoMigrated: true,
      );
      expect(harness.deadlineV3MarkerNegativeReceipts, 1);
      expect(
        await harness.baselineRepository.loadDeadlineChannelId(account),
        DeadlineChannelIds.assignmentV2,
      );

      harness.failNextDeadlineV3MarkerWrite();
      await adapter.markDeadlineChannelV3AutoMigrated(account);
      expect(harness.deadlineV3MarkerNegativeReceipts, 1);

      // 2) Reading V3 auto-migrated flag reads current prefs cache directly
      //    (matching assignment_store_session.dart:1134-1137) without reload or writes.
      harness.resetLogicalWriteCount();
      harness.resetReloadCount();
      expect(await adapter.loadDeadlineChannelV3AutoMigrated(account), isTrue);
      expect(harness.reloadCount, 0);
      expect(harness.logicalWriteCount, 0);

      // And on a fresh harness before any migration marker write, reading returns
      // false with zero reloads and zero writes (never triggers runScopedWrite).
      final freshHarness = await SharedPrefsContractHarness.create();
      addTearDown(freshHarness.dispose);
      await freshHarness.session.activateAccount('fresh-student');
      final freshAdapter = freshHarness.createReminderDirectWritesAdapter();
      freshHarness.resetLogicalWriteCount();
      freshHarness.resetReloadCount();
      expect(
        await freshAdapter.loadDeadlineChannelV3AutoMigrated('fresh-student'),
        isFalse,
      );
      expect(freshHarness.reloadCount, 0);
      expect(freshHarness.logicalWriteCount, 0);
    },
  );

  tearDownAll(() {
    expect(
      executedCases,
      repositoryContractCaseNames,
      reason:
          'Every authoritative behavioral contract case must actually execute '
          'against the baseline SharedPreferences repository implementation.',
    );
  });
}
