import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:journal_data/testing.dart';
import 'package:study_assistant_mobile/src/local/account_switch_recovery_machine.dart';

import '../support/shared_prefs_contract_harness.dart';

class _StepCPreferenceDriver implements ScopedPrefDriver {
  _StepCPreferenceDriver(Map<String, Object> initial) : values = {...initial};

  final Map<String, Object> values;

  @override
  Object? readRaw(String key) => values[key];

  @override
  String? readString(String key) => values[key] as String?;

  @override
  bool hasKey(String key) => values.containsKey(key);

  @override
  Set<String> allKeys() => values.keys.toSet();

  @override
  Future<bool> putString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> deleteKey(String key) async {
    values.remove(key);
    return true;
  }

  @override
  Future<void> writeVerified(String key, String value, String message) async {
    await putString(key, value);
  }

  @override
  Future<void> removeVerified(String key) async {
    await deleteKey(key);
  }

  @override
  Future<void> restoreScope(Map<String, dynamic> snapshot) async {
    final scope = snapshot['values'] as Map<String, dynamic>;
    for (final key in StorageKeyRegistry.scopedKeys) {
      values.remove(key);
      final value = scope[key];
      if (value != null) values[key] = value as Object;
    }
    values['journal_account_owner'] = snapshot['owner'] as String;
  }

  @override
  Future<void> backupDamagedSwitchRaw(Object pending) async {
    throw StateError('Unexpected damaged checkpoint');
  }

  @override
  void refreshCheckpointRecovery({bool includePending = false}) {}

  @override
  void clearVerifiedCache() {}
}

/// Legacy SharedPreferences physical-format contract suite (P2.3 Layer 2) and
/// existing baseline issue-b probe test (ruling P2-7).
///
/// Every test in this file uses [LegacyPrefsContractFixture] (explicitly
/// allowlisted by `architecture_guard_test.dart`, zero new
/// `setMockInitialValues`/`seedRaw` calls) and documents:
/// 1. Why the precondition/assertion can only be expressed with raw storage keys;
/// 2. Preconditions, operations, and assertions;
/// 3. Exact pinned baseline production branches (`file:line`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  StudyNotebook notebookWith(String id, {String? title}) => StudyNotebook(
    entries: <ManualEntry>[
      ManualEntry(id: id, title: title ?? id, kind: ManualEntry.kindTodo),
    ],
  );

  String archiveJson(
    String ownerHash,
    Map<String, Object?> values, {
    bool trusted = true,
  }) => jsonEncode(<String, Object?>{
    'owner': ownerHash,
    if (trusted) 'trustedProvenance': 1,
    'values': values,
  });

  String cleanStateJson(String activeOwnerHash) => jsonEncode(<String, Object?>{
    'version': 1,
    'nextGen': 0,
    'activeScopeProvenanceOwner': activeOwnerHash,
    'rawBackupPendingOwners': const <String>[],
    'accounts': const <String, Object?>{},
  });

  Assignment sampleAssignment({
    required String id,
    String status = 'pending',
    DateTime? completedAt,
  }) => Assignment(
    id: id,
    courseName: '操作系统',
    title: '作业-$id',
    deadlineAt: DateTime.utc(2030, 11, 6, 10, 0),
    deadlineTrusted: true,
    deadlineRawText: '2030-11-06 18:00',
    requirementsText: '按时提交',
    status: status,
    completedAt: completedAt,
    lastSyncedAt: DateTime.utc(2026, 12, 1, 8, 0),
  );

  const legacyDefaultUnclaimed =
      '{"owner":null,"values":{"chaoxing_journal_v2":'
      '"{\\"schemaVersion\\":2,\\"records\\":[],\\"hidden\\":[],\\"lastSync\\":null}",'
      '"auto_sync_interval_minutes":240,"background_check_enabled_v1":true,'
      '"background_check_interval_minutes_v1":240,'
      '"notification_listener_enabled_v1":false,'
      '"new_assignment_reminder_enabled_v1":true,'
      '"background_check_legacy_migration_v1":true}}';

  Map<String, Object> legacyUpgradeScope() => <String, Object>{
    'chaoxing_journal_v2': jsonEncode({
      'schemaVersion': 2,
      'records': [
        sampleAssignment(
          id: 'retained',
          status: 'completed',
          completedAt: DateTime.utc(2026, 12, 6),
        ).toJson(),
        sampleAssignment(id: 'hidden').toJson(),
      ],
      'hidden': ['hidden'],
      'lastSync': '2026-12-07T08:00:00.000Z',
    }),
    'course_refs': jsonEncode([
      const CourseRef(courseId: '77', clazzId: '88', name: '操作系统').toJson(),
    ]),
    'sync_watermarks_v1': SyncWatermarkState({
      '77:88': CourseSyncWatermark(
        lastSyncedAtUtc: DateTime.utc(2026, 12, 7, 8),
        workListEntries: const {},
        cachedDetails: const {},
      ),
    }).encode(),
    'pinned_assignment_ids_v1': <String>['retained'],
    'local_coursework_state_v1': LocalCourseworkState()
        .withLocallyCompleted('retained', const <String>[], true)
        .encode(),
    'auto_sync_interval_minutes': 60,
    'background_check_enabled_v1': true,
    'background_check_interval_minutes_v1': 60,
    'notification_listener_enabled_v1': true,
    'new_assignment_reminder_enabled_v1': false,
    'background_check_legacy_migration_v1': true,
  };

  test(
    'Legacy default archive preserves the old single-account scope',
    () async {
      final hashA = AccountIdentity.hash('A');
      final active = legacyUpgradeScope();
      final fixture = await LegacyPrefsContractFixture.create(<String, Object>{
        'journal_account_owner': hashA,
        'journal_account_archive_unclaimed': legacyDefaultUnclaimed,
        ...active,
      });
      addTearDown(fixture.dispose);

      await expectLater(fixture.repository.loadJournal(), throwsStateError);
      await fixture.repository.activateAccount('A', previousAccount: 'A');

      Future<void> expectPreserved() async {
        final journal = await fixture.repository.loadJournal();
        expect(journal.map((record) => record.id), ['retained']);
        expect(journal.single.isCompleted, isTrue);
        expect(
          (await fixture.repository.loadHiddenAssignments()).map(
            (record) => record.id,
          ),
          ['hidden'],
        );
        expect(
          (await fixture.repository.loadCourses(
            account: 'A',
          )).map((course) => course.key),
          ['77:88'],
        );
        expect(
          (await fixture.repository.loadSyncWatermarks('A')).courses.keys,
          ['77:88'],
        );
        for (final field in active.entries) {
          expect(
            await fixture.readRaw(field.key),
            field.value,
            reason: field.key,
          );
        }
        expect(
          await fixture.readRawString('journal_account_archive_unclaimed'),
          legacyDefaultUnclaimed,
        );
        expect(
          await fixture.containsRaw('journal_account_unverified_active_$hashA'),
          isFalse,
        );
        expect(
          await fixture.containsRaw(
            'journal_account_unverified_history_$hashA',
          ),
          isFalse,
        );
        expect(await fixture.containsRaw('journal_account_switch'), isFalse);
        expect(fixture.repository.syncCheckpointNeedsRecovery, isFalse);
        expect(fixture.repository.recoveryWarning, isNull);
      }

      await expectPreserved();
      const stateKey = 'journal_account_switch_recovery_state_v1';
      final state = await fixture.readRawString(stateKey);
      expect(jsonDecode(state!)['activeScopeProvenanceOwner'], hashA);
      for (var boot = 0; boot < 2; boot++) {
        await fixture.reopenRepository();
        fixture.store.armPhysicalInterrupt(
          unprefixedKey: stateKey,
          op: 'set',
          occurrence: 1,
          afterCommit: false,
        );
        await fixture.repository.activateAccount('A', previousAccount: 'A');
        expect(fixture.store.takeCapturedPhysicalInterruptImage(), isNull);
        expect(await fixture.readRawString(stateKey), state);
        await expectPreserved();
      }
    },
  );

  group('Legacy default archive rejects alternate provenance', () {
    final hashA = AccountIdentity.hash('A');
    final hashB = AccountIdentity.hash('B');
    const defaultKey = 'journal_account_archive_unclaimed';
    const stateKey = 'journal_account_switch_recovery_state_v1';
    final activeKey = 'journal_account_unverified_active_$hashA';
    final historyKey = 'journal_account_unverified_history_$hashB';
    final variantArchives = <String, Object>{
      'alarm interval': legacyDefaultUnclaimed.replaceFirst(':240', ':245'),
      'number type': legacyDefaultUnclaimed.replaceFirst(':240', ':240.0'),
      'boolean type': legacyDefaultUnclaimed.replaceFirst(':true', ':"true"'),
      'missing flag': legacyDefaultUnclaimed.replaceFirst(
        ',"background_check_legacy_migration_v1":true',
        '',
      ),
      'extra value': legacyDefaultUnclaimed.replaceFirst(
        '"values":{',
        '"values":{"notebook_v1":"{}",',
      ),
      'hidden record': legacyDefaultUnclaimed.replaceFirst(
        r'\"hidden\":[]',
        r'\"hidden\":[\"some-id\"]',
      ),
      'last sync': legacyDefaultUnclaimed.replaceFirst(
        r'\"lastSync\":null',
        r'\"lastSync\":\"2026-12-07T08:00:00Z\"',
      ),
      'nonempty coursework': legacyDefaultUnclaimed.replaceFirst(
        r'\"records\":[]',
        r'\"records\":[{}]',
      ),
      'extra outer field': legacyDefaultUnclaimed.replaceFirst(
        '{',
        '{"extra":true,',
      ),
      'non-null owner': legacyDefaultUnclaimed.replaceFirst('null', '"$hashB"'),
      'missing owner': legacyDefaultUnclaimed.replaceFirst('"owner":null,', ''),
      'duplicate owner': legacyDefaultUnclaimed.replaceFirst(
        '{',
        '{"owner":null,',
      ),
    };
    for (final variant in variantArchives.entries) {
      test(variant.key, () async {
        expect(variant.value, isNot(legacyDefaultUnclaimed));
        expect(
          jsonDecode(variant.value as String),
          isA<Map<String, dynamic>>(),
        );
        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              defaultKey: variant.value,
              ...legacyUpgradeScope(),
            });
        addTearDown(fixture.dispose);
        await fixture.repository.activateAccount('A', previousAccount: 'A');
        expect(await fixture.repository.loadJournal(), isEmpty);
        expect(await fixture.readRaw(defaultKey), variant.value);
        expect(await fixture.containsRaw(activeKey), isTrue);
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
      });
    }

    final markers = <String, Map<String, Object>>{
      'default encoded recovery state': {stateKey: '{"version":1,"nextGen":0}'},
      'different bound owner': {stateKey: cleanStateJson(hashB)},
      'other empty archive': {'journal_account_archive_$hashB': ''},
      'other untrusted archive': {
        'journal_account_archive_$hashB': archiveJson(hashB, {
          'notebook_v1': notebookWith('foreign').encode(),
        }, trusted: false),
      },
      'other damaged retained archive': {
        'journal_account_archive_retained_$hashB': 1,
      },
      'other unverified historical slot': {historyKey: '[]'},
      'other unverified primary slot': {
        'journal_account_unverified_active_$hashB': '',
      },
      'original backup': {'journal_account_switch_recovery_backup': ''},
      'original backup history': {
        'journal_account_switch_recovery_backups': '',
      },
      'legacy marker': {'journal_account_switch_recovery_owner': hashA},
      'legacy marker scopes': {'journal_account_switch_recovery_scopes': ''},
      'settings binding mismatch': {
        'cloud_sync_meta_v1': CloudSyncMetadata(
          vaultId: 'a' * 64,
          localWriterSeed: 'b' * 64,
        ).encode(),
        'cloud_sync_settings_meta_v1': jsonEncode({
          'binding': sha256
              .convert(utf8.encode(jsonEncode([hashB, 'a' * 64, 'b' * 64])))
              .toString(),
        }),
      },
      'settings binding unverifiable': {
        'cloud_sync_settings_meta_v1': '{"binding":"unverifiable"}',
      },
    };
    for (final marker in markers.entries) {
      test(marker.key, () async {
        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              defaultKey: legacyDefaultUnclaimed,
              ...legacyUpgradeScope(),
              ...marker.value,
            });
        addTearDown(fixture.dispose);
        await fixture.repository.activateAccount('A', previousAccount: 'A');
        expect(await fixture.repository.loadJournal(), isEmpty);
        expect(await fixture.containsRaw(activeKey), isTrue);
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
      });
    }

    for (final rawState in <Object>['', '{damaged', 0]) {
      test(
        'invalid state of type ${rawState.runtimeType}: $rawState',
        () async {
          final active = legacyUpgradeScope();
          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                defaultKey: legacyDefaultUnclaimed,
                ...active,
                stateKey: rawState,
              });
          addTearDown(fixture.dispose);
          await expectLater(
            fixture.repository.activateAccount('A', previousAccount: 'A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          await expectLater(fixture.repository.loadJournal(), throwsStateError);
          expect(await fixture.readRaw(stateKey), rawState);
          expect(
            await fixture.readRaw('chaoxing_journal_v2'),
            active['chaoxing_journal_v2'],
          );
        },
      );
    }

    for (final (label, owner, session, previous) in [
      ('unowned', null, 'A', 'A'),
      ('different previous identity', hashA, 'A', 'B'),
      ('different session identity', hashB, 'A', 'B'),
      ('no previous identity', hashA, 'A', null),
    ]) {
      test(label, () async {
        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              if (owner != null) 'journal_account_owner': owner,
              defaultKey: legacyDefaultUnclaimed,
              ...legacyUpgradeScope(),
            });
        addTearDown(fixture.dispose);
        await fixture.repository.activateAccount(
          session,
          previousAccount: previous,
        );
        expect(await fixture.repository.loadJournal(), isEmpty);
        expect(await fixture.readRaw(defaultKey), legacyDefaultUnclaimed);
        final source = owner ?? hashA;
        expect(
          await fixture.containsRaw(
            'journal_account_unverified_active_$source',
          ),
          isTrue,
        );
        final state = jsonDecode((await fixture.readRawString(stateKey))!);
        expect(state['accounts'][source]['requiresRecoveryAck'], isTrue);
      });
    }
  });

  group('Legacy default archive source write interruption', () {
    for (final (label, committed, reloadFails) in [
      ('before write', false, false),
      ('committed with missing receipt', true, false),
      ('committed with missing receipt and reload failure', true, true),
    ]) {
      test(label, () async {
        final hashA = AccountIdentity.hash('A');
        const stateKey = 'journal_account_switch_recovery_state_v1';
        final active = legacyUpgradeScope();
        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_unclaimed': legacyDefaultUnclaimed,
              ...active,
            });
        addTearDown(fixture.dispose);
        fixture.store.armPhysicalInterrupt(
          unprefixedKey: stateKey,
          op: 'set',
          afterCommit: committed,
          failNextReload: reloadFails,
        );
        final result = fixture.repository.activateAccount(
          'A',
          previousAccount: 'A',
        );
        if (!committed || reloadFails) {
          await expectLater(result, throwsA(isA<LocalStorageWriteException>()));
        } else {
          await result;
        }
        final snapshot = fixture.store.takeCapturedPhysicalInterruptImage();
        expect(snapshot, isNotNull);
        expect(snapshot!.containsKey('flutter.$stateKey'), committed);
        await fixture.reopenFromImage(snapshot);
        for (final entry in active.entries) {
          expect(
            await fixture.readRaw(entry.key),
            entry.value,
            reason: entry.key,
          );
        }
        if (!committed) {
          await expectLater(fixture.repository.loadJournal(), throwsStateError);
        }
        await fixture.repository.activateAccount('A', previousAccount: 'A');
        expect(
          (await fixture.repository.loadJournal()).map((record) => record.id),
          ['retained'],
        );
        expect(
          await fixture.containsRaw('journal_account_unverified_active_$hashA'),
          isFalse,
        );
        expect(fixture.repository.syncCheckpointNeedsRecovery, isFalse);
      });
    }
  });

  const recoveryStateKey = 'journal_account_switch_recovery_state_v1';
  final settledOwner = AccountIdentity.hash('A');
  final settledArchiveKey = 'journal_account_archive_$settledOwner';
  final settledSlotKey = 'journal_account_unverified_active_$settledOwner';
  final settledHistoryKey = 'journal_account_unverified_history_$settledOwner';

  String settledState({Map<String, Object> reconciliation = const {}}) =>
      jsonEncode(<String, Object?>{
        'version': 1,
        'nextGen': 1,
        'activeScopeProvenanceOwner': settledOwner,
        'pendingOwner': null,
        'pendingGen': null,
        'settledOwner': settledOwner,
        'settledGen': 1,
        'settledLegacyMarkerOwner': null,
        'rawBackupPendingOwners': const <String>[],
        'accounts': {
          settledOwner: {'requiresRecoveryAck': true, ...reconciliation},
        },
      });

  Future<String> archiveBySwitchingOutOfA(Map<String, Object> scope) async {
    final original = await LegacyPrefsContractFixture.create({
      'journal_account_owner': settledOwner,
      recoveryStateKey: cleanStateJson(settledOwner),
      ...scope,
    });
    try {
      await original.repository.activateAccount('B', previousAccount: 'A');
      final raw = (await original.readRawString(settledArchiveKey))!;
      final decoded = jsonDecode(raw);
      expect(decoded['owner'], settledOwner);
      expect(decoded['trustedProvenance'], 1);
      expect(decoded['values'], Map.of(scope)..remove('sync_watermarks_v1'));
      return raw;
    } finally {
      await original.dispose();
    }
  }

  Map<String, Object> emptySettledScope(String archive, String slot) => {
    'journal_account_owner': settledOwner,
    'journal_account_archive_unclaimed': legacyDefaultUnclaimed,
    recoveryStateKey: settledState(),
    settledArchiveKey: archive,
    settledSlotKey: slot,
  };

  String rawDigest(String raw) => sha256.convert(utf8.encode(raw)).toString();

  test(
    'Settled archive evidence rejects reconciliation present on entry',
    () async {
      final scope = legacyUpgradeScope();
      final archive = await archiveBySwitchingOutOfA(scope);
      final slot = archiveJson(settledOwner, scope, trusted: false);
      final fixture = await LegacyPrefsContractFixture.create({
        ...emptySettledScope(archive, slot),
        recoveryStateKey: settledState(
          reconciliation: {
            'awaitingSettingsReconcileGen': 1,
            'rollbackBaseline': const SettingsRollbackBaseline().toJson(),
            'pendingPinReconcileIntent': PendingPinReconcileIntent(
              gen: 1,
              stagedGen: 1,
              stagedPreCommitDigest: sha256
                  .convert(utf8.encode('["before",null,null]'))
                  .toString(),
              stagedCommitDigest: sha256
                  .convert(utf8.encode('[null,null,null]'))
                  .toString(),
            ).toJson(),
          },
        ),
      });
      addTearDown(fixture.dispose);
      await fixture.repository.activateAccount('A', previousAccount: 'A');

      expect(await fixture.readRawString('chaoxing_journal_v2'), isNull);
      final state = jsonDecode(
        (await fixture.readRawString(recoveryStateKey))!,
      );
      expect(state['accounts'][settledOwner], {'requiresRecoveryAck': true});
      expect(state['nextGen'], 1);
      expect(await fixture.containsRaw('journal_account_switch'), isFalse);
      expect(await fixture.readRawString(settledSlotKey), slot);
      expect(await fixture.readRawString(settledArchiveKey), archive);
    },
  );

  test(
    'Settled archive evidence rejects reconciliation added during Step C',
    () async {
      final scope = legacyUpgradeScope();
      final archive = await archiveBySwitchingOutOfA(scope);
      final slot = archiveJson(settledOwner, scope, trusted: false);
      final driver = _StepCPreferenceDriver(emptySettledScope(archive, slot));
      final duringStepC = settledState(
        reconciliation: {
          'awaitingSettingsReconcileGen': 1,
          'rollbackBaseline': const SettingsRollbackBaseline().toJson(),
        },
      );
      await AccountSwitchRecoveryMachine.activateAccount(
        driver,
        'A',
        previousAccount: 'A',
        recoverSameAccountSyncCheckpoint: () async {
          expect(driver.readRaw(recoveryStateKey), settledState());
          driver.values[recoveryStateKey] = duringStepC;
        },
      );

      expect(driver.readRaw('chaoxing_journal_v2'), isNull);
      expect(driver.readRaw(recoveryStateKey), duringStepC);
      expect(driver.hasKey('journal_account_switch'), isFalse);
      expect(driver.readRaw(settledSlotKey), slot);
      expect(driver.readRaw(settledArchiveKey), archive);
    },
  );

  group('Settled archive evidence', () {
    for (final fromHistory in [false, true]) {
      final slotLabel = fromHistory ? 'historical' : 'primary';
      test(
        'restores trusted coursework with a $slotLabel matching slot',
        () async {
          final original = legacyUpgradeScope();
          final journal = original['chaoxing_journal_v2']! as String;
          final archive = await archiveBySwitchingOutOfA(original);
          final matching = archiveJson(settledOwner, original, trusted: false);
          final other = archiveJson(settledOwner, {
            ...original,
            'chaoxing_journal_v2': journal.replaceFirst('作业-retained', '另一份记录'),
          }, trusted: false);
          final slot = fromHistory ? other : matching;
          final history = jsonEncode([if (fromHistory) matching else other]);
          final fixture = await LegacyPrefsContractFixture.create({
            ...emptySettledScope(archive, slot),
            settledHistoryKey: history,
            'background_check_enabled_v1': true,
          });
          addTearDown(fixture.dispose);
          expect(await fixture.containsRaw('chaoxing_journal_v2'), isFalse);

          await fixture.repository.activateAccount('A', previousAccount: 'A');

          Future<void> expectRestored() async {
            expect(
              (await fixture.repository.loadJournal()).map(
                (record) => record.id,
              ),
              ['retained'],
            );
            expect(
              rawDigest((await fixture.readRawString('chaoxing_journal_v2'))!),
              rawDigest(journal),
            );
            expect(
              rawDigest((await fixture.readRawString(settledSlotKey))!),
              rawDigest(slot),
            );
            expect(
              rawDigest((await fixture.readRawString(settledHistoryKey))!),
              rawDigest(history),
            );
            expect(await fixture.readRawString(settledArchiveKey), archive);
            expect(await fixture.readRawString('sync_watermarks_v1'), isNull);
            expect(
              await fixture.containsRaw('journal_account_switch'),
              isFalse,
            );
            for (final entry in original.entries) {
              if (entry.key != 'sync_watermarks_v1') {
                expect(
                  await fixture.readRaw(entry.key),
                  entry.value,
                  reason: entry.key,
                );
              }
            }
            expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
          }

          await expectRestored();
          final settled = (await fixture.readRawString(recoveryStateKey))!;
          expect(
            jsonDecode(
              settled,
            )['accounts'][settledOwner]['requiresRecoveryAck'],
            isTrue,
          );
          expect(
            jsonDecode(settled)['accounts'][settledOwner]['sanitizedGen'],
            2,
          );
          await fixture.reopenRepository();
          await fixture.repository.activateAccount('A', previousAccount: 'A');
          await expectRestored();
          expect(await fixture.readRawString(recoveryStateKey), settled);
        },
      );
    }

    test(
      'keeps both indistinguishable old images when independent evidence is absent',
      () async {
        // Frozen from the identical durable results on c8c09659, once with a
        // missing active provenance and once with a foreign active provenance.
        final original = legacyUpgradeScope();
        final primary = archiveJson(settledOwner, original, trusted: false);
        final history = jsonEncode([
          archiveJson(settledOwner, {
            'notebook_v1': notebookWith('older').encode(),
          }, trusted: false),
        ]);
        final frozen = {
          'journal_account_owner': settledOwner,
          'journal_account_archive_unclaimed': legacyDefaultUnclaimed,
          recoveryStateKey: settledState(),
          settledSlotKey: primary,
          settledHistoryKey: history,
        };
        for (final source in ['missing', 'foreign']) {
          final fixture = await LegacyPrefsContractFixture.create(frozen);
          try {
            final image = await fixture.store.snapshotAllPrefixed();
            for (var boot = 0; boot < 2; boot++) {
              await fixture.repository.activateAccount(
                'A',
                previousAccount: 'A',
              );
              expect(
                await fixture.repository.loadJournal(),
                isEmpty,
                reason: source,
              );
              expect(
                await fixture.store.snapshotAllPrefixed(),
                image,
                reason: source,
              );
              expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
              await fixture.reopenRepository();
            }
          } finally {
            await fixture.dispose();
          }
        }
      },
    );
  });

  test(
    'Settled archive evidence rejects malformed or ambiguous snapshots',
    () async {
      final scope = legacyUpgradeScope();
      final journal = scope['chaoxing_journal_v2']! as String;
      final archive = await archiveBySwitchingOutOfA(scope);
      final foreignOwner = AccountIdentity.hash('B');
      String slotWith(Map<String, Object> values) =>
          archiveJson(settledOwner, values, trusted: false);
      final slot = slotWith(scope);
      final withoutWatermark = slotWith(
        Map.of(scope)..remove('sync_watermarks_v1'),
      );
      final badInputs = <String, Map<String, Object>>{
        'trusted stamp has the wrong number type': {
          settledArchiveKey: archive.replaceFirst(
            '"trustedProvenance":1',
            '"trustedProvenance":1.0',
          ),
        },
        'already sanitized': {
          recoveryStateKey: settledState(reconciliation: {'sanitizedGen': 1}),
        },
        'not the same coursework': {
          settledSlotKey: slotWith({
            ...scope,
            'chaoxing_journal_v2': journal.replaceFirst('作业-retained', '另一份课业'),
          }),
        },
        'unknown coursework version': {
          settledSlotKey: slotWith({
            ...scope,
            'chaoxing_journal_v2': journal.replaceFirst(
              '"schemaVersion":2',
              '"schemaVersion":3',
            ),
          }),
        },
        'missing business value': {
          settledSlotKey: slotWith(Map.of(scope)..remove('course_refs')),
        },
        'unexpected business value': {
          settledSlotKey: slotWith({...scope, 'synthetic_unknown': true}),
        },
        'wrong registered type': {
          settledSlotKey: slotWith({
            ...scope,
            'auto_sync_interval_minutes': 60.0,
          }),
        },
        'foreign slot owner': {
          settledSlotKey: archiveJson(foreignOwner, scope, trusted: false),
        },
        'duplicate envelope field': {
          settledSlotKey: slot.replaceFirst('{', '{"owner":"$settledOwner",'),
        },
        'extra envelope field': {
          settledSlotKey: slot.replaceFirst('{', '{"extra":1,'),
        },
        'damaged history': {settledHistoryKey: '['},
        'duplicate string': {
          settledHistoryKey: jsonEncode([slot]),
        },
        'two matches with different watermarks': {
          settledHistoryKey: jsonEncode([withoutWatermark]),
        },
        'oversize slot': {
          settledHistoryKey: jsonEncode([
            slotWith({...scope, 'notebook_v1': 'x' * (4 * 1024 * 1024)}),
          ]),
        },
        'full slots': {
          settledHistoryKey: jsonEncode([
            for (var number = 0; number < 3; number++)
              slotWith({...scope, 'auto_sync_interval_minutes': number}),
          ]),
        },
        'overflow slots': {
          settledHistoryKey: jsonEncode([
            for (var number = 0; number < 4; number++)
              slotWith({...scope, 'auto_sync_interval_minutes': number}),
          ]),
        },
        'retained archive': {
          'journal_account_archive_retained_$settledOwner': archive,
        },
        'foreign archive': {'journal_account_archive_$foreignOwner': ''},
      };
      for (final variant in badInputs.entries) {
        final fixture = await LegacyPrefsContractFixture.create({
          ...emptySettledScope(archive, slot),
          ...variant.value,
        });
        try {
          final image = await fixture.store.snapshotAllPrefixed();
          await fixture.repository.activateAccount('A', previousAccount: 'A');
          expect(
            await fixture.repository.loadJournal(),
            isEmpty,
            reason: variant.key,
          );
          expect(
            await fixture.store.snapshotAllPrefixed(),
            image,
            reason: variant.key,
          );
        } finally {
          await fixture.dispose();
        }
      }
    },
  );

  test(
    'Settled archive evidence keeps 72 refreshed records and new edits',
    () async {
      final old = legacyUpgradeScope();
      final archive = await archiveBySwitchingOutOfA(old);
      final oldSlot = archiveJson(settledOwner, old, trusted: false);
      final newJournal = jsonEncode({
        'schemaVersion': 2,
        'records': [
          for (var i = 1; i <= 72; i++) sampleAssignment(id: 'new-$i').toJson(),
        ],
        'hidden': ['new-1'],
        'lastSync': '2026-12-07T11:00:00Z',
      });
      for (final independentlySupported in [true, false]) {
        final scope = emptySettledScope(archive, oldSlot);
        if (!independentlySupported) scope.remove(settledArchiveKey);
        final fixture = await LegacyPrefsContractFixture.create({
          ...scope,
          'chaoxing_journal_v2': newJournal,
          'pinned_assignment_ids_v1': <String>[],
          'local_coursework_state_v1': LocalCourseworkState()
              .withLocallyCompleted('new-2', const <String>[], true)
              .encode(),
        });
        try {
          final image = await fixture.store.snapshotAllPrefixed();
          await fixture.repository.activateAccount('A', previousAccount: 'A');
          expect(
            rawDigest((await fixture.readRawString('chaoxing_journal_v2'))!),
            rawDigest(newJournal),
          );
          expect(
            rawDigest((await fixture.readRawString(settledSlotKey))!),
            rawDigest(oldSlot),
          );
          expect((await fixture.repository.loadJournal()).length, 71);
          expect(
            (await fixture.repository.loadHiddenAssignments()).single.id,
            'new-1',
          );
          expect(await fixture.store.snapshotAllPrefixed(), image);
        } finally {
          await fixture.dispose();
        }
      }
    },
  );

  test(
    'Settled archive evidence preserves physical edits in an empty journal',
    () async {
      final original = legacyUpgradeScope();
      final archive = await archiveBySwitchingOutOfA(original);
      final slot = archiveJson(settledOwner, original, trusted: false);
      final existing = <String, Object>{
        'chaoxing_journal_v2':
            '{"schemaVersion":2,"records":[],"hidden":[],"lastSync":null}',
        'local_assignments': '[]',
        'pinned_assignment_ids_v1': <String>[],
        'notebook_v1': notebookWith('new').encode(),
        'local_last_sync_at': '2026-12-07T11:00:00Z',
        'sync_watermarks_v1': original['sync_watermarks_v1']!,
        'course_refs': '[]',
        'chaoxing_journal_v2_recovery_backup': '',
        'auto_sync_interval_minutes': 240,
      };
      for (final field in existing.entries) {
        final fixture = await LegacyPrefsContractFixture.create({
          ...emptySettledScope(archive, slot),
          field.key: field.value,
        });
        try {
          final image = await fixture.store.snapshotAllPrefixed();
          await fixture.repository.activateAccount('A', previousAccount: 'A');
          expect(
            await fixture.store.snapshotAllPrefixed(),
            image,
            reason: field.key,
          );
        } finally {
          await fixture.dispose();
        }
      }
    },
  );

  group('Settled archive interruption', () {
    const switchKey = 'journal_account_switch';
    final writes = [
      ('reserve generation', recoveryStateKey, 'set', 1),
      ('W5 checkpoint', switchKey, 'set', 1),
      (
        'W6 coursework first key',
        StorageKeyRegistry.chaoxingJournalV2,
        'set',
        1,
      ),
      ('W6 courses', 'course_refs', 'set', 1),
      ('W6 owner', 'journal_account_owner', 'set', 1),
      ('W7 settlement', recoveryStateKey, 'set', 2),
      ('W8 checkpoint removal', switchKey, 'remove', 1),
    ];
    for (final (label, key, op, occurrence) in writes) {
      for (final afterCommit in [false, true]) {
        final side = afterCommit ? 'after' : 'before';
        test('$side $label', () async {
          final original = legacyUpgradeScope();
          final archive = await archiveBySwitchingOutOfA(original);
          final slot = archiveJson(settledOwner, original, trusted: false);
          final fixture = await LegacyPrefsContractFixture.create(
            emptySettledScope(archive, slot),
          );
          addTearDown(fixture.dispose);
          fixture.store.armPhysicalInterrupt(
            unprefixedKey: key,
            op: op,
            occurrence: occurrence,
            afterCommit: afterCommit,
          );
          try {
            await fixture.repository.activateAccount('A', previousAccount: 'A');
          } on LocalStorageWriteException {
            // A verified write may propagate the injected interruption.
          } on PlatformException {
            // W6 performs scoped preference writes under the durable W5 fence.
          }
          final image = fixture.store.takeCapturedPhysicalInterruptImage();
          expect(image, isNotNull, reason: '$side $label must interrupt');
          await fixture.reopenFromImage(image!);
          expect(await fixture.readRawString(settledSlotKey), slot);
          expect(await fixture.readRawString(settledArchiveKey), archive);
          expect(
            await fixture.containsRaw('journal_account_switch_recovery_backup'),
            isFalse,
          );
          final state = jsonDecode(
            (await fixture.readRawString(recoveryStateKey))!,
          );
          final ack = state['accounts'][settledOwner];
          expect(ack['requiresRecoveryAck'], isTrue);
          final checkpoint = await fixture.readRawString(switchKey);
          if (checkpoint != null) {
            await expectLater(
              fixture.repository.loadJournal(),
              throwsStateError,
            );
          } else if (label == 'W8 checkpoint removal' && afterCommit) {
            expect(
              (await fixture.repository.loadJournal()).single.id,
              'retained',
            );
          } else {
            expect(await fixture.repository.loadJournal(), isEmpty);
            expect(await fixture.containsRaw('chaoxing_journal_v2'), isFalse);
          }

          await fixture.repository.activateAccount('A', previousAccount: 'A');
          final restored = await fixture.readRawString('chaoxing_journal_v2');
          expect(restored, original['chaoxing_journal_v2']);
          expect(await fixture.readRawString(settledSlotKey), slot);
          expect(await fixture.readRawString(settledArchiveKey), archive);
          expect(await fixture.containsRaw(switchKey), isFalse);
          expect(await fixture.containsRaw('sync_watermarks_v1'), isFalse);
          expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
          final completed = (await fixture.readRawString(recoveryStateKey))!;
          final completedEntry = jsonDecode(
            completed,
          )['accounts'][settledOwner];
          expect(completedEntry['requiresRecoveryAck'], isTrue);
          final expectedGen = checkpoint != null || ack['sanitizedGen'] != null
              ? state['nextGen']
              : (state['nextGen'] as int) + 1;
          expect(completedEntry['sanitizedGen'], expectedGen);
          await fixture.reopenRepository();
          await fixture.repository.activateAccount('A', previousAccount: 'A');
          expect(await fixture.readRawString(recoveryStateKey), completed);
          expect(await fixture.readRawString('chaoxing_journal_v2'), restored);
        });
      }
    }
  });

  group('P2.3 Legacy SharedPreferences format contract suite', () {
    // CT-02 (R1-A1 / R2-Q1 / Astra B4)
    // Why raw keys only:
    //   Normal repository APIs roll back failed switches and never produce an
    //   active scope carrying B's raw `notebook_v1` under `owner=A` alongside a
    //   damaged `journal_account_switch` checkpoint. Furthermore, verifying that
    //   polluted `only-B` is preserved verbatim in physical
    //   `journal_account_unverified_active_<A>` requires raw key inspection
    //   because `readCheckpointRecoveryCopies('A')` filters uncorroborated data.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, formal archives for A (`only-A`) and B
    //   (`only-B`), polluted active `notebook_v1=only-B`, damaged
    //   `journal_account_switch='{damaged-switch'`.
    // Operations:
    //   `activateAccount('A')` -> `activateAccount('B', previousAccount: 'A')`
    //   -> `loadNotebook()` -> `activateAccount('A', previousAccount: 'B')`
    //   -> `loadNotebook()` -> `readCheckpointRecoveryCopies('A')` + raw reads.
    // Assertions:
    //   B reads `only-B`; after returning to A, A reads formal `only-A`; formal
    //   `journal_account_archive_<A>` stays untouched; physical
    //   `journal_account_unverified_active_<A>` preserves `only-B` verbatim;
    //   export marks `unverifiedActive` copy as `unverified` (filters `only-B`).
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1239-1275,1881-1894`.
    test(
      'CT-02: damaged interrupted switch with formal archive recovers A via B round-trip and retains polluted B raw notebook in unverifiedActive',
      () async {
        final hashA = AccountIdentity.hash('A');
        final hashB = AccountIdentity.hash('B');
        final onlyA = notebookWith('only-A').encode();
        final onlyB = notebookWith('only-B').encode();
        final formalA = archiveJson(hashA, <String, Object?>{
          'notebook_v1': onlyA,
        });
        final formalB = archiveJson(hashB, <String, Object?>{
          'notebook_v1': onlyB,
        });

        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': formalA,
              'journal_account_archive_$hashB': formalB,
              'notebook_v1': onlyB,
              'journal_account_switch': '{damaged-switch',
            });
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount('A');
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
        expect(await fixture.containsRaw('journal_account_switch'), isFalse);
        expect(
          await fixture.containsRaw('journal_account_switch_recovery_owner'),
          isFalse,
        );
        // Issue b fixed: first activateAccount('A') immediately quarantines
        // only-B and restores A's verified formal archive only-A.
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'only-A',
        );

        await fixture.repository.activateAccount('B', previousAccount: 'A');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'only-B',
        );

        await fixture.repository.activateAccount('A', previousAccount: 'B');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'only-A',
        );
        expect(
          await fixture.readRawString('journal_account_archive_$hashA'),
          formalA,
        );

        final rawUnverified = await fixture.readRawString(
          'journal_account_unverified_active_$hashA',
        );
        expect(rawUnverified, isNotNull);
        final decodedUnverified =
            jsonDecode(rawUnverified!) as Map<String, dynamic>;
        expect(decodedUnverified['owner'], hashA);
        expect(
          (decodedUnverified['values'] as Map<String, dynamic>)['notebook_v1'],
          onlyB,
        );

        final exported = await fixture.repository.readCheckpointRecoveryCopies(
          'A',
          canCommit: () async => true,
        );
        expect(exported, isNotNull);
        final unverifiedCopy = exported!.copies.singleWhere(
          (CheckpointRecoveryCopy copy) =>
              copy.source == CheckpointRecoverySource.unverifiedActive,
        );
        expect(unverifiedCopy.state, CheckpointRecoveryState.unverified);
        expect(unverifiedCopy.data, isNull);
      },
    );

    // CT-03a (R2-Q1 / Astra B4)
    // Why raw keys only:
    //   Requires seeding `owner=A` with NO `journal_account_archive_<A>`,
    //   distinguishable B-origin data in raw `notebook_v1`, and damaged
    //   `journal_account_switch` to prove baseline archives the unverified raw
    //   active scope into `journal_account_archive_<A>` when no archive exists.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, NO `journal_account_archive_<A>`,
    //   formal `journal_account_archive_<B>` (`only-B`), raw `notebook_v1`
    //   holding `from-B-unarchived`, `journal_account_switch='{damaged-switch'`.
    // Operations:
    //   `activateAccount('A')` -> switch to B -> switch back to A -> `loadNotebook()`.
    // Assertions:
    //   Baseline writes `from-B-unarchived` into `journal_account_archive_<A>`,
    //   does not create `journal_account_unverified_active_<A>`, B reads
    //   `only-B`, and returning to A reads `from-B-unarchived`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1267-1275,1881-1890`.
    test(
      'CT-03a: damaged switch without formal A archive quarantines distinguishable B raw notebook into unverifiedActive instead of formal A archive',
      () async {
        final hashA = AccountIdentity.hash('A');
        final hashB = AccountIdentity.hash('B');
        final fromB = notebookWith(
          'from-B-unarchived',
          title: 'B-origin',
        ).encode();
        final onlyB = notebookWith('only-B').encode();

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashB': archiveJson(
              hashB,
              <String, Object?>{'notebook_v1': onlyB},
            ),
            'notebook_v1': fromB,
            'journal_account_switch': '{damaged-switch',
          },
        );
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount('A');
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
        expect((await fixture.repository.loadNotebook()).entries, isEmpty);
        expect(
          await fixture.containsRaw('journal_account_archive_$hashA'),
          isFalse,
        );
        final unverifiedA = await fixture.readRawString(
          'journal_account_unverified_active_$hashA',
        );
        expect(unverifiedA, isNotNull);
        expect(
          ((jsonDecode(unverifiedA!) as Map<String, dynamic>)['values']
              as Map<String, dynamic>)['notebook_v1'],
          fromB,
        );

        await fixture.repository.activateAccount('B', previousAccount: 'A');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'only-B',
        );

        await fixture.repository.activateAccount('A', previousAccount: 'B');
        expect((await fixture.repository.loadNotebook()).entries, isEmpty);
      },
    );

    // CT-03b (R2-Q1 / Astra B4)
    // Why raw keys only:
    //   Requires crafting a damaged sync checkpoint JSON containing
    //   `notebookTransaction: true, owner: hash(A)` with invalid empty `values`
    //   alongside an older empty `journal_account_archive_<A>` and newer raw
    //   `notebook_v1`.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, `notebook_v1=newer-A-edit`, older empty
    //   `journal_account_archive_<A>`, `journal_account_archive_<B>=only-B`,
    //   `journal_account_switch={"notebookTransaction":true,"owner":hash(A),"values":{}}`.
    // Operations:
    //   `activateAccount('A')` -> switch to B -> switch back to A -> `loadNotebook()`.
    // Assertions:
    //   `recognizedSync == true` prevents writing
    //   `journal_account_switch_recovery_owner`; round-tripping through B keeps
    //   A's `newer-A-edit` and updates `journal_account_archive_<A>` instead of
    //   reverting to the old empty archive or writing `unverifiedActive`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1230-1236,1267-1275,1881-1890`.
    test(
      'CT-03b: damaged sync checkpoint with notebookTransaction=true and owner=A skips switch recovery owner marker and keeps A newer edit',
      () async {
        final hashA = AccountIdentity.hash('A');
        final hashB = AccountIdentity.hash('B');
        final newerA = notebookWith('newer-A-edit').encode();
        final oldEmptyA = StudyNotebook().encode();
        final onlyB = notebookWith('only-B').encode();
        final invalidSyncCheckpoint = jsonEncode(<String, Object?>{
          'notebookTransaction': true,
          'owner': hashA,
          'values': <String, Object?>{},
        });

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'journal_account_switch_recovery_state_v1': cleanStateJson(hashA),
            'notebook_v1': newerA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': oldEmptyA},
            ),
            'journal_account_archive_$hashB': archiveJson(
              hashB,
              <String, Object?>{'notebook_v1': onlyB},
            ),
            'journal_account_switch': invalidSyncCheckpoint,
          },
        );
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount('A');
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
        expect(
          await fixture.containsRaw('journal_account_switch_recovery_owner'),
          isFalse,
        );
        expect(
          await fixture.readRawString('journal_account_switch_recovery_backup'),
          invalidSyncCheckpoint,
        );

        await fixture.repository.activateAccount('B', previousAccount: 'A');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'only-B',
        );
        expect(
          await fixture.containsRaw('journal_account_unverified_active_$hashA'),
          isFalse,
        );

        await fixture.repository.activateAccount('A', previousAccount: 'B');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'newer-A-edit',
        );
      },
    );

    // CT-04a (R1-A1 / Astra B4)
    // Why raw keys only:
    //   Pre-multi-account unowned SharedPreferences state (`journal_account_owner`
    //   absent while `notebook_v1` exists) cannot be created via `activateAccount`;
    //   asserting physical `journal_account_archive_unclaimed` also requires raw reads.
    // Preconditions:
    //   NO `journal_account_owner`, raw `notebook_v1=legacy-unowned`.
    // Operations:
    //   `activateAccount('stranger')` (no `previousAccount`).
    // Assertions:
    //   Stranger reads an empty notebook; `journal_account_owner=hash(stranger)`;
    //   physical `journal_account_archive_unclaimed` holds `owner: null` and
    //   `values.notebook_v1 == legacy-unowned`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1846,1859-1861,1878-1890`.
    test(
      'CT-04a: unowned active legacy data without previousAccount is archived to unclaimed and isolated from stranger first login',
      () async {
        final legacyNote = notebookWith('legacy-unowned').encode();
        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{'notebook_v1': legacyNote},
        );
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount('stranger');

        expect((await fixture.repository.loadNotebook()).entries, isEmpty);
        expect(
          await fixture.readRawString('journal_account_owner'),
          AccountIdentity.hash('stranger'),
        );
        final unclaimedRaw = await fixture.readRawString(
          'journal_account_archive_unclaimed',
        );
        expect(unclaimedRaw, isNotNull);
        final decoded = jsonDecode(unclaimedRaw!) as Map<String, dynamic>;
        expect(decoded['owner'], isNull);
        expect(
          (decoded['values'] as Map<String, dynamic>)['notebook_v1'],
          legacyNote,
        );
      },
    );

    // CT-04b (R1-A1 / Astra B4 adjacent legal branch)
    // Why raw keys only:
    //   Requires legacy unowned SharedPreferences (`journal_account_owner`
    //   absent, active `notebook_v1` present, plus
    //   `journal_account_switch_recovery_owner='unclaimed'`) to prove that
    //   `previousAccount == account` binds directly instead of quarantining.
    // Preconditions:
    //   NO `journal_account_owner`, `notebook_v1=owned-legacy`,
    //   `journal_account_switch_recovery_owner='unclaimed'`.
    // Operations:
    //   `activateAccount('student-a', previousAccount: ' student-a ')`.
    // Assertions:
    //   Active `owned-legacy` stays bound to `student-a`,
    //   `journal_account_owner=hash('student-a')`, `journal_account_archive_unclaimed`
    //   is NOT created, and `journal_account_switch_recovery_owner` is upgraded
    //   from `'unclaimed'` to `hash('student-a')`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1846-1857`.
    test(
      'CT-04b: unowned active legacy data with previousAccount matching target binds directly without moving to unclaimed',
      () async {
        final ownedLegacy = notebookWith('owned-legacy').encode();
        final hashA = AccountIdentity.hash('student-a');
        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'notebook_v1': ownedLegacy,
              'journal_account_switch_recovery_owner': 'unclaimed',
            });
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount(
          'student-a',
          previousAccount: ' student-a ',
        );

        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'owned-legacy',
        );
        expect(await fixture.readRawString('journal_account_owner'), hashA);
        expect(
          await fixture.containsRaw('journal_account_archive_unclaimed'),
          isFalse,
        );
        expect(
          await fixture.readRawString('journal_account_switch_recovery_owner'),
          hashA,
        );
      },
    );

    // CT-04c (R1-A1 / Astra B4)
    // Why raw keys only:
    //   Outer key `journal_account_archive_<B>` containing tampered inner JSON
    //   `owner: hash(A)` can only be fabricated via raw key injection.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, `notebook_v1=note-A`,
    //   `journal_account_archive_<B>` has inner `owner: hash(A)` and `note-B`.
    // Operations:
    //   `activateAccount('B', previousAccount: 'A')`.
    // Assertions:
    //   Throws `StateError('账号本机记录归属不一致')`; active owner stays `hash(A)`,
    //   active `notebook_v1` stays `note-A`, and `journal_account_switch` is not
    //   written.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1869-1874`.
    test(
      'CT-04c: archive with inner owner mismatched against target rejects switch with StateError and preserves active scope',
      () async {
        final hashA = AccountIdentity.hash('A');
        final hashB = AccountIdentity.hash('B');
        final noteA = notebookWith('note-A').encode();
        final noteB = notebookWith('note-B').encode();
        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'notebook_v1': noteA,
            'journal_account_archive_$hashB': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': noteB},
            ),
          },
        );
        addTearDown(fixture.dispose);

        await expectLater(
          fixture.repository.activateAccount('B', previousAccount: 'A'),
          throwsA(
            isA<StateError>().having(
              (StateError e) => e.message,
              'message',
              '账号本机记录归属不一致',
            ),
          ),
        );

        expect(await fixture.readRawString('journal_account_owner'), hashA);
        expect(await fixture.readRawString('notebook_v1'), noteA);
        expect(await fixture.containsRaw('journal_account_switch'), isFalse);
      },
    );

    // CT-05-legacy (R1-A2 / Astra B4)
    // Why raw keys only:
    //   Behavioral layer checks warnings/exceptions/export fence without reading
    //   physical backup slots. Pinning exact key names
    //   (`notebook_v1_recovery_backup`, `notebook_v1_recovery_backups`), exact
    //   raw bytes, duplicate suppression, and 3-slot insertion order requires
    //   raw key inspection.
    // Preconditions:
    //   Activated owner A; sequentially seed `notebook_v1` with `raw1`, `raw1`
    //   (dup), `raw2`, `raw3`, `raw4`, then `raw5`.
    // Operations:
    //   `loadNotebook()` after each seed.
    // Assertions:
    //   Primary slot holds `raw1`; duplicate `raw1` does not add history slot;
    //   history list holds `[raw2, raw3, raw4]` in exact insertion order; 5th
    //   distinct `raw5` throws `StateError` without modifying primary/history
    //   slots and leaves `notebook_v1 == raw5`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:2697-2722`.
    test(
      'CT-05-legacy: physical recovery primary slot and 3 history slots preserve exact raw bytes and insertion order',
      () async {
        final hashA = AccountIdentity.hash('A');
        const raw1 = '{damaged-byte-slot-1';
        const raw2 = '{damaged-byte-slot-2';
        const raw3 = '{damaged-byte-slot-3';
        const raw4 = '{damaged-byte-slot-4';
        const raw5 = '{damaged-byte-slot-5-overflow';

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{'journal_account_owner': hashA, 'notebook_v1': raw1},
        );
        addTearDown(fixture.dispose);

        expect((await fixture.repository.loadNotebook()).entries, isEmpty);
        expect(
          await fixture.readRawString('notebook_v1_recovery_backup'),
          raw1,
        );
        expect(
          await fixture.readRawStringList('notebook_v1_recovery_backups'),
          isNull,
        );

        // Duplicate raw1 must not allocate a history slot.
        await fixture.writeRaw('notebook_v1', raw1);
        expect((await fixture.repository.loadNotebook()).entries, isEmpty);
        expect(
          await fixture.readRawStringList('notebook_v1_recovery_backups'),
          isNull,
        );

        for (final raw in const <String>[raw2, raw3, raw4]) {
          await fixture.writeRaw('notebook_v1', raw);
          expect((await fixture.repository.loadNotebook()).entries, isEmpty);
        }
        expect(
          await fixture.readRawString('notebook_v1_recovery_backup'),
          raw1,
        );
        expect(
          await fixture.readRawStringList('notebook_v1_recovery_backups'),
          const <String>[raw2, raw3, raw4],
        );

        // 5th distinct damaged payload hits the 3-slot history cap.
        await fixture.writeRaw('notebook_v1', raw5);
        await expectLater(fixture.repository.loadNotebook(), throwsStateError);
        expect(
          await fixture.readRawString('notebook_v1_recovery_backup'),
          raw1,
        );
        expect(
          await fixture.readRawStringList('notebook_v1_recovery_backups'),
          const <String>[raw2, raw3, raw4],
        );
        expect(await fixture.readRawString('notebook_v1'), raw5);
      },
    );

    // CT-07a (R1-A2 / R2-Q2 / Astra B4)
    // Why raw keys only:
    //   Directly seeds physical `journal_account_unverified_active_<A>` and
    //   `journal_account_archive_<A>` with matching `notebook_v1`, mismatched
    //   `pinned_assignments_v2`, and non-whitelist `secret_fixture`.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, archive has `notebook_v1=noteA` +
    //   `pinned_assignments_v2=pinsA`; `unverifiedActive` has matching `noteA`,
    //   mismatched `pinsB`, and non-whitelist `secret_fixture`.
    // Operations:
    //   `readCheckpointRecoveryCopies('A', canCommit: true)`.
    // Assertions:
    //   `unverifiedActive` copy state is `partial`; `data` contains only
    //   `notebook_v1` (accepted) and omits both mismatched `pinned_assignments_v2`
    //   and non-whitelist `secret_fixture`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:2156-2191,2235-2278`.
    test(
      'CT-07a: unverifiedActive recovery export yields partial for mixed match/mismatch and excludes non-whitelist keys',
      () async {
        final hashA = AccountIdentity.hash('A');
        final noteA = notebookWith('corroborated-note').encode();
        final pinsA = PinnedAssignments(
          keys: const <String>['work-a'],
          manuallyOrdered: true,
        ).encode();
        final pinsB = PinnedAssignments(
          keys: const <String>['work-b'],
          manuallyOrdered: true,
        ).encode();

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{
                'notebook_v1': noteA,
                'pinned_assignments_v2': pinsA,
              },
            ),
            'journal_account_unverified_active_$hashA':
                archiveJson(hashA, <String, Object?>{
                  'notebook_v1': noteA,
                  'pinned_assignments_v2': pinsB,
                  'secret_fixture': 'never-export',
                }, trusted: false),
          },
        );
        addTearDown(fixture.dispose);

        final bundle = await fixture.repository.readCheckpointRecoveryCopies(
          'A',
          canCommit: () async => true,
        );
        expect(bundle, isNotNull);
        final copy = bundle!.copies.single;
        expect(copy.source, CheckpointRecoverySource.unverifiedActive);
        expect(copy.state, CheckpointRecoveryState.partial);
        expect(copy.fingerprint, isNotNull);
        expect(copy.data?.keys.toSet(), const <String>{'notebook_v1'});
        expect(jsonEncode(copy.data), contains('corroborated-note'));
        expect(jsonEncode(copy.data), isNot(contains('work-b')));
        expect(jsonEncode(copy.data), isNot(contains('never-export')));
      },
    );

    // CT-07b (R1-A2 / R2-Q2 / Astra B4)
    // Why raw keys only:
    //   Seeds physical `journal_account_unverified_active_<A>` with all
    //   whitelisted fields matching formal archive plus a non-whitelist
    //   `secret_fixture` key.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, archive & `unverifiedActive` both have
    //   identical `notebook_v1`; `unverifiedActive` also has `secret_fixture`.
    // Operations:
    //   `readCheckpointRecoveryCopies('A', canCommit: true)`.
    // Assertions:
    //   State stays `verified` (non-whitelist key is omitted without downgrading
    //   status to `partial`), and `secret_fixture` is excluded from `data`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:2236-2245,2264-2267`.
    test(
      'CT-07b: unverifiedActive recovery export stays verified when all whitelisted fields match even if non-whitelist secret_fixture is present',
      () async {
        final hashA = AccountIdentity.hash('A');
        final noteA = notebookWith('all-match-note').encode();

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': noteA},
            ),
            'journal_account_unverified_active_$hashA': archiveJson(
              hashA,
              <String, Object?>{
                'notebook_v1': noteA,
                'secret_fixture': 'never-export',
              },
              trusted: false,
            ),
          },
        );
        addTearDown(fixture.dispose);

        final bundle = await fixture.repository.readCheckpointRecoveryCopies(
          'A',
          canCommit: () async => true,
        );
        expect(bundle, isNotNull);
        final copy = bundle!.copies.single;
        expect(copy.source, CheckpointRecoverySource.unverifiedActive);
        expect(copy.state, CheckpointRecoveryState.verified);
        expect(copy.data?.keys.toSet(), const <String>{'notebook_v1'});
        expect(jsonEncode(copy.data), isNot(contains('never-export')));
      },
    );

    // CT-07c (R1-A2 / R2-Q2 / Astra B4)
    // Why raw keys only:
    //   Seeds physical `journal_account_unverified_active_<A>` where every
    //   whitelisted field disagrees with formal `journal_account_archive_<A>`.
    // Preconditions:
    //   Archive has `noteA`; `unverifiedActive` has `noteB` and `pinsB`.
    // Operations:
    //   `readCheckpointRecoveryCopies('A', canCommit: true)`.
    // Assertions:
    //   State is `unverified`, `data` is `null`, and `fingerprint` is `null`.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:2234,2249-2251,2264-2277`.
    test(
      'CT-07c: unverifiedActive recovery export yields unverified with null data when all whitelisted fields mismatch formal archive',
      () async {
        final hashA = AccountIdentity.hash('A');
        final noteA = notebookWith('formal-note').encode();
        final noteB = notebookWith('foreign-note').encode();
        final pinsB = PinnedAssignments(
          keys: const <String>['foreign-pin'],
          manuallyOrdered: true,
        ).encode();

        final fixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': noteA},
            ),
            'journal_account_unverified_active_$hashA': archiveJson(
              hashA,
              <String, Object?>{
                'notebook_v1': noteB,
                'pinned_assignments_v2': pinsB,
              },
            ),
          },
        );
        addTearDown(fixture.dispose);

        final bundle = await fixture.repository.readCheckpointRecoveryCopies(
          'A',
          canCommit: () async => true,
        );
        expect(bundle, isNotNull);
        final copy = bundle!.copies.single;
        expect(copy.source, CheckpointRecoverySource.unverifiedActive);
        expect(copy.state, CheckpointRecoveryState.unverified);
        expect(copy.data, isNull);
        expect(copy.fingerprint, isNull);
      },
    );

    // CT-11 (R1-A4 / R2-Q4 / Astra B4)
    // Why raw keys only:
    //   Historical 1.99.0 `settingsTransaction` checkpoints omit the optional
    //   `local_coursework_state_v1` key in `values`; this physical JSON layout
    //   can only be seeded directly into `journal_account_switch`.
    // Preconditions:
    //   `journal_account_owner=hash(A)`, existing `local_coursework_state_v1`
    //   marking `work-1` locally completed, uncommitted
    //   `cloud_sync_settings_meta_v1='{"unfinished":true}'`, and legacy
    //   `settingsTransaction` checkpoint with the 6 required keys set to `null`
    //   and NO `local_coursework_state_v1`.
    // Operations:
    //   `loadCourseworkState('A')`.
    // Assertions:
    //   Returns existing `completed` state unchanged; physical
    //   `local_coursework_state_v1` untouched; `journal_account_switch` and
    //   uncommitted `cloud_sync_settings_meta_v1` removed; `recoveryWarning` null.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1990-2010,2030-2040`.
    test(
      'CT-11: legacy 1.99.0 settingsTransaction checkpoint omitting local_coursework_state_v1 preserves existing coursework state',
      () async {
        final hashA = AccountIdentity.hash('A');
        final completed = LocalCourseworkState().withLocallyCompleted(
          'work-1',
          const <String>[],
          true,
        );
        final legacySettingsCheckpoint = jsonEncode(<String, Object?>{
          'notebookTransaction': true,
          'settingsTransaction': true,
          'owner': hashA,
          'values': <String, Object?>{
            'cloud_sync_settings_meta_v1': null,
            'notebook_v1': null,
            'cloud_sync_meta_v1': null,
            'pinned_assignments_v2': null,
            'pinned_assignment_ids_v1': null,
            'course_term_preferences_v1': null,
          },
        });

        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              'local_coursework_state_v1': completed.encode(),
              'cloud_sync_settings_meta_v1': '{"unfinished":true}',
              'journal_account_switch': legacySettingsCheckpoint,
            });
        addTearDown(fixture.dispose);

        expect(await fixture.repository.loadCourseworkState('A'), completed);
        expect(
          await fixture.readRawString('local_coursework_state_v1'),
          completed.encode(),
        );
        expect(await fixture.containsRaw('journal_account_switch'), isFalse);
        expect(
          await fixture.containsRaw('cloud_sync_settings_meta_v1'),
          isFalse,
        );
        expect(fixture.repository.recoveryWarning, isNull);
      },
    );

    // CT-12-legacy (R1-A7 / R2-Q3 / Astra B4)
    // Why raw keys only:
    //   Production notification transactions only write v2 journals with an
    //   explicit `category` field. Seeding a v1 journal (`version: 1`, no
    //   `category` key) in `notification_schedule_v2_journal_assignments`
    //   requires raw key injection.
    // Preconditions:
    //   Part 1: v1 staging journal (`oldIds: [501], newIds: [2000000502]`),
    //   matching `active=[501]`, pending `2000000502` has NULL payload (no OS
    //   payload evidence proving ownership).
    //   Part 2: same v1 staging journal, pending `2000000502` has payload
    //   `'a:work-502'` proving `'assignments'` ownership.
    // Operations:
    //   `notificationService.recoverPendingSchedules()`.
    // Assertions:
    //   Part 1 throws `StateError`, cancels zero notifications, preserves raw
    //   v1 journal and `lastWarning` mentions missing ownership evidence.
    //   Part 2 succeeds, cancels only `2000000502`, keeps `501`, and removes
    //   the v1 journal.
    // Pinned baseline branches:
    //   `local_notification_transactions.dart:714-715,870-924,931-933`.
    test(
      'CT-12-legacy: v1 notification journal without category requires OS-visible payload evidence before cleanup',
      () async {
        final v1Journal = jsonEncode(<String, Object>{
          'version': 1,
          'phase': 'staging',
          'oldIds': const <int>[501],
          'newIds': const <int>[2000000502],
        });

        // Part 1: missing OS-visible payload evidence -> refuse & preserve.
        final withoutEvidence = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'notification_schedule_v2_active_assignments': const <String>[
              '501',
            ],
            'notification_schedule_v2_journal_assignments': v1Journal,
          },
        );
        addTearDown(withoutEvidence.dispose);
        withoutEvidence.seedPendingNotification(
          const ContractPendingNotification(id: 501, payload: null),
        );
        withoutEvidence.seedPendingNotification(
          const ContractPendingNotification(id: 2000000502, payload: null),
        );

        await expectLater(
          withoutEvidence.notificationService.recoverPendingSchedules(),
          throwsStateError,
        );
        expect(withoutEvidence.cancelledNotificationIds, isEmpty);
        expect(withoutEvidence.pendingNotificationIds, const <int>{
          501,
          2000000502,
        });
        expect(
          await withoutEvidence.readRawString(
            'notification_schedule_v2_journal_assignments',
          ),
          v1Journal,
        );
        expect(
          withoutEvidence.notificationService.lastWarning,
          contains('缺少类别归属证据'),
        );

        // Part 2: OS-visible payload proves assignments category -> cleanup runs.
        final withEvidence = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'notification_schedule_v2_active_assignments': const <String>[
              '501',
            ],
            'notification_schedule_v2_journal_assignments': v1Journal,
          },
        );
        addTearDown(withEvidence.dispose);
        withEvidence.seedPendingNotification(
          const ContractPendingNotification(id: 501, payload: 'a:work-501'),
        );
        withEvidence.seedPendingNotification(
          const ContractPendingNotification(
            id: 2000000502,
            payload: 'a:work-502',
          ),
        );

        await withEvidence.notificationService.recoverPendingSchedules();
        expect(withEvidence.cancelledNotificationIds, const <int>[2000000502]);
        expect(withEvidence.pendingNotificationIds, const <int>{501});
        expect(
          await withEvidence.containsRaw(
            'notification_schedule_v2_journal_assignments',
          ),
          isFalse,
        );
      },
    );

    // CT-13-legacy (R1-A7 / R2-Q3 / Astra B4)
    // Why raw keys only:
    //   Typed `NotificationScheduleJournal` objects cannot express semantically
    //   equal JSON differing by key order or a single trailing byte. Only raw
    //   string interception on `notification_schedule_v2_journal_assignments`
    //   proves exact JSON byte comparison on both `committedRaw` and `stagingRaw`.
    // Preconditions:
    //   Seed active old assignment notification `601` (`a:old`) and trigger
    //   `rescheduleAssignments` with 3 one-shot raw commit write faults:
    //   (1) Disk has semantically identical `committed` JSON with keys reordered;
    //   (2) Disk has semantically identical `staging` JSON with 1 extra byte (` `);
    //   (3) Disk preserves exact untouched `stagingRaw`.
    // Operations:
    //   `notificationService.rescheduleAssignments([assignment], offsetsMinutes: [30])`.
    // Assertions:
    //   (1) Reordered `committed` bytes fail `persisted == committedRaw` ->
    //       `lastWarning` reports unverified commit state, zero cancellations,
    //       keeps both batches and preserves raw journal;
    //   (2) 1-byte altered `staging` fails `persisted != stagingRaw` ->
    //       `lastWarning` reports unverified commit state, zero cancellations,
    //       keeps both batches and preserves raw journal;
    //   (3) Untouched exact `stagingRaw` passes byte check, cancels newly
    //       scheduled IDs, keeps old `601`, and removes journal.
    // Pinned baseline branches:
    //   `local_notification_transactions.dart:472-481,493-504`.
    test(
      'CT-13-legacy: outer commit ACK-loss read-back enforces exact JSON byte equality for committed and staging records',
      () async {
        final targetAssignment = sampleAssignment(id: 'cx:work:13:1:legacy');

        // Sub-case 1: semantically equal committed JSON with reordered keys -> mismatch.
        final reorderedCommittedFixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'notification_schedule_v2_active_assignments': const <String>[
                '601',
              ],
            });
        addTearDown(reorderedCommittedFixture.dispose);
        reorderedCommittedFixture.seedPendingNotification(
          const ContractPendingNotification(id: 601, payload: 'a:old'),
        );
        String? capturedReorderedCommitted;
        reorderedCommittedFixture.store.configureRawCommitFault((
          String committedRaw,
          String? currentRaw,
        ) {
          final decoded = jsonDecode(committedRaw) as Map<String, dynamic>;
          // Same semantic fields & values, different key order (`phase` first).
          final reordered = jsonEncode(<String, Object?>{
            'phase': decoded['phase'],
            'version': decoded['version'],
            'category': decoded['category'],
            'oldIds': decoded['oldIds'],
            'newIds': decoded['newIds'],
          });
          expect(reordered, isNot(committedRaw));
          capturedReorderedCommitted = reordered;
          return reordered;
        });

        await reorderedCommittedFixture.notificationService
            .rescheduleAssignments(
              <Assignment>[targetAssignment],
              offsetsMinutes: const <int>[30],
            );
        expect(
          reorderedCommittedFixture.notificationService.lastWarning,
          allOf(contains('提醒提交状态无法核实'), contains('无法确认事务记录当前状态')),
        );
        expect(reorderedCommittedFixture.cancelledNotificationIds, isEmpty);
        expect(
          reorderedCommittedFixture.pendingNotificationIds.length,
          greaterThan(1),
        );
        expect(
          await reorderedCommittedFixture.readRawString(
            'notification_schedule_v2_journal_assignments',
          ),
          capturedReorderedCommitted,
        );

        // Sub-case 2: semantically equal staging JSON with 1 trailing byte -> mismatch.
        final alteredStagingFixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'notification_schedule_v2_active_assignments': const <String>[
              '601',
            ],
          },
        );
        addTearDown(alteredStagingFixture.dispose);
        alteredStagingFixture.seedPendingNotification(
          const ContractPendingNotification(id: 601, payload: 'a:old'),
        );
        String? capturedAlteredStaging;
        alteredStagingFixture.store.configureRawCommitFault((
          String committedRaw,
          String? currentRaw,
        ) {
          expect(currentRaw, isNotNull);
          capturedAlteredStaging = '$currentRaw ';
          return capturedAlteredStaging;
        });

        await alteredStagingFixture.notificationService.rescheduleAssignments(
          <Assignment>[targetAssignment],
          offsetsMinutes: const <int>[30],
        );
        expect(
          alteredStagingFixture.notificationService.lastWarning,
          allOf(contains('提醒提交状态无法核实'), contains('无法确认事务记录当前状态')),
        );
        expect(alteredStagingFixture.cancelledNotificationIds, isEmpty);
        expect(
          alteredStagingFixture.pendingNotificationIds.length,
          greaterThan(1),
        );
        expect(
          await alteredStagingFixture.readRawString(
            'notification_schedule_v2_journal_assignments',
          ),
          capturedAlteredStaging,
        );

        // Sub-case 3: exact untouched stagingRaw -> compensates by cancelling newIds and clearing journal.
        final exactStagingFixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'notification_schedule_v2_active_assignments': const <String>[
              '601',
            ],
          },
        );
        addTearDown(exactStagingFixture.dispose);
        exactStagingFixture.seedPendingNotification(
          const ContractPendingNotification(id: 601, payload: 'a:old'),
        );
        exactStagingFixture.store.configureRawCommitFault(
          (String committedRaw, String? currentRaw) => null,
        );

        await exactStagingFixture.notificationService.rescheduleAssignments(
          <Assignment>[targetAssignment],
          offsetsMinutes: const <int>[30],
        );
        expect(
          exactStagingFixture.notificationService.lastWarning,
          isNot(contains('提醒提交状态无法核实')),
        );
        expect(exactStagingFixture.cancelledNotificationIds, isNotEmpty);
        expect(exactStagingFixture.pendingNotificationIds, const <int>{601});
        expect(
          await exactStagingFixture.containsRaw(
            'notification_schedule_v2_journal_assignments',
          ),
          isFalse,
        );
      },
    );

    // CT-14-legacy (R1-B4 / Astra B4)
    // Why raw keys only:
    //   Production code only writes `chaoxing_journal_v2`. Seeding v1 keys
    //   (`local_assignments`, `local_hidden_completed_assignment_ids`,
    //   `local_last_sync_at`) with legacy `snzl:` entries and asserting removal
    //   of all three v1 keys alongside creation of `chaoxing_journal_v2` can
    //   only be done with raw keys.
    // Preconditions:
    //   Part 1 (mixed): `local_assignments` contains `snzl:legacy-1`, pending
    //   `cx:pending-1`, server-completed `cx:done-1` (with `completedAt`), and
    //   submitted `cx:sub-1`; `local_hidden_completed_assignment_ids` contains
    //   `snzl:legacy-1`, `cx:sub-1`, and `cx:manual-hide`; `local_last_sync_at`
    //   is set.
    //   Part 2 (foreignOnly): `local_assignments` has ONLY `snzl:only-1` with
    //   `local_last_sync_at` set.
    // Operations:
    //   `repository.loadJournal()`.
    // Assertions:
    //   Part 1 drops `snzl:` from items and hidden, adds server-completed
    //   `cx:done-1` to hidden, removes `cx:sub-1` from hidden, retains
    //   `lastSyncAt`, writes `chaoxing_journal_v2`, and deletes all 3 v1 keys.
    //   Part 2 yields empty items/hidden and `lastSyncAt == null`, writes
    //   `chaoxing_journal_v2`, and deletes all 3 v1 keys.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:2602-2645`.
    test(
      'CT-14-legacy: v1 local_assignments migration strips snzl: records and hidden IDs, writes chaoxing_journal_v2, removes v1 keys, and nulls lastSyncAt when foreignOnly',
      () async {
        final hashA = AccountIdentity.hash('A');
        final syncTime = DateTime.utc(2026, 12, 1, 9, 30);
        final legacyMixed = <Map<String, dynamic>>[
          sampleAssignment(id: 'snzl:legacy-1').toJson(),
          sampleAssignment(id: 'cx:pending-1').toJson(),
          sampleAssignment(
            id: 'cx:done-1',
            status: 'completed',
            completedAt: DateTime.utc(2026, 12, 1, 8, 0),
          ).toJson(),
          sampleAssignment(id: 'cx:sub-1', status: 'submitted').toJson(),
        ];

        final mixedFixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'local_assignments': jsonEncode(legacyMixed),
            'local_hidden_completed_assignment_ids': const <String>[
              'snzl:legacy-1',
              'cx:sub-1',
              'cx:manual-hide',
            ],
            'local_last_sync_at': syncTime.toIso8601String(),
          },
        );
        addTearDown(mixedFixture.dispose);

        final migrated = await mixedFixture.repository.loadJournal();
        // `loadJournal()` returns visible (non-hidden) assignments; server-completed
        // `cx:done-1` is auto-added to `hidden` during v1->v2 migration.
        expect(migrated.map((Assignment a) => a.id).toList(), const <String>[
          'cx:pending-1',
          'cx:sub-1',
        ]);
        expect(
          (await mixedFixture.repository.loadHiddenAssignments())
              .map((Assignment a) => a.id)
              .toSet(),
          const <String>{'cx:done-1'},
        );
        expect((await mixedFixture.repository.lastSyncAt())?.toUtc(), syncTime);
        final rawV2 = await mixedFixture.readRawString('chaoxing_journal_v2');
        expect(rawV2, isNotNull);
        final decodedV2 = jsonDecode(rawV2!) as Map<String, dynamic>;
        expect(
          (decodedV2['records'] as List<dynamic>)
              .map((dynamic r) => (r as Map<String, dynamic>)['id'])
              .toList(),
          const <String>['cx:pending-1', 'cx:done-1', 'cx:sub-1'],
        );
        expect(
          Set<String>.from(decodedV2['hidden'] as List<dynamic>),
          const <String>{'cx:manual-hide', 'cx:done-1'},
        );
        expect(await mixedFixture.containsRaw('local_assignments'), isFalse);
        expect(
          await mixedFixture.containsRaw(
            'local_hidden_completed_assignment_ids',
          ),
          isFalse,
        );
        expect(await mixedFixture.containsRaw('local_last_sync_at'), isFalse);

        // Part 2: foreignOnly (all records have `snzl:` prefix) resets lastSyncAt to null.
        final foreignOnlyFixture = await LegacyPrefsContractFixture.create(
          <String, Object>{
            'journal_account_owner': hashA,
            'local_assignments': jsonEncode(<Map<String, dynamic>>[
              sampleAssignment(id: 'snzl:only-1').toJson(),
            ]),
            'local_hidden_completed_assignment_ids': const <String>[
              'snzl:only-1',
            ],
            'local_last_sync_at': syncTime.toIso8601String(),
          },
        );
        addTearDown(foreignOnlyFixture.dispose);

        final foreignMigrated = await foreignOnlyFixture.repository
            .loadJournal();
        expect(foreignMigrated, isEmpty);
        expect(
          await foreignOnlyFixture.repository.loadHiddenAssignments(),
          isEmpty,
        );
        expect(await foreignOnlyFixture.repository.lastSyncAt(), isNull);
        final foreignRawV2 = await foreignOnlyFixture.readRawString(
          'chaoxing_journal_v2',
        );
        expect(foreignRawV2, isNotNull);
        final decodedForeignV2 =
            jsonDecode(foreignRawV2!) as Map<String, dynamic>;
        expect(decodedForeignV2['records'], isEmpty);
        expect(decodedForeignV2['hidden'], isEmpty);
        expect(decodedForeignV2['lastSync'], isNull);
        expect(
          await foreignOnlyFixture.containsRaw('local_assignments'),
          isFalse,
        );
        expect(
          await foreignOnlyFixture.containsRaw(
            'local_hidden_completed_assignment_ids',
          ),
          isFalse,
        );
        expect(
          await foreignOnlyFixture.containsRaw('local_last_sync_at'),
          isFalse,
        );
      },
    );

    // Existing baseline issue-b probe test (Ruling P2-7 #1, P0 pending dedicated
    // post-C2 fix checkpoint — DO NOT modify production code in P2 Part 1!).
    //
    // Why raw keys only:
    //   Reproduces the exact physical cross-account corruption fixture from
    //   Astra's baseline issue-b assessment (`owner=A`, formal archives for A
    //   and B, raw `notebook_v1=only-B`, damaged `journal_account_switch`).
    // Preconditions:
    //   `journal_account_owner=hash(A)`, `journal_account_archive_<A>=only-A`,
    //   `journal_account_archive_<B>=only-B`, raw `notebook_v1=only-B`,
    //   `journal_account_switch='{damaged-switch'`.
    // Operations:
    //   First `activateAccount('A')` followed immediately by `loadNotebook()`
    //   (WITHOUT switching to B first).
    // Assertions (pinned to CURRENT baseline behavior per P2-7 #1 & #4):
    //   Because `activateAccount('A')` hits `if (current == target) return;`
    //   at `local_assignment_repository.dart:1841` right after handling the
    //   damaged switch checkpoint, `loadNotebook()` CURRENTLY exposes B's
    //   `only-B` notebook to account A while `journal_account_archive_<A>`
    //   still holds `only-A` and `_switchRecoveryOwnerKey` is set to `hash(A)`.
    //   NOTE: This is an acknowledged pre-existing P0 issue (baseline issue b)
    //   awaiting a dedicated post-C2 fix checkpoint per ruling P2-7 #2/#4.
    // Pinned baseline branches:
    //   `local_assignment_repository.dart:1838-1841`.
    test(
      'Issue-b fixed (ruling P2-7 resolved): first activateAccount(A) after damaged switch with B raw notebook quarantines B notebook and restores A formal archive',
      () async {
        final hashA = AccountIdentity.hash('A');
        final hashB = AccountIdentity.hash('B');
        final onlyA = notebookWith('only-A').encode();
        final onlyB = notebookWith('only-B').encode();
        final formalA = archiveJson(hashA, <String, Object?>{
          'notebook_v1': onlyA,
        });
        final formalB = archiveJson(hashB, <String, Object?>{
          'notebook_v1': onlyB,
        });

        final fixture =
            await LegacyPrefsContractFixture.create(<String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': formalA,
              'journal_account_archive_$hashB': formalB,
              'notebook_v1': onlyB,
              'journal_account_switch': '{damaged-switch',
            });
        addTearDown(fixture.dispose);

        await fixture.repository.activateAccount('A');
        final loadedOnFirstActivate = await fixture.repository.loadNotebook();

        expect(loadedOnFirstActivate.entries.single.id, 'only-A');
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
        expect(
          await fixture.containsRaw('journal_account_switch_recovery_owner'),
          isFalse,
        );
        expect(
          await fixture.readRawString('journal_account_archive_$hashA'),
          formalA,
        );
        final quarantined = await fixture.readRawString(
          'journal_account_unverified_active_$hashA',
        );
        expect(quarantined, isNotNull);
        expect(
          ((jsonDecode(quarantined!) as Map<String, dynamic>)['values']
              as Map<String, dynamic>)['notebook_v1'],
          onlyB,
        );
      },
    );

    group('Issue-b v2.7.0 forward-quarantine & provenance contracts', () {
      test(
        'W0..W9 16-point physical crash matrix (before & afterCommit) always settles cleanly with zero cross-account leak',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final onlyA = notebookWith('only-A').encode();
          final onlyB = notebookWith('only-B').encode();
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': onlyB,
          });

          final crashPoints =
              <
                ({
                  String label,
                  String key,
                  String op,
                  int occurrence,
                  bool afterCommit,
                })
              >[
                (
                  label: 'W1-before',
                  key: 'journal_account_switch_recovery_backup',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W1-after',
                  key: 'journal_account_switch_recovery_backup',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W2a-before',
                  key: 'journal_account_switch_recovery_owner',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W2a-after',
                  key: 'journal_account_switch_recovery_owner',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W2b-before',
                  key: 'journal_account_switch_recovery_state_v1',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W2b-after',
                  key: 'journal_account_switch_recovery_state_v1',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W3-before',
                  key: 'journal_account_switch',
                  op: 'remove',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W3-after',
                  key: 'journal_account_switch',
                  op: 'remove',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W4-before',
                  key: 'journal_account_unverified_active_$hashA',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W4-after',
                  key: 'journal_account_unverified_active_$hashA',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W5-before',
                  key: 'journal_account_switch',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W5-after',
                  key: 'journal_account_switch',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W6-notebook-before',
                  key: 'notebook_v1',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W6-owner-after',
                  key: 'journal_account_owner',
                  op: 'set',
                  occurrence: 1,
                  afterCommit: true,
                ),
                (
                  label: 'W7-before',
                  key: 'journal_account_switch_recovery_state_v1',
                  op: 'set',
                  occurrence: 2,
                  afterCommit: false,
                ),
                (
                  label: 'W7-after',
                  key: 'journal_account_switch_recovery_state_v1',
                  op: 'set',
                  occurrence: 2,
                  afterCommit: true,
                ),
                (
                  label: 'W8-before',
                  key: 'journal_account_switch',
                  op: 'remove',
                  occurrence: 2,
                  afterCommit: false,
                ),
                (
                  label: 'W8-after',
                  key: 'journal_account_switch',
                  op: 'remove',
                  occurrence: 2,
                  afterCommit: true,
                ),
                (
                  label: 'W9-before',
                  key: 'journal_account_switch_recovery_owner',
                  op: 'remove',
                  occurrence: 1,
                  afterCommit: false,
                ),
                (
                  label: 'W9-after',
                  key: 'journal_account_switch_recovery_owner',
                  op: 'remove',
                  occurrence: 1,
                  afterCommit: true,
                ),
              ];

          for (final point in crashPoints) {
            final fixture =
                await LegacyPrefsContractFixture.create(<String, Object>{
                  'journal_account_owner': hashA,
                  'journal_account_archive_$hashA': formalA,
                  'journal_account_archive_$hashB': formalB,
                  'notebook_v1': onlyB,
                  'journal_account_switch': '{damaged-switch',
                });
            try {
              fixture.store.armPhysicalInterrupt(
                unprefixedKey: point.key,
                op: point.op,
                occurrence: point.occurrence,
                afterCommit: point.afterCommit,
              );
              try {
                await fixture.repository.activateAccount('A');
              } on Object {
                // Expected physical crash at injected step.
              }
              final crashImage = fixture.store
                  .takeCapturedPhysicalInterruptImage();
              expect(
                crashImage,
                isNotNull,
                reason: '${point.label} must trigger physical interrupt',
              );

              // Cold restart from exact captured crash disk image.
              await fixture.reopenFromImage(crashImage!);

              // Before W8 settles, non-activation reads MUST stay fenced!
              if (!point.label.startsWith('W8-after') &&
                  !point.label.startsWith('W9-')) {
                await expectLater(
                  fixture.repository.loadNotebook(),
                  throwsStateError,
                  reason:
                      '${point.label}: active scope must stay fenced before W8',
                );
              }

              // Retry activation completes W0..W9 cleanly.
              await fixture.repository.activateAccount('A');
              expect(
                (await fixture.repository.loadNotebook()).entries.single.id,
                'only-A',
                reason: '${point.label}: A must recover formal only-A',
              );
              expect(
                fixture.repository.syncCheckpointNeedsRecovery,
                isTrue,
                reason: '${point.label}: A must still require recovery ack',
              );
              expect(
                await fixture.containsRaw('journal_account_switch'),
                isFalse,
                reason: '${point.label}: switch checkpoint must be removed',
              );
              expect(
                await fixture.readRawString('journal_account_archive_$hashA'),
                formalA,
                reason: '${point.label}: formal archive must stay intact',
              );
              final quarantined = await fixture.readRawString(
                'journal_account_unverified_active_$hashA',
              );
              expect(
                quarantined,
                isNotNull,
                reason: '${point.label}: doubtful only-B must be quarantined',
              );
              expect(
                ((jsonDecode(quarantined!) as Map<String, dynamic>)['values']
                    as Map<String, dynamic>)['notebook_v1'],
                onlyB,
                reason: '${point.label}: quarantined content must equal only-B',
              );
              // Dedup check: retrying W4 never creates a duplicate history slot.
              expect(
                await fixture.containsRaw(
                  'journal_account_unverified_history_$hashA',
                ),
                isFalse,
                reason: '${point.label}: W4 retry must not duplicate history',
              );
            } finally {
              await fixture.dispose();
            }
          }
        },
      );

      test(
        'Upgrade-U1..U4: legacy recovery_owner, W0 mid-switch crash, L2 unstamped archives (Policy 1A), and two-step unclaimed crash all fail closed and quarantine',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final onlyA = notebookWith('only-A').encode();
          final onlyB = notebookWith('only-B').encode();
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': onlyB,
          });

          // U1: legacy owner=A + unsettled recovery_owner=A + archives, no _switchKey.
          final u1 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_switch_recovery_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': onlyB,
          });
          addTearDown(u1.dispose);
          await expectLater(u1.repository.loadNotebook(), throwsStateError);
          await u1.repository.activateAccount('A');
          expect(
            (await u1.repository.loadNotebook()).entries.single.id,
            'only-A',
          );
          expect(
            await u1.readRawString('journal_account_unverified_active_$hashA'),
            contains('only-B'),
          );

          // U2 (W0): legacy valid switch checkpoint + unsettled recovery_owner + polluted unstamped archive_A.
          final pollutedArchiveA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyB,
          }, trusted: false);
          final legacySwitchBefore = jsonEncode(<String, Object?>{
            'owner': hashA,
            'values': <String, Object?>{'notebook_v1': onlyB},
          });
          final u2 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_switch_recovery_owner': hashA,
            'journal_account_switch': legacySwitchBefore,
            'journal_account_archive_$hashA': pollutedArchiveA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': onlyB,
          });
          addTearDown(u2.dispose);
          await u2.repository.activateAccount('A');
          expect((await u2.repository.loadNotebook()).entries, isEmpty);
          expect(
            await u2.containsRaw('journal_account_archive_$hashA'),
            isFalse,
          );
          expect(
            await u2.readRawString('journal_account_unverified_active_$hashA'),
            contains('only-B'),
          );

          // U3 (L2 Policy 1A): legacy unstamped multi-account archives with no markers.
          final unstampedA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          }, trusted: false);
          final unstampedB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': onlyB,
          }, trusted: false);
          final u3 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': unstampedA,
            'journal_account_archive_$hashB': unstampedB,
            'notebook_v1': notebookWith('active-legacy-A').encode(),
          });
          addTearDown(u3.dispose);
          await expectLater(u3.repository.loadNotebook(), throwsStateError);
          await u3.repository.activateAccount('A');
          expect((await u3.repository.loadNotebook()).entries, isEmpty);
          expect(
            await u3.containsRaw('journal_account_archive_$hashA'),
            isFalse,
          );
          expect(u3.repository.syncCheckpointNeedsRecovery, isTrue);
          expect(
            await u3.readRawString('journal_account_unverified_active_$hashA'),
            contains('active-legacy-A'),
          );
          expect(
            await u3.readRawString('journal_account_unverified_history_$hashA'),
            contains('only-A'),
          );

          // U4: two-step claim crash (ownerKey == null, recovery_owner == hashA).
          final u4 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_switch_recovery_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'notebook_v1': onlyB,
          });
          addTearDown(u4.dispose);
          await expectLater(u4.repository.loadNotebook(), throwsStateError);
          await u4.repository.activateAccount('A', previousAccount: 'A');
          expect(
            (await u4.repository.loadNotebook()).entries.single.id,
            'only-A',
          );
          expect(
            await u4.readRawString('journal_account_unverified_active_$hashA'),
            contains('only-B'),
          );
        },
      );

      test(
        'CT-07d & Export-E1: unstamped archive cannot corroborate unverifiedActive or non-self-proving primary backup; self-proving sync backup exports cleanly',
        () async {
          final hashA = AccountIdentity.hash('A');
          final noteA = notebookWith('note-A').encode();
          final unstampedArchive = archiveJson(hashA, <String, Object?>{
            'notebook_v1': noteA,
          }, trusted: false);
          final nonSelfProvingPrimary = archiveJson(hashA, <String, Object?>{
            'notebook_v1': noteA,
          }, trusted: false);

          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': unstampedArchive,
              'journal_account_switch_recovery_backup': nonSelfProvingPrimary,
              'journal_account_unverified_active_$hashA': nonSelfProvingPrimary,
            },
          );
          addTearDown(fixture.dispose);

          final bundle = await fixture.repository.readCheckpointRecoveryCopies(
            'A',
            canCommit: () async => true,
          );
          expect(bundle, isNotNull);
          expect(bundle!.copies, hasLength(2));
          for (final copy in bundle.copies) {
            expect(copy.state, CheckpointRecoveryState.unverified);
            expect(copy.data, isNull);
            expect(copy.fingerprint, isNull);
          }

          // Self-proving trusted sync checkpoint backup exports without formal archive.
          final selfProvingSync = jsonEncode(<String, Object?>{
            'notebookTransaction': true,
            'trustedProvenance': 1,
            'owner': hashA,
            'values': <String, Object?>{
              'notebook_v1': noteA,
              'cloud_sync_meta_v1': null,
            },
          });
          final selfFixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'journal_account_switch_recovery_backup': selfProvingSync,
              });
          addTearDown(selfFixture.dispose);
          final selfBundle = await selfFixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true);
          expect(selfBundle, isNotNull);
          expect(
            selfBundle!.copies.single.state,
            CheckpointRecoveryState.verified,
          );
          expect(jsonEncode(selfBundle.copies.single.data), contains('note-A'));
        },
      );

      test(
        'Ack-A1 & Fingerprint-F1: per-account ack isolation protects A raw backup from B, and ack_v2 != bundle_v2',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final onlyA = notebookWith('only-A').encode();
          final onlyB = notebookWith('only-B').encode();
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': onlyB,
          });

          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'journal_account_archive_$hashA': formalA,
                'journal_account_archive_$hashB': formalB,
                'notebook_v1': onlyB,
                'journal_account_switch': '{damaged-for-A',
              });
          addTearDown(fixture.dispose);

          await fixture.repository.activateAccount('A');
          final ackA = fixture.repository.checkpointRecoveryFingerprint!;
          final bundleA = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(ackA, isNot(bundleA.fingerprint));

          // Switch to B: B does NOT inherit A's recovery banner or clear A's backup.
          await fixture.repository.activateAccount('B', previousAccount: 'A');
          expect(fixture.repository.syncCheckpointNeedsRecovery, isFalse);
          expect(fixture.repository.checkpointRecoveryFingerprint, isNull);
          expect(
            await fixture.readRawString(
              'journal_account_switch_recovery_backup',
            ),
            '{damaged-for-A',
          );

          // Simulate legacy unattributed backup while A still requires ack:
          // B confirming must NOT delete the global backup or clear A's ack!
          final stateMap =
              jsonDecode(
                    (await fixture.readRawString(
                      'journal_account_switch_recovery_state_v1',
                    ))!,
                  )
                  as Map<String, dynamic>;
          stateMap['rawBackupPendingOwners'] = <String>[];
          await fixture.writeRaw(
            'journal_account_switch_recovery_state_v1',
            jsonEncode(stateMap),
          );
          await fixture.repository.activateAccount('B');
          final legacyAckForB =
              fixture.repository.checkpointRecoveryFingerprint!;
          expect(
            await fixture.repository.clearCloudCheckpointRecoveryBackup(
              'B',
              fingerprint: legacyAckForB,
              canCommit: () async => true,
            ),
            isTrue,
          );
          expect(
            await fixture.readRawString(
              'journal_account_switch_recovery_backup',
            ),
            '{damaged-for-A',
          );

          // Returning to A still blocks cloud push until A explicitly confirms.
          await fixture.repository.activateAccount('A', previousAccount: 'B');
          expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
          expect(
            await fixture.repository.clearCloudCheckpointRecoveryBackup(
              'A',
              fingerprint: fixture.repository.checkpointRecoveryFingerprint!,
              canCommit: () async => true,
            ),
            isTrue,
          );
          expect(
            await fixture.containsRaw('journal_account_switch_recovery_backup'),
            isFalse,
          );
        },
      );

      test(
        'M7/M8/M9 direct 3-repo bypass fence & runScopedRead block every read/write in both S1 and S2',
        () async {
          final hashA = AccountIdentity.hash('A');
          final onlyB = notebookWith('only-B').encode();
          final s2State = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': null,
            'pendingOwner': hashA,
            'pendingGen': 1,
            'rawBackupPendingOwners': <String>[hashA],
            'accounts': const <String, Object?>{},
          });

          for (final stateCase in <({String name, Map<String, Object> raw})>[
            (
              name: 'S1_DAMAGED_RAW',
              raw: <String, Object>{
                'journal_account_owner': hashA,
                'notebook_v1': onlyB,
                'unfollowed_courses': const <String>['1:2'],
                'reminder_offsets_minutes': const <String>['30'],
                'deadline_channel_v3_auto_migrated_v1': true,
                'sync_server_backoff_until_v1': DateTime.utc(
                  2030,
                  1,
                  1,
                ).toIso8601String(),
                'journal_account_switch': '{damaged-s1',
              },
            ),
            (
              name: 'S2_PENDING_QUARANTINE',
              raw: <String, Object>{
                'journal_account_owner': hashA,
                'notebook_v1': onlyB,
                'unfollowed_courses': const <String>['1:2'],
                'reminder_offsets_minutes': const <String>['30'],
                'deadline_channel_v3_auto_migrated_v1': true,
                'sync_server_backoff_until_v1': DateTime.utc(
                  2030,
                  1,
                  1,
                ).toIso8601String(),
                'journal_account_switch_recovery_state_v1': s2State,
              },
            ),
          ]) {
            final fixture = await LegacyPrefsContractFixture.create(
              stateCase.raw,
            );
            try {
              final syncMeta = fixture.createSyncMetadataRepository();
              final personalDirect = fixture
                  .createPersonalStateDirectWritesRepository();
              final reminderDirect = fixture
                  .createReminderDirectWritesAdapter();

              expect(
                await fixture.repository.checkActiveScopeFence(),
                isTrue,
                reason: stateCase.name,
              );
              await expectLater(
                fixture.repository.loadNotebook(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadHomeFilters(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadPersonalWorkspace(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadCourseNotices(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadCourseChapters(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadJournal(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadCourses(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadAcknowledgedDeadlineChangeIds('A'),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadAllowUrgentNightBreakthrough('A'),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.loadDeadlineChannelId('A'),
                throwsStateError,
              );

              // Sibling direct-write/read repositories (M7/M8/M9).
              await expectLater(
                syncMeta.loadSyncMetadata('A'),
                throwsStateError,
              );
              await expectLater(
                syncMeta.loadAssignmentChanges('A'),
                throwsStateError,
              );
              await expectLater(
                syncMeta.reloadServerBackoff(),
                throwsStateError,
              );
              final extTs = await syncMeta.loadExternalSyncTimestamps('A');
              expect(extTs.switchCheckpointPresent, isTrue);
              expect(extTs.ownerMatches, isFalse);
              expect(extTs.syncAttemptAt, isNull);
              expect(extTs.syncDataAt, isNull);
              expect(await syncMeta.reloadPersistedSyncReport('A'), isNull);
              await expectLater(
                personalDirect.loadUnfollowedCourses('A'),
                throwsStateError,
              );
              await expectLater(
                reminderDirect.loadDeadlineChannelV3AutoMigrated('A'),
                throwsStateError,
              );
              await expectLater(
                reminderDirect.loadOffsetsMinutes(),
                throwsStateError,
              );
              await expectLater(
                fixture.repository.runSerializedSideEffect(
                  () async {},
                  canCommit: () async => true,
                ),
                throwsA(isA<StaleSessionWriteException>()),
              );
            } finally {
              await fixture.dispose();
            }
          }
        },
      );

      test(
        'Sample-2A/2B & Phase 2 dismissUnverifiedRecoveryCopy: 5th copy freezes in S2, single-slot dismiss shifts/promotes and unfreezes S2, corrupted recovery_state_v1 fails closed, dirty reload forces retry',
        () async {
          final hashA = AccountIdentity.hash('A');
          final onlyA = notebookWith('only-A').encode();
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          });
          String unverifiedSlot(String id) => archiveJson(
            hashA,
            <String, Object?>{'notebook_v1': notebookWith(id).encode()},
            trusted: false,
          );

          // 4 slots full (1 primary + 3 history) + 5th distinct doubtful active scope.
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': formalA,
              'journal_account_unverified_active_$hashA': unverifiedSlot('s0'),
              'journal_account_unverified_history_$hashA': jsonEncode(<String>[
                unverifiedSlot('s1'),
                unverifiedSlot('s2'),
                unverifiedSlot('s3'),
              ]),
              'notebook_v1': notebookWith('s4-fifth').encode(),
              'journal_account_switch': '{damaged-5th',
            },
          );
          addTearDown(fixture.dispose);

          // 5th distinct copy must freeze in S2 without deleting any of the 4 copies or active s4-fifth.
          await expectLater(
            fixture.repository.activateAccount('A'),
            throwsStateError,
          );
          expect(await fixture.repository.checkActiveScopeFence(), isTrue);
          expect(
            await fixture.readRawString('notebook_v1'),
            notebookWith('s4-fifth').encode(),
          );
          final frozenBundle = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          final unverifiedCopies = frozenBundle.copies
              .where(
                (c) => c.source == CheckpointRecoverySource.unverifiedActive,
              )
              .toList();
          expect(unverifiedCopies, hasLength(4));

          // Wrong fingerprint or wrong owner is rejected with zero mutation.
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'A',
              slot: 0,
              bundleFingerprint: 'stale-fp',
              canCommit: () async => true,
            ),
            isFalse,
          );
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'B',
              slot: 0,
              bundleFingerprint: frozenBundle.fingerprint,
              canCommit: () async => true,
            ),
            isFalse,
          );

          // Phase 2: dismiss slot 0 -> promotes s1 to primary, shifts s2,s3 to history.
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'A',
              slot: 0,
              bundleFingerprint: frozenBundle.fingerprint,
              canCommit: () async => true,
            ),
            isTrue,
          );
          expect(
            await fixture.readRawString(
              'journal_account_unverified_active_$hashA',
            ),
            contains('s1'),
          );
          final shiftedHistory =
              (jsonDecode(
                        (await fixture.readRawString(
                          'journal_account_unverified_history_$hashA',
                        ))!,
                      )
                      as List)
                  .cast<String>();
          expect(shiftedHistory, hasLength(2));
          expect(shiftedHistory[0], contains('s2'));
          expect(shiftedHistory[1], contains('s3'));

          // Now retrying activateAccount('A') unfreezes S2, quarantines s4-fifth into slot 3, and restores only-A!
          await fixture.repository.activateAccount('A');
          expect(await fixture.repository.checkActiveScopeFence(), isFalse);
          expect(
            (await fixture.repository.loadNotebook()).entries.single.id,
            'only-A',
          );
          final afterUnfreezeHistory =
              (jsonDecode(
                        (await fixture.readRawString(
                          'journal_account_unverified_history_$hashA',
                        ))!,
                      )
                      as List)
                  .cast<String>();
          expect(afterUnfreezeHistory, hasLength(3));
          expect(afterUnfreezeHistory[2], contains('s4-fifth'));

          // Dismissing slot 2 removes s3 cleanly without disturbing s1, s2, s4-fifth.
          final afterBundle = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'A',
              slot: 2,
              bundleFingerprint: afterBundle.fingerprint,
              canCommit: () async => true,
            ),
            isTrue,
          );
          final finalHistory =
              (jsonDecode(
                        (await fixture.readRawString(
                          'journal_account_unverified_history_$hashA',
                        ))!,
                      )
                      as List)
                  .cast<String>();
          expect(finalHistory, hasLength(2));
          expect(finalHistory[0], contains('s2'));
          expect(finalHistory[1], contains('s4-fifth'));

          // Corrupted recovery_state_v1 fails closed.
          final corruptStateFixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'notebook_v1': onlyA,
                'journal_account_switch_recovery_state_v1': '{corrupted',
              });
          addTearDown(corruptStateFixture.dispose);
          await expectLater(
            corruptStateFixture.repository.loadNotebook(),
            throwsStateError,
          );
          await expectLater(
            corruptStateFixture.repository.activateAccount('A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          expect(
            await corruptStateFixture.readRawString(
              'journal_account_switch_recovery_backup',
            ),
            '{corrupted',
          );

          // Failed reload during _writeVerified marks cache dirty and forces reload before next op.
          final dirtyFixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'journal_account_archive_$hashA': formalA,
                'notebook_v1': notebookWith('doubtful').encode(),
                'journal_account_switch': '{damaged',
              });
          addTearDown(dirtyFixture.dispose);
          dirtyFixture.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_unverified_active_$hashA',
            op: 'set',
            occurrence: 1,
            afterCommit: false,
            failNextReload: true,
          );
          await expectLater(
            dirtyFixture.repository.activateAccount('A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          final reloadsBefore = dirtyFixture.store.getAllCount;
          await dirtyFixture.repository.activateAccount('A');
          expect(dirtyFixture.store.getAllCount, greaterThan(reloadsBefore));
          expect(
            (await dirtyFixture.repository.loadNotebook()).entries.single.id,
            'only-A',
          );
        },
      );

      test(
        'Fingerprint-F1-PrimaryOnly & HistoryOnly (M10/M11): primary and history unverified slots independently rotate ack_v2 and bundle_v2',
        () async {
          final hashA = AccountIdentity.hash('A');
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith('formal-A').encode(),
          });
          String slotJson(String id) => archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith(id).encode(),
          }, trusted: false);

          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': formalA,
              'journal_account_switch_recovery_state_v1': jsonEncode(
                <String, Object?>{
                  'version': 1,
                  'nextGen': 1,
                  'activeScopeProvenanceOwner': hashA,
                  'rawBackupPendingOwners': <String>[hashA],
                  'accounts': <String, Object?>{
                    hashA: <String, Object?>{'requiresRecoveryAck': true},
                  },
                },
              ),
              'journal_account_unverified_active_$hashA': slotJson('p0'),
              'journal_account_unverified_history_$hashA': jsonEncode(<String>[
                slotJson('h1'),
              ]),
            },
          );
          addTearDown(fixture.dispose);

          await fixture.repository.activateAccount('A');
          final ack0 = fixture.repository.checkpointRecoveryFingerprint!;
          final bundle0 = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(ack0, isNot(bundle0.fingerprint));

          // M10: mutate ONLY primary unverified slot -> both ack_v2 and bundle_v2 rotate.
          await fixture.writeRaw(
            'journal_account_unverified_active_$hashA',
            slotJson('p0-changed'),
          );
          await fixture.repository.activateAccount('A');
          final ack1 = fixture.repository.checkpointRecoveryFingerprint!;
          final bundle1 = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(ack1, isNot(ack0));
          expect(bundle1.fingerprint, isNot(bundle0.fingerprint));

          // M11: mutate ONLY history unverified slot -> both ack_v2 and bundle_v2 rotate.
          await fixture.writeRaw(
            'journal_account_unverified_history_$hashA',
            jsonEncode(<String>[slotJson('h1'), slotJson('h2')]),
          );
          await fixture.repository.activateAccount('A');
          final ack2 = fixture.repository.checkpointRecoveryFingerprint!;
          final bundle2 = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(ack2, isNot(ack1));
          expect(bundle2.fingerprint, isNot(bundle1.fingerprint));
        },
      );

      test(
        'Sample-2A & Sample-2B (M12): strict-equal active scope skips unverified copy while watermark-only diff quarantines, and both survive rejectMarkerRemoval across cold reopen and A->B->A',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final onlyA = notebookWith('only-A').encode();
          final onlyB = notebookWith('only-B').encode();
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': onlyA,
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': onlyB,
          });

          // Sample-2A: strictly equal to formalA (no watermark) + W9 marker removal fails.
          final s2a = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': onlyA,
            'journal_account_switch': '{damaged-2a',
          });
          addTearDown(s2a.dispose);
          s2a.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_switch_recovery_owner',
            op: 'remove',
            occurrence: 1,
            afterCommit: false,
          );
          await s2a.repository.activateAccount('A');
          // Marker remains on disk because W9 failed, and strictly-equal scope created NO unverified copy.
          expect(
            await s2a.readRawString('journal_account_switch_recovery_owner'),
            hashA,
          );
          expect(
            await s2a.containsRaw('journal_account_unverified_active_$hashA'),
            isFalse,
          );
          expect(await s2a.repository.checkActiveScopeFence(), isFalse);
          // Edit -> cold reopen -> A -> B -> A must keep 'A-new' and never mis-quarantine it!
          final editedA = notebookWith('A-new');
          await s2a.repository.saveNotebook(editedA, 'A');
          await s2a.reopenRepository();
          await s2a.repository.activateAccount('A');
          expect(
            (await s2a.repository.loadNotebook()).entries.single.id,
            'A-new',
          );
          await s2a.repository.activateAccount('B', previousAccount: 'A');
          await s2a.repository.activateAccount('A', previousAccount: 'B');
          expect(
            (await s2a.repository.loadNotebook()).entries.single.id,
            'A-new',
          );
          expect(
            await s2a.containsRaw('journal_account_unverified_active_$hashA'),
            isFalse,
          );

          // Sample-2B: notebook equals formalA, ONLY sync_watermarks_v1 has foreign B watermark.
          final foreignWatermark =
              SyncWatermarkState(<String, CourseSyncWatermark>{
                '9:9': CourseSyncWatermark(
                  lastSyncedAtUtc: DateTime.utc(2026, 12, 1, 8),
                  workListEntries: const <String, String>{},
                  cachedDetails: const {},
                ),
              }).encode();
          final s2b = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': onlyA,
            'sync_watermarks_v1': foreignWatermark,
            'journal_account_switch': '{damaged-2b',
          });
          addTearDown(s2b.dispose);
          s2b.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_switch_recovery_owner',
            op: 'remove',
            occurrence: 1,
            afterCommit: false,
          );
          await s2b.repository.activateAccount('A');
          expect(
            await s2b.readRawString('journal_account_unverified_active_$hashA'),
            contains('sync_watermarks_v1'),
          );
          expect(
            (await s2b.repository.loadSyncWatermarks('A')).courses,
            isEmpty,
          );
          await s2b.repository.saveNotebook(editedA, 'A');
          await s2b.reopenRepository();
          await s2b.repository.activateAccount('A');
          await s2b.repository.activateAccount('B', previousAccount: 'A');
          await s2b.repository.activateAccount('A', previousAccount: 'B');
          expect(
            (await s2b.repository.loadNotebook()).entries.single.id,
            'A-new',
          );
        },
      );

      test(
        'R1-01 (P0-01): normal switch rollback and pre-delete crash restore pendingSanitizeGen so retry still sanitizes B once',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final oldWriterSeed = '1' * 64;
          final manualMetaT1 = jsonEncode(<String, Object?>{
            ...CloudSyncMetadata(
              enabled: true,
              vaultId: 'b' * 64,
              localWriterSeed: oldWriterSeed,
              dirtyEntryIds: const <String>{'old-delete'},
              tombstones: <String, DateTime>{
                'old-delete': DateTime.utc(2026, 12, 1, 8),
              },
              itemVersions: <String, CloudSyncItemState>{
                'old-delete': CloudSyncItemState(
                  version: 4,
                  payloadHash: 'a' * 64,
                  deleted: false,
                ),
              },
            ).toJson(),
            'alternateKey': false,
          });
          final settingsMetaT1 = jsonEncode(<String, Object?>{
            'binding': 'b' * 64,
            'cursor': 4,
            'outbox': <String, Object?>{'id': 'stale-outbox'},
          });
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith('only-A').encode(),
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': notebookWith('only-B').encode(),
            'cloud_sync_meta_v1': manualMetaT1,
            'cloud_sync_settings_meta_v1': settingsMetaT1,
          });
          final pendingState = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashB,
            'settledGen': 1,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashB: <String, Object?>{
                'requiresRecoveryAck': false,
                'pendingSanitizeGen': 1,
              },
            },
          });

          // Case 1a: Final _switchKey removal fails once -> forward W5 checkpoint stays fenced in S3 (never rolls back over sanitizedGen).
          final f1 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': pendingState,
          });
          addTearDown(f1.dispose);
          f1.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_switch',
            op: 'remove',
            occurrence: 1,
            afterCommit: false,
          );
          await expectLater(
            f1.repository.activateAccount('B', previousAccount: 'A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          expect(await f1.containsRaw('journal_account_switch'), isTrue);
          expect(await f1.repository.checkActiveScopeFence(), isTrue);
          expect(
            await f1.readRawString('journal_account_archive_$hashA'),
            contains('only-A'),
          );

          // Retry A->B now succeeds and runs one-time T1 sanitize (dirty={}, outbox removed).
          await f1.repository.activateAccount('B', previousAccount: 'A');
          final manualAfter =
              jsonDecode((await f1.readRawString('cloud_sync_meta_v1'))!)
                  as Map;
          final settingsAfter =
              jsonDecode(
                    (await f1.readRawString('cloud_sync_settings_meta_v1'))!,
                  )
                  as Map;
          expect(manualAfter['dirtyEntryIds'], isEmpty);
          expect(manualAfter['tombstones'], isEmpty);
          expect(manualAfter['localWriterSeed'], isNot(oldWriterSeed));
          expect(settingsAfter.containsKey('outbox'), isFalse);

          // Case 1c: After successful sanitize, subsequent B->A->B preserves new tracked edits/dirty without re-sanitizing.
          await f1.repository.saveTrackedNotebook(
            'B',
            (_) => notebookWith('post-rec-B'),
            now: DateTime.utc(2026, 12, 1, 9),
            canCommit: () async => true,
          );
          await f1.repository.activateAccount('A', previousAccount: 'B');
          await f1.repository.activateAccount('B', previousAccount: 'A');
          expect(
            (await f1.repository.loadNotebook()).entries.single.id,
            'post-rec-B',
          );
          final manualAfterRoundTrip =
              jsonDecode((await f1.readRawString('cloud_sync_meta_v1'))!)
                  as Map;
          expect(manualAfterRoundTrip['dirtyEntryIds'], contains('post-rec-B'));

          // Case 1b: Process crash AFTER writing nextState (sanitizedGen=1) and BEFORE deleting _switchKey.
          // Seed exact post-crash disk image (owner=B, recovery_state already consumed sanitizedGen=1, _switchKey still present).
          final consumedState = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': hashB,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashB,
            'settledGen': 1,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashB: <String, Object?>{
                'requiresRecoveryAck': false,
                'sanitizedGen': 1,
                'awaitingSettingsReconcileGen': 1,
              },
            },
          });
          final crashedSwitchCheckpoint = jsonEncode(<String, Object?>{
            'owner': hashA,
            'values': <String, Object?>{
              'notebook_v1': notebookWith('only-A').encode(),
            },
            'hadRecoveryState': true,
            'priorRecoveryStateRaw': pendingState,
          });
          final f2 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashB,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': notebookWith('only-B').encode(),
            'journal_account_switch_recovery_state_v1': consumedState,
            'journal_account_switch': crashedSwitchCheckpoint,
          });
          addTearDown(f2.dispose);
          // Cold restart -> Step D replays before (A) + priorRecoveryStateRaw (pendingSanitizeGen=1), then activates B with one-time sanitize!
          await f2.repository.activateAccount('B', previousAccount: 'A');
          final manualAfterRestart =
              jsonDecode((await f2.readRawString('cloud_sync_meta_v1'))!)
                  as Map;
          final settingsAfterRestart =
              jsonDecode(
                    (await f2.readRawString('cloud_sync_settings_meta_v1'))!,
                  )
                  as Map;
          expect(manualAfterRestart['dirtyEntryIds'], isEmpty);
          expect(manualAfterRestart['tombstones'], isEmpty);
          expect(manualAfterRestart['localWriterSeed'], isNot(oldWriterSeed));
          expect(settingsAfterRestart.containsKey('outbox'), isFalse);
        },
      );

      test(
        'R1-02 (P0-02): upgrade with empty active scope preserves unstamped source archive instead of overwriting with trusted empty',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashC = AccountIdentity.hash('C');
          final soleTodo = notebookWith('sole-A-todo').encode();
          final unstampedA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': soleTodo,
          }, trusted: false);
          final unstampedC = archiveJson(hashC, <String, Object?>{
            'notebook_v1': notebookWith('only-C').encode(),
          }, trusted: false);
          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'journal_account_archive_$hashA': unstampedA,
                'journal_account_archive_$hashC': unstampedC,
              });
          addTearDown(fixture.dispose);

          // Switch to B (no archive) while active scope is completely empty.
          await fixture.repository.activateAccount('B', previousAccount: 'A');
          final archiveAAfter = await fixture.readRawString(
            'journal_account_archive_$hashA',
          );
          expect(archiveAAfter, isNotNull);
          expect(archiveAAfter, contains('sole-A-todo'));
          expect(archiveAAfter, isNot(contains('"trustedProvenance":1')));

          // Later switching back to A quarantines A's unstamped archive losslessly under Policy 1A.
          await fixture.repository.activateAccount('A', previousAccount: 'B');
          expect(
            await fixture.readRawString(
              'journal_account_unverified_active_$hashA',
            ),
            contains('sole-A-todo'),
          );
        },
      );

      test(
        'R1-03 (P0-03): target archive with valid outer JSON/owner but corrupted inner values shape freezes without deleting original',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final corruptedB = jsonEncode(<String, Object?>{
            'owner': hashB,
            'values': <String>['recoverable-list-payload'],
          });
          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'notebook_v1': notebookWith('only-A').encode(),
                'journal_account_archive_$hashB': corruptedB,
              });
          addTearDown(fixture.dispose);

          await expectLater(
            fixture.repository.activateAccount('B', previousAccount: 'A'),
            throwsStateError,
          );
          final remainingArchive = await fixture.readRawString(
            'journal_account_archive_$hashB',
          );
          expect(remainingArchive, corruptedB);
          expect(remainingArchive, contains('recoverable-list-payload'));
          expect(await fixture.readRawString('journal_account_owner'), hashA);
        },
      );

      test(
        'R1-04 (P0-04): Policy 2A logout preserves archives during S5 (awaitingSettingsReconcileGen or pendingPinReconcileIntent) and allows normal clear when settled',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith('only-A').encode(),
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': notebookWith('only-B').encode(),
          });

          // Case 4a: ack cleared, no unverified slots, only S5 awaitingSettingsReconcileGen + baseline remains.
          final s5Baseline = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashA,
            'settledGen': 1,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashA: <String, Object?>{
                'requiresRecoveryAck': false,
                'sanitizedGen': 1,
                'awaitingSettingsReconcileGen': 1,
                'rollbackBaseline': const SettingsRollbackBaseline().toJson(),
              },
            },
          });
          final f4a = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': s5Baseline,
          });
          addTearDown(f4a.dispose);
          await f4a.repository.clearOnLogout();
          expect(
            await f4a.readRawString('journal_account_archive_$hashA'),
            formalA,
          );
          expect(
            await f4a.readRawString('journal_account_archive_$hashB'),
            formalB,
          );
          expect(
            await f4a.readRawString('journal_account_switch_recovery_state_v1'),
            isNotNull,
          );
          expect(await f4a.readRawString('journal_account_owner'), isNull);

          // Case 4b: only S5 pendingPinReconcileIntent remains.
          final s5Intent = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashA,
            'settledGen': 1,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashA: <String, Object?>{
                'requiresRecoveryAck': false,
                'sanitizedGen': 1,
                'pendingPinReconcileIntent': const PendingPinReconcileIntent(
                  gen: 1,
                  awaitingObservationPinKeys: <String>{'cx:exam:1:2:9'},
                ).toJson(),
              },
            },
          });
          final f4b = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': s5Intent,
          });
          addTearDown(f4b.dispose);
          await f4b.repository.clearOnLogout();
          expect(
            await f4b.readRawString('journal_account_archive_$hashA'),
            formalA,
          );
          expect(
            await f4b.readRawString('journal_account_archive_$hashB'),
            formalB,
          );

          // Case 4c: clean settled state (only activeScopeProvenanceOwner + completed sanitizedGen) clears normally.
          final settledClean = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 1,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashA,
            'settledGen': 1,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashA: <String, Object?>{
                'requiresRecoveryAck': false,
                'sanitizedGen': 1,
              },
            },
          });
          final f4c = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': formalA,
            'journal_account_archive_$hashB': formalB,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': settledClean,
          });
          addTearDown(f4c.dispose);
          await f4c.repository.clearOnLogout();
          expect(
            await f4c.readRawString('journal_account_archive_$hashA'),
            isNull,
          );
          expect(
            await f4c.readRawString('journal_account_archive_$hashB'),
            isNull,
          );
        },
      );

      test(
        'R1-06 (P1-06): W0 legacy checkpoint quarantines full before+watermark BEFORE deleting _switchKey so post-W3 crash retains identical snapshot',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final uniqueWm = SyncWatermarkState(<String, CourseSyncWatermark>{
            '77:88': CourseSyncWatermark(
              lastSyncedAtUtc: DateTime.utc(2026, 12, 1, 9),
              workListEntries: const <String, String>{},
              cachedDetails: const {},
            ),
          }).encode();
          final beforeNotebook = notebookWith('w0-before-A').encode();
          final legacyArchiveStripped = archiveJson(hashA, <String, Object?>{
            'notebook_v1': beforeNotebook,
          }, trusted: false);
          final w0Checkpoint = jsonEncode(<String, Object?>{
            'owner': hashA,
            'values': <String, Object?>{
              'notebook_v1': beforeNotebook,
              'sync_watermarks_v1': uniqueWm,
            },
          });
          final baseSeed = <String, Object>{
            'journal_account_owner': hashB,
            'notebook_v1': notebookWith('target-B-active').encode(),
            'journal_account_archive_$hashA': legacyArchiveStripped,
            'journal_account_archive_$hashB': archiveJson(
              hashB,
              <String, Object?>{
                'notebook_v1': notebookWith('formal-B').encode(),
              },
            ),
            'journal_account_switch': w0Checkpoint,
            'journal_account_switch_recovery_owner': hashA,
          };

          // Uninterrupted reference run.
          final ref = await LegacyPrefsContractFixture.create(baseSeed);
          addTearDown(ref.dispose);
          await ref.repository.activateAccount('A');
          final refUnverified = await ref.readRawString(
            'journal_account_unverified_active_$hashA',
          );
          expect(refUnverified, contains('77:88'));

          // Interrupted right AFTER W3 deletes _switchKey (at W5 forward checkpoint write).
          final crashed = await LegacyPrefsContractFixture.create(baseSeed);
          addTearDown(crashed.dispose);
          crashed.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_switch',
            op: 'set',
            occurrence: 1,
            afterCommit: false,
          );
          await expectLater(
            crashed.repository.activateAccount('A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          expect(await crashed.containsRaw('journal_account_switch'), isFalse);
          await crashed.reopenRepository();
          await crashed.repository.activateAccount('A');
          final crashedUnverified = await crashed.readRawString(
            'journal_account_unverified_active_$hashA',
          );
          expect(crashedUnverified, contains('77:88'));
          expect(crashedUnverified, refUnverified);
          expect(
            await crashed.containsRaw(
              'journal_account_unverified_history_$hashA',
            ),
            isFalse,
          );
        },
      );

      test(
        'R1-07 (P1-07): large (>4 MiB) trusted formal archive activates cleanly without hitting unverified export cap',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          // Construct >4.2 MiB valid trusted formal archive for B (2,000 assignments x 2,200B requirementsText).
          final largePayload = 'x' * 2200;
          final bigJournalRaw = jsonEncode(<String, Object?>{
            'schemaVersion': 2,
            'lastSync': '2026-12-01T08:00:00.000Z',
            'records': <Map<String, Object?>>[
              for (var i = 0; i < 2000; i++)
                Assignment(
                  id: 'cx:work:1:2:big_$i',
                  courseName: '高等数学',
                  title: '大作业-$i',
                  deadlineAt: DateTime.utc(2026, 12, 20, 8),
                  deadlineTrusted: true,
                  requirementsText: largePayload,
                  status: 'pending',
                  lastSyncedAt: DateTime.utc(2026, 12, 1, 8),
                ).toJson(),
            ],
            'hidden': const <String>[],
          });
          expect(
            utf8.encode(bigJournalRaw).length,
            greaterThan(4 * 1024 * 1024),
          );
          final largeTrustedB = archiveJson(hashB, <String, Object?>{
            'chaoxing_journal_v2': bigJournalRaw,
          }, trusted: true);
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'notebook_v1': notebookWith('only-A').encode(),
              'journal_account_archive_$hashB': largeTrustedB,
              'journal_account_switch_recovery_state_v1':
                  jsonEncode(<String, Object?>{
                    'version': 1,
                    'nextGen': 0,
                    'activeScopeProvenanceOwner': hashA,
                    'pendingOwner': null,
                    'pendingGen': null,
                    'settledOwner': null,
                    'settledGen': null,
                    'settledLegacyMarkerOwner': null,
                    'rawBackupPendingOwners': const <String>[],
                    'accounts': const <String, Object?>{},
                  }),
            },
          );
          addTearDown(fixture.dispose);

          await fixture.repository.activateAccount('B', previousAccount: 'A');
          expect(await fixture.repository.checkActiveScopeFence(), isFalse);
          expect((await fixture.repository.loadAssignments()).length, 2000);
          expect(
            await fixture.containsRaw(
              'journal_account_unverified_active_$hashB',
            ),
            isFalse,
          );
        },
      );

      test(
        'R1-08-repo (P1-08): full target-account B slots record blockedSlotOwner=B, allow only B to dismiss, and forbid A from reading or deleting B slots',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          String unverifiedB(String id) => archiveJson(hashB, <String, Object?>{
            'notebook_v1': notebookWith(id).encode(),
          }, trusted: false);
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'notebook_v1': notebookWith('clean-A').encode(),
              'journal_account_switch_recovery_state_v1':
                  jsonEncode(<String, Object?>{
                    'version': 1,
                    'nextGen': 0,
                    'activeScopeProvenanceOwner': hashA,
                    'pendingOwner': null,
                    'pendingGen': null,
                    'settledOwner': null,
                    'settledGen': null,
                    'settledLegacyMarkerOwner': null,
                    'rawBackupPendingOwners': const <String>[],
                    'accounts': const <String, Object?>{},
                  }),
              'journal_account_archive_$hashB': unverifiedB('b-5th-unstamped'),
              'journal_account_unverified_active_$hashB': unverifiedB('b0'),
              'journal_account_unverified_history_$hashB': jsonEncode(<String>[
                unverifiedB('b1'),
                unverifiedB('b2'),
                unverifiedB('b3'),
              ]),
            },
          );
          addTearDown(fixture.dispose);

          await expectLater(
            fixture.repository.activateAccount('B', previousAccount: 'A'),
            throwsA(
              isA<QuarantineSlotFullException>().having(
                (e) => e.blockedOwnerHash,
                'blockedOwnerHash',
                hashB,
              ),
            ),
          );
          // A's archive is preserved; active scope is cleared and fenced under blockedSlotOwner=B; B's 5th archive remains intact on disk.
          expect(
            await fixture.readRawString('journal_account_archive_$hashA'),
            contains('clean-A'),
          );
          expect(await fixture.readRawString('journal_account_owner'), isNull);
          expect(await fixture.repository.checkActiveScopeFence(), isTrue);
          expect(
            await fixture.readRawString('journal_account_archive_$hashB'),
            contains('b-5th-unstamped'),
          );
          // A CANNOT read or delete B's slots.
          expect(
            await fixture.repository.readCheckpointRecoveryCopies(
              'A',
              canCommit: () async => true,
            ),
            isNull,
          );
          final bundleB = (await fixture.repository
              .readCheckpointRecoveryCopies('B', canCommit: () async => true))!;
          expect(
            bundleB.copies.where(
              (c) => c.source == CheckpointRecoverySource.unverifiedActive,
            ),
            hasLength(4),
          );
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'A',
              slot: 0,
              bundleFingerprint: bundleB.fingerprint,
              canCommit: () async => true,
            ),
            isFalse,
          );
          // Verified B dismisses 1 of B's slots -> retry activateAccount('B') succeeds cleanly!
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'B',
              slot: 0,
              bundleFingerprint: bundleB.fingerprint,
              canCommit: () async => true,
            ),
            isTrue,
          );
          await fixture.repository.activateAccount('B', previousAccount: 'A');
          expect(await fixture.readRawString('journal_account_owner'), hashB);
          expect(await fixture.repository.checkActiveScopeFence(), isFalse);
          expect(
            await fixture.readRawString(
              'journal_account_unverified_history_$hashB',
            ),
            contains('b-5th-unstamped'),
          );
        },
      );

      test(
        'R1-P2-2 (P2-2): interrupted slot-0 promotion leaving duplicate primary in history is deduplicated on reopen and frees quota',
        () async {
          final hashA = AccountIdentity.hash('A');
          String slot(String id) => archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith(id).encode(),
          }, trusted: false);
          final h1 = slot('h1');
          final fixture = await LegacyPrefsContractFixture.create(<
            String,
            Object
          >{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': notebookWith('only-A').encode()},
            ),
            // Simulates crash right after primary=h1 before history=[h1,h2,h3] was trimmed.
            'journal_account_unverified_active_$hashA': h1,
            'journal_account_unverified_history_$hashA': jsonEncode(<String>[
              h1,
              slot('h2'),
              slot('h3'),
            ]),
            'notebook_v1': notebookWith('new-4th').encode(),
            'journal_account_switch': '{damaged-after-promote',
          });
          addTearDown(fixture.dispose);

          final beforeBundle = (await fixture.repository
              .readCheckpointRecoveryCopies('A', canCommit: () async => true))!;
          expect(
            beforeBundle.copies.where(
              (c) => c.source == CheckpointRecoverySource.unverifiedActive,
            ),
            hasLength(3),
          );
          // Activating A must deduplicate h1 and quarantine new-4th cleanly instead of throwing full!
          await fixture.repository.activateAccount('A');
          expect(await fixture.repository.checkActiveScopeFence(), isFalse);
          final histAfter =
              (jsonDecode(
                        (await fixture.readRawString(
                          'journal_account_unverified_history_$hashA',
                        ))!,
                      )
                      as List)
                  .cast<String>();
          expect(histAfter, hasLength(3));
          expect(histAfter.last, contains('new-4th'));
        },
      );

      test(
        'R2-01 (P0-01): sanitize-consuming switch forward-commits atomically so post-delete negative receipt + reload failure never loses pendingSanitizeGen',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final oldWriterSeed = '1' * 64;
          final manualMetaT1 = jsonEncode(<String, Object?>{
            ...CloudSyncMetadata(
              enabled: true,
              vaultId: 'b' * 64,
              localWriterSeed: oldWriterSeed,
              dirtyEntryIds: const <String>{'old-delete'},
              tombstones: <String, DateTime>{
                'old-delete': DateTime.utc(2026, 12, 1, 8),
              },
              itemVersions: <String, CloudSyncItemState>{
                'old-delete': CloudSyncItemState(
                  version: 4,
                  payloadHash: 'a' * 64,
                  deleted: false,
                ),
              },
            ).toJson(),
            'alternateKey': false,
          });
          final settingsMetaT1 = jsonEncode(<String, Object?>{
            'binding': 'b' * 64,
            'cursor': 4,
            'outbox': <String, Object?>{'id': 'stale-outbox'},
          });
          final formalA = archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith('only-A').encode(),
          });
          final formalB = archiveJson(hashB, <String, Object?>{
            'notebook_v1': notebookWith('only-B').encode(),
            'cloud_sync_meta_v1': manualMetaT1,
            'cloud_sync_settings_meta_v1': settingsMetaT1,
          });
          final pendingState = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 7,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': hashB,
            'settledGen': 7,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': <String, Object?>{
              hashB: <String, Object?>{
                'requiresRecoveryAck': false,
                'pendingSanitizeGen': 7,
              },
            },
          });

          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'journal_account_archive_$hashA': formalA,
                'journal_account_archive_$hashB': formalB,
                'notebook_v1': notebookWith('only-A').encode(),
                'journal_account_switch_recovery_state_v1': pendingState,
              });
          addTearDown(fixture.dispose);

          // Exact R2-01 adversarial sequence: physical removal of _switchKey
          // succeeds on disk, throws negative receipt, reload() also fails, and
          // any subsequent attempt to rewrite _recoveryStateKey crashes.
          fixture.store.armPhysicalInterrupt(
            unprefixedKey: 'journal_account_switch',
            op: 'remove',
            occurrence: 1,
            afterCommit: true,
            failNextReload: true,
            onTriggered: () {
              fixture.store.armPhysicalInterrupt(
                unprefixedKey: 'journal_account_switch_recovery_state_v1',
                op: 'set',
                occurrence: 1,
                afterCommit: false,
              );
            },
          );
          await expectLater(
            fixture.repository.activateAccount('B', previousAccount: 'A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          fixture.store.clearPhysicalInterrupt();

          // Cold reopen and login B -> MUST still have sanitized B (dirty={}, outbox removed, rotated seed) and A's archive preserved!
          await fixture.reopenRepository();
          await fixture.repository.activateAccount('B', previousAccount: 'A');
          final manualAfter =
              jsonDecode((await fixture.readRawString('cloud_sync_meta_v1'))!)
                  as Map;
          final settingsAfter =
              jsonDecode(
                    (await fixture.readRawString(
                      'cloud_sync_settings_meta_v1',
                    ))!,
                  )
                  as Map;
          expect(manualAfter['dirtyEntryIds'], isEmpty);
          expect(manualAfter['tombstones'], isEmpty);
          expect(manualAfter['localWriterSeed'], isNot(oldWriterSeed));
          expect(settingsAfter.containsKey('outbox'), isFalse);
          expect(
            await fixture.readRawString('journal_account_archive_$hashA'),
            contains('only-A'),
          );
          // Clean sanitize switch must NOT falsely force requiresRecoveryAck onto A or B.
          expect(fixture.repository.syncCheckpointNeedsRecovery, isFalse);
        },
      );

      test(
        'R2-02 (P0-02): protects sole archive when owner is null with previousAccount=A AND when cold-starting empty unstamped active scope with non-empty archive_A',
        () async {
          final hashA = AccountIdentity.hash('A');
          final soleTodo = notebookWith('sole-A-todo').encode();

          // Counterexample 02-a: owner=null, active scope empty, sole unstamped archive_A, previousAccount='A', switch -> 'B'.
          final fA = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': soleTodo},
              trusted: false,
            ),
          });
          addTearDown(fA.dispose);
          await fA.repository.activateAccount('B', previousAccount: 'A');
          expect(
            await fA.readRawString('journal_account_archive_$hashA'),
            contains('sole-A-todo'),
          );
          await fA.repository.activateAccount('A', previousAccount: 'B');
          expect(
            await fA.readRawString('journal_account_unverified_active_$hashA'),
            contains('sole-A-todo'),
          );

          // Counterexample 02-b: owner=hashA, active scope empty, activeScopeProvenanceOwner=null, trusted archive_A holds sole-A-todo.
          // Step 1: cold-start A -> Step 2: switch to B -> sole-A-todo MUST survive!
          final fB = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'journal_account_archive_$hashA': archiveJson(
              hashA,
              <String, Object?>{'notebook_v1': soleTodo},
              trusted: true,
            ),
          });
          addTearDown(fB.dispose);
          await fB.repository.activateAccount('A', previousAccount: 'A');
          expect(
            (await fB.repository.loadNotebook()).entries.single.id,
            'sole-A-todo',
          );
          await fB.repository.activateAccount('B', previousAccount: 'A');
          expect(
            await fB.readRawString('journal_account_archive_$hashA'),
            contains('sole-A-todo'),
          );
        },
      );

      test(
        'R2-03 & R2-New-P0: non-Map corrupted archive_B and >4 MiB unstamped archive_B preserve sole originals across rejection AND subsequent Policy 2A logout',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final cleanStateA = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 0,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': null,
            'settledGen': null,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': const <String, Object?>{},
          });

          // Case 03: corrupted values=["only-B"] rejected -> subsequent A logout MUST preserve archive_B!
          final corruptedB = jsonEncode(<String, Object?>{
            'owner': hashB,
            'values': <String>['only-B'],
          });
          final f03 = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': cleanStateA,
            'journal_account_archive_$hashB': corruptedB,
          });
          addTearDown(f03.dispose);
          await expectLater(
            f03.repository.activateAccount('B', previousAccount: 'A'),
            throwsStateError,
          );
          await f03.repository.clearOnLogout();
          expect(
            await f03.readRawString('journal_account_archive_$hashB'),
            corruptedB,
          );
          expect(await f03.readRawString('journal_account_owner'), isNull);

          // Case New-P0: >4 MiB unstamped archive_B throws LocalStorageWriteException, enters S2 fence, AND subsequent logout preserves archive_B!
          final oversizedUnstampedB = archiveJson(hashB, <String, Object?>{
            'chaoxing_journal_v2': 'z' * (4 * 1024 * 1024 + 512),
          }, trusted: false);
          final fBig = await LegacyPrefsContractFixture.create(<String, Object>{
            'journal_account_owner': hashA,
            'notebook_v1': notebookWith('only-A').encode(),
            'journal_account_switch_recovery_state_v1': cleanStateA,
            'journal_account_archive_$hashB': oversizedUnstampedB,
          });
          addTearDown(fBig.dispose);
          await expectLater(
            fBig.repository.activateAccount('B', previousAccount: 'A'),
            throwsA(isA<LocalStorageWriteException>()),
          );
          expect(await fBig.repository.checkActiveScopeFence(), isTrue);
          await fBig.repository.clearOnLogout();
          expect(
            await fBig.readRawString('journal_account_archive_$hashB'),
            oversizedUnstampedB,
          );
          expect(
            await fBig.readRawString('journal_account_archive_$hashA'),
            contains('only-A'),
          );
        },
      );

      test(
        'R2-08-repo (P1-08): partial crash leaving owner=A + blockedSlotOwner=B fences unscoped reads immediately and exposes B recovery slots on B cold-start',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          String unverifiedB(String id) => archiveJson(hashB, <String, Object?>{
            'notebook_v1': notebookWith(id).encode(),
          }, trusted: false);
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'notebook_v1': notebookWith('clean-A').encode(),
              'journal_account_archive_$hashA': archiveJson(
                hashA,
                <String, Object?>{
                  'notebook_v1': notebookWith('clean-A').encode(),
                },
              ),
              'journal_account_switch_recovery_state_v1':
                  jsonEncode(<String, Object?>{
                    'version': 1,
                    'nextGen': 0,
                    'activeScopeProvenanceOwner': hashA,
                    'blockedSlotOwner': hashB,
                    'pendingOwner': null,
                    'pendingGen': null,
                    'settledOwner': null,
                    'settledGen': null,
                    'settledLegacyMarkerOwner': null,
                    'rawBackupPendingOwners': const <String>[],
                    'accounts': const <String, Object?>{},
                  }),
              'journal_account_archive_$hashB': unverifiedB('b-5th-unstamped'),
              'journal_account_unverified_active_$hashB': unverifiedB('b0'),
              'journal_account_unverified_history_$hashB': jsonEncode(<String>[
                unverifiedB('b1'),
                unverifiedB('b2'),
                unverifiedB('b3'),
              ]),
            },
          );
          addTearDown(fixture.dispose);

          // Even before activateAccount('B'), blockedSlotOwner=B MUST fence unscoped reads of A's active scope!
          expect(await fixture.repository.checkActiveScopeFence(), isTrue);
          await expectLater(
            fixture.repository.loadNotebook(),
            throwsStateError,
          );

          // B cold-start throws QuarantineSlotFullException(B) while clearing A's active scope and exposing B's recovery button & copies!
          await expectLater(
            fixture.repository.activateAccount('B', previousAccount: 'B'),
            throwsA(
              isA<QuarantineSlotFullException>().having(
                (e) => e.blockedOwnerHash,
                'blockedOwnerHash',
                hashB,
              ),
            ),
          );
          expect(await fixture.repository.checkActiveScopeFence(), isTrue);
          expect(fixture.repository.hasUnverifiedCheckpointCopy('B'), isTrue);
          expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
          await expectLater(
            fixture.repository.loadNotebook(),
            throwsStateError,
          );
        },
      );

      test(
        'R2-P2-2 (P2-2): dismissing sole visible slot-0 when raw history holds duplicate [H1] removes historyKey too so H1 never resurrects',
        () async {
          final hashA = AccountIdentity.hash('A');
          final h1 = archiveJson(hashA, <String, Object?>{
            'notebook_v1': notebookWith('dup-h1').encode(),
          }, trusted: false);
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'journal_account_archive_$hashA': archiveJson(
                hashA,
                <String, Object?>{
                  'notebook_v1': notebookWith('only-A').encode(),
                },
              ),
              'journal_account_unverified_active_$hashA': h1,
              'journal_account_unverified_history_$hashA': jsonEncode(<String>[
                h1,
              ]),
            },
          );
          addTearDown(fixture.dispose);

          final bundle = (await fixture.repository.readCheckpointRecoveryCopies(
            'A',
            canCommit: () async => true,
          ))!;
          expect(
            bundle.copies.where(
              (c) => c.source == CheckpointRecoverySource.unverifiedActive,
            ),
            hasLength(1),
          );
          expect(
            await fixture.repository.dismissUnverifiedRecoveryCopy(
              'A',
              slot: 0,
              bundleFingerprint: bundle.fingerprint,
              canCommit: () async => true,
            ),
            isTrue,
          );
          expect(
            await fixture.containsRaw(
              'journal_account_unverified_active_$hashA',
            ),
            isFalse,
          );
          expect(
            await fixture.containsRaw(
              'journal_account_unverified_history_$hashA',
            ),
            isFalse,
          );
          expect(fixture.repository.hasUnverifiedCheckpointCopy('A'), isFalse);
          expect(
            await fixture.repository.readCheckpointRecoveryCopies(
              'A',
              canCommit: () async => true,
            ),
            isNull,
          );
        },
      );

      test(
        'R3-P0-2 (P0-03 same-account): corrupted archive_A rejected on cold-start is preserved untouched on logout without losing active data',
        () async {
          final hashA = AccountIdentity.hash('A');
          final cleanStateA = jsonEncode(<String, Object?>{
            'version': 1,
            'nextGen': 0,
            'activeScopeProvenanceOwner': hashA,
            'pendingOwner': null,
            'pendingGen': null,
            'settledOwner': null,
            'settledGen': null,
            'settledLegacyMarkerOwner': null,
            'rawBackupPendingOwners': const <String>[],
            'accounts': const <String, Object?>{},
          });
          final corruptedA = jsonEncode(<String, Object?>{
            'owner': hashA,
            'values': <String>['unique-archive-A'],
          });
          final fixture =
              await LegacyPrefsContractFixture.create(<String, Object>{
                'journal_account_owner': hashA,
                'notebook_v1': notebookWith('active-A').encode(),
                'journal_account_switch_recovery_state_v1': cleanStateA,
                'journal_account_archive_$hashA': corruptedA,
              });
          addTearDown(fixture.dispose);

          await expectLater(
            fixture.repository.activateAccount('A', previousAccount: 'A'),
            throwsStateError,
          );
          await fixture.repository.clearOnLogout();

          expect(
            await fixture.readRawString('journal_account_archive_$hashA'),
            corruptedA,
          );
          expect(
            await fixture.readRawString('notebook_v1'),
            contains('active-A'),
          );
        },
      );

      test(
        'R3-P1-5 (P1-05 legacy V1-only pins): rollback baseline decodes pinned_assignment_ids_v1 identically to foreground loader',
        () async {
          final hashA = AccountIdentity.hash('A');
          final hashB = AccountIdentity.hash('B');
          final fixture = await LegacyPrefsContractFixture.create(
            <String, Object>{
              'journal_account_owner': hashA,
              'notebook_v1': notebookWith('polluted-active').encode(),
              'journal_account_switch': '{damaged-r3-p1-5',
              'journal_account_archive_$hashA': archiveJson(
                hashA,
                <String, Object?>{
                  'notebook_v1': notebookWith('only-A').encode(),
                  'pinned_assignment_ids_v1': <String>['w1'],
                },
              ),
              'journal_account_archive_$hashB': archiveJson(
                hashB,
                <String, Object?>{
                  'notebook_v1': notebookWith('only-B').encode(),
                },
              ),
            },
          );
          addTearDown(fixture.dispose);

          await fixture.repository.activateAccount('A', previousAccount: 'A');
          final foregroundPins = await fixture.repository.loadPinnedAssignments(
            'A',
          );
          expect(foregroundPins.keys, <String>['w1']);

          final baseline = await fixture.repository
              .readPendingSettingsRollbackBaseline('A');
          expect(baseline, isNotNull);
          expect(baseline!.pinsRaw, isNotNull);
          expect(PinnedAssignments.decode(baseline.pinsRaw!).keys, <String>[
            'w1',
          ]);
        },
      );
    });
  });
}
