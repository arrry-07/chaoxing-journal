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
            'journal_account_switch_recovery_state_v1',
            'journal_account_archive_',
            'journal_account_unverified_active_',
            'journal_account_unverified_history_',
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

    test(
      'recovery backup helpers return registered keys for matching companion kinds',
      () {
        var singleCount = 0;
        var historyCount = 0;
        for (final StorageKeySpec spec in StorageKeyRegistry.primarySpecs) {
          switch (spec.companionKind) {
            case RecoveryCompanionKind.none:
              break;
            case RecoveryCompanionKind.singleBackupOnly:
              singleCount++;
              final String single = StorageKeyRegistry.singleRecoveryBackupOf(
                spec.key,
              );
              expect(single, '${spec.key}_recovery_backup');
              expect(
                StorageKeyRegistry.allRegisteredKeysAndPrefixes,
                contains(single),
              );
            case RecoveryCompanionKind.singleAndHistoryBackups:
              singleCount++;
              historyCount++;
              final String single = StorageKeyRegistry.singleRecoveryBackupOf(
                spec.key,
              );
              final String history =
                  StorageKeyRegistry.historyRecoveryBackupsOf(spec.key);
              expect(single, '${spec.key}_recovery_backup');
              expect(history, '${spec.key}_recovery_backups');
              expect(
                StorageKeyRegistry.allRegisteredKeysAndPrefixes,
                containsAll(<String>[single, history]),
              );
          }
        }
        expect(singleCount, 12);
        expect(historyCount, 11);
      },
    );

    test(
      'recovery backup helpers assert with primary key name when companion kind is unregistered',
      () {
        Matcher assertionMentioning(String key) => throwsA(
          isA<AssertionError>().having(
            (AssertionError e) => e.toString(),
            'toString()',
            contains(key),
          ),
        );

        // course_refs only declares singleBackupOnly: single succeeds, history asserts.
        expect(
          StorageKeyRegistry.singleRecoveryBackupOf(
            StorageKeyRegistry.courseRefs,
          ),
          StorageKeyRegistry.courseRefsRecoveryBackup,
        );
        expect(
          () => StorageKeyRegistry.historyRecoveryBackupsOf(
            StorageKeyRegistry.courseRefs,
          ),
          assertionMentioning(StorageKeyRegistry.courseRefs),
        );

        // Primary keys with RecoveryCompanionKind.none assert on both helpers.
        for (final String noCompanionKey in <String>[
          StorageKeyRegistry.homeFiltersV1,
          StorageKeyRegistry.csustCampusLocalV1,
          StorageKeyRegistry.journalAccountArchivePrefix,
        ]) {
          expect(
            () => StorageKeyRegistry.singleRecoveryBackupOf(noCompanionKey),
            assertionMentioning(noCompanionKey),
          );
          expect(
            () => StorageKeyRegistry.historyRecoveryBackupsOf(noCompanionKey),
            assertionMentioning(noCompanionKey),
          );
        }

        // Unregistered or already-expanded companion names also assert.
        for (final String invalidPrimary in <String>[
          'unregistered_slot_v1',
          StorageKeyRegistry.courseRefsRecoveryBackup,
          StorageKeyRegistry.chaoxingJournalV2RecoveryBackup,
        ]) {
          expect(
            () => StorageKeyRegistry.singleRecoveryBackupOf(invalidPrimary),
            assertionMentioning(invalidPrimary),
          );
          expect(
            () => StorageKeyRegistry.historyRecoveryBackupsOf(invalidPrimary),
            assertionMentioning(invalidPrimary),
          );
        }
      },
    );
  });
}
