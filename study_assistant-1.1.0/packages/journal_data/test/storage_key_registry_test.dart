import 'package:journal_data/journal_data.dart';
import 'package:test/test.dart';

void main() {
  group('StorageKeyRegistry declarative invariants', () {
    test('expands companion slots and derives exact five inventory sizes', () {
      expect(StorageKeyRegistry.scopedKeys.length, 57);
      expect(StorageKeyRegistry.notebookCheckpointKeys.length, 2);
      expect(StorageKeyRegistry.settingsCheckpointKeys.length, 4);
      expect(StorageKeyRegistry.publicationKeys.length, 6);
      expect(StorageKeyRegistry.accountReloadKeys.length, 10);
      expect(
        StorageKeyRegistry.accountReloadKeys.containsAll(
          StorageKeyRegistry.publicationKeys,
        ),
        isTrue,
      );
      expect(StorageKeyRegistry.retiredAccountScopedKeys, <String>[
        'historical_sweep_state_v1',
        'historical_sweep_state_v1_recovery_backup',
        'historical_sweep_state_v1_recovery_backups',
      ]);
      expect(
        StorageKeyRegistry.allRegisteredKeysAndPrefixes.length,
        StorageKeyRegistry.allSpecs.length,
      );
    });

    test(
      'covers repo control, device global, notification ledger, and native shared scopes',
      () {
        final scopes = StorageKeyRegistry.allSpecs
            .map((StorageKeySpec s) => s.scope)
            .toSet();
        expect(scopes, equals(StorageScope.values.toSet()));
        expect(
          StorageKeyRegistry.allRegisteredKeysAndPrefixes,
          containsAll(<String>[
            'journal_account_owner',
            'journal_account_switch',
            'journal_account_switch_recovery_backup',
            'journal_account_switch_recovery_backups',
            'journal_account_switch_recovery_owner',
            'journal_account_switch_recovery_scopes',
            'journal_account_archive_',
            'journal_account_unverified_active_',
            'display_preferences_v1',
            'update.ignoredVersion',
            'csust_campus_local_v1',
            'notification_schedule_v2_journal_',
            'notification_schedule_v2_active_',
            'notification_summary_evidence_v1',
            'notification_click_missing_v1',
          ]),
        );
      },
    );
  });
}
