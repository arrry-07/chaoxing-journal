import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/testing.dart';

import '../support/shared_prefs_contract_harness.dart';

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
