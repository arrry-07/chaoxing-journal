import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/assignment_change_log.dart';
import 'package:journal_core/journal_core.dart';

import '../support/core_test_fakes.dart' as core_fakes;
import '../support/test_assembler.dart';

void main() {
  const work = 'cx:work:1:2:3';
  const otherWork = 'cx:work:1:2:4';
  const owner = 'fixture-student';
  const courseworkKey = 'local_coursework_state_v1';
  const checkpointKey = 'journal_account_switch';

  test(
    'recovery reads only attributable, whitelisted copies and retains fuse',
    () async {
      final a = AccountIdentity.hash('A');
      final b = AccountIdentity.hash('B');
      final book = StudyNotebook(
        entries: [
          const ManualEntry(
            id: 'fixture',
            title: 'Safe note',
            kind: ManualEntry.kindTodo,
          ),
        ],
      ).encode();
      String checkpoint(String owner, String body, {bool trusted = false}) =>
          jsonEncode({
            'owner': owner,
            if (trusted) 'trustedProvenance': 1,
            'values': {'notebook_v1': body, 'secret_fixture': 'never-export'},
          });
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': a,
        '${checkpointKey}_recovery_backup': checkpoint(a, book),
        '${checkpointKey}_recovery_backups': [checkpoint(b, book), '{unknown'],
        'journal_account_unverified_active_$a': checkpoint(a, book),
        'journal_account_archive_$a': checkpoint(a, book, trusted: true),
      });
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('A');
      final bundle = await repo.readCheckpointRecoveryCopies(
        'A',
        canCommit: () async => true,
      );
      expect(bundle, isNotNull);
      final copies = bundle!.copies;
      expect(copies.map((copy) => copy.data != null), [
        true,
        false,
        false,
        true,
      ]);
      expect(jsonEncode(copies.first.data), contains('Safe note'));
      expect(jsonEncode(copies.first.data), isNot(contains('never-export')));
      expect(repo.syncCheckpointNeedsRecovery, isTrue);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${checkpointKey}_recovery_backup',
        checkpoint(b, book),
      );
      final updated = await repo.readCheckpointRecoveryCopies(
        'A',
        canCommit: () async => true,
      );
      expect(updated?.fingerprint, isNot(bundle.fingerprint));
      expect(updated?.copies.first.data, isNull);
      await repo.activateAccount('B', previousAccount: 'A');
      expect(
        await repo.readCheckpointRecoveryCopies(
          'A',
          canCommit: () async => true,
        ),
        isNull,
      );
    },
  );

  test(
    'oversized damage enters a durable and clearable recovery state',
    () async {
      final prefix = '{oversized-private-fixture:';
      final oversized = prefix + 'x' * (4 * 1024 * 1024);
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': AccountIdentity.hash(owner),
        checkpointKey: oversized,
      });
      await LocalAssignmentRepository().activateAccount(owner);
      final restarted = LocalAssignmentRepository();
      await restarted.activateAccount(owner);
      expect(restarted.syncCheckpointNeedsRecovery, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(checkpointKey), isFalse);
      final replacement = prefs.getString('${checkpointKey}_recovery_backup')!;
      expect(replacement.length, lessThan(128));
      expect(replacement, isNot(contains(prefix)));
      expect(
        await restarted.clearCloudCheckpointRecoveryBackup(
          owner,
          fingerprint: restarted.checkpointRecoveryFingerprint!,
          canCommit: () async => true,
        ),
        isTrue,
      );
      expect(restarted.syncCheckpointNeedsRecovery, isFalse);
    },
  );

  test(
    'switching preserves a large independent archive and active scope',
    () async {
      final a = AccountIdentity.hash('A');
      final note = '课' * 9900;
      String largeBook(String id) => StudyNotebook(
        entries: [
          for (var i = 0; i < 75; i++)
            ManualEntry(
              id: '$id-$i',
              title: id,
              kind: ManualEntry.kindTodo,
              note: note,
            ),
        ],
      ).encode();
      final formal = jsonEncode({
        'owner': a,
        'trustedProvenance': 1,
        'values': {'notebook_v1': largeBook('only-A')},
      });
      final active = largeBook('active');
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': a,
        'journal_account_archive_$a': formal,
        'notebook_v1': active,
        checkpointKey: '{damaged',
      });
      final repo = LocalAssignmentRepository();
      final prefs = await SharedPreferences.getInstance();
      await repo.activateAccount('B', previousAccount: 'A');
      expect(
        prefs.getString('journal_account_owner'),
        AccountIdentity.hash('B'),
      );
      expect(prefs.getString('journal_account_archive_$a'), formal);
      final copy = prefs.getString('journal_account_unverified_active_$a')!;
      expect(jsonDecode(copy)['values']['notebook_v1'] == active, isTrue);
      expect(StudyNotebook.decode(active).entries.length, 75);
    },
  );

  test(
    'ASTRA damaged interrupted switch must preserve the verified archive of the source',
    () async {
      final a = AccountIdentity.hash('A'), b = AccountIdentity.hash('B');
      String book(String id) => StudyNotebook(
        entries: [ManualEntry(id: id, title: id, kind: ManualEntry.kindTodo)],
      ).encode();
      String archive(String owner, String raw) => jsonEncode({
        'owner': owner,
        'trustedProvenance': 1,
        'values': {'notebook_v1': raw},
      });
      final onlyA = book('only-A'), onlyB = book('only-B');
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': a,
        'journal_account_archive_$a': archive(a, onlyA),
        'journal_account_archive_$b': archive(b, onlyB),
        'notebook_v1': onlyB,
        'journal_account_switch': '{damaged-switch',
      });
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('A');
      expect(repo.syncCheckpointNeedsRecovery, isTrue);
      expect((await repo.loadNotebook()).entries.single.id, 'only-A');
      await repo.activateAccount('B', previousAccount: 'A');
      expect((await repo.loadNotebook()).entries.single.id, 'only-B');
      await repo.activateAccount('A', previousAccount: 'B');
      final prefs = await SharedPreferences.getInstance();
      expect((await repo.loadNotebook()).entries.single.id, 'only-A');
      expect(prefs.getString('journal_account_archive_$a'), archive(a, onlyA));
    },
  );

  test(
    'ambiguous active data and the official archive both survive a switch',
    () async {
      final a = AccountIdentity.hash('A');
      final b = AccountIdentity.hash('B');
      String book(String id) => StudyNotebook(
        entries: [ManualEntry(id: id, title: id, kind: ManualEntry.kindTodo)],
      ).encode();
      final archived = jsonEncode({
        'owner': a,
        'trustedProvenance': 1,
        'values': {'notebook_v1': book('known-A')},
      });
      final uncertain = book('unknown-origin');
      const original = '{damaged';
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': a,
        'journal_account_archive_$a': archived,
        'notebook_v1': uncertain,
        checkpointKey: original,
      });
      await LocalAssignmentRepository().activateAccount('A');
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('A');
      expect((await repo.loadNotebook()).entries.single.id, 'known-A');
      final beforeSwitch = repo.checkpointRecoveryFingerprint!;
      await repo.activateAccount('B', previousAccount: 'A');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('journal_account_archive_$a'), archived);
      expect(prefs.getString('${checkpointKey}_recovery_backup'), original);
      final recoveryKey = 'journal_account_unverified_active_$a';
      final recovered = jsonDecode(prefs.getString(recoveryKey)!);
      expect(recovered['values']['notebook_v1'], uncertain);
      // Per-account ack isolation: B does not inherit or clear A's raw backup.
      expect(repo.checkpointRecoveryFingerprint, isNull);
      expect(prefs.getString('journal_account_owner'), b);
      await repo.activateAccount('A', previousAccount: 'B');
      expect(repo.checkpointRecoveryFingerprint, beforeSwitch);
      expect(
        await repo.clearCloudCheckpointRecoveryBackup(
          'A',
          fingerprint: beforeSwitch,
          canCommit: () async => true,
        ),
        isTrue,
      );
      expect(prefs.getString(recoveryKey), isNotNull);
      expect(prefs.containsKey('${checkpointKey}_recovery_backup'), isFalse);
      final newer = book('new-uncertain');
      await prefs.setString('notebook_v1', newer);
      await prefs.setString(checkpointKey, '{later interrupted switch');
      await repo.activateAccount('B', previousAccount: 'A');
      // First unverified copy is preserved verbatim; second appends to history.
      final primaryKept = jsonDecode(prefs.getString(recoveryKey)!);
      expect(primaryKept['values']['notebook_v1'], uncertain);
      final historyList =
          (jsonDecode(prefs.getString('journal_account_unverified_history_$a')!)
                  as List)
              .cast<String>();
      expect(historyList, hasLength(1));
      expect(jsonDecode(historyList.single)['values']['notebook_v1'], newer);
      expect(prefs.getString('journal_account_archive_$a'), archived);
    },
  );

  test(
    'unknown source without an archive quarantines active notebook instead of promoting it to formal archive',
    () async {
      final a = AccountIdentity.hash('A');
      final book = StudyNotebook(
        entries: [
          ManualEntry(id: 'only-A', title: 'A', kind: ManualEntry.kindTodo),
        ],
      ).encode();
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': a,
        'notebook_v1': book,
        checkpointKey: '{damaged',
      });
      final repo = LocalAssignmentRepository();
      await repo.activateAccount('B', previousAccount: 'A');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('journal_account_archive_$a'), isFalse);
      final quarantined = jsonDecode(
        prefs.getString('journal_account_unverified_active_$a')!,
      );
      expect(quarantined['values']['notebook_v1'], book);
      await repo.activateAccount('A', previousAccount: 'B');
      expect((await repo.loadNotebook()).entries, isEmpty);
      expect(repo.syncCheckpointNeedsRecovery, isTrue);
    },
  );

  test('an old full recovery slot cannot block switching accounts', () async {
    final a = AccountIdentity.hash('A');
    final archived = jsonEncode({'owner': a, 'values': <String, Object>{}});
    final active = StudyNotebook(
      entries: [
        ManualEntry(id: 'local', title: 'Local', kind: ManualEntry.kindTodo),
      ],
    ).encode();
    const copies = ['first', 'second', 'third'];
    SharedPreferences.setMockInitialValues({
      'journal_account_owner': a,
      'journal_account_archive_$a': archived,
      'notebook_v1': active,
      checkpointKey: '{damaged',
      '${checkpointKey}_recovery_scopes': copies,
    });
    final repo = LocalAssignmentRepository();
    await repo.activateAccount('B', previousAccount: 'A');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('journal_account_owner'), AccountIdentity.hash('B'));
    expect(prefs.getString('journal_account_archive_$a'), archived);
    final copied = jsonDecode(
      prefs.getString('journal_account_unverified_active_$a')!,
    );
    expect(copied['values']['notebook_v1'], active);
    expect(prefs.getStringList('${checkpointKey}_recovery_scopes'), copies);
  });

  test(
    'a damaged coursework key blocks publication of partial state',
    () async {
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': AccountIdentity.hash(owner),
        courseworkKey: '{damaged',
      });
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(owner);
      await expectLater(
        repo.loadCloudPublication(owner, canCommit: () async => true),
        throwsA(isA<LocalStorageWriteException>()),
      );
    },
  );

  test(
    'restoring a 1.99.0 settings checkpoint never touches absent coursework',
    () async {
      final completed = LocalCourseworkState().withLocallyCompleted(
        work,
        const [],
        true,
      );
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': AccountIdentity.hash(owner),
        courseworkKey: completed.encode(),
        checkpointKey: jsonEncode({
          'notebookTransaction': true,
          'settingsTransaction': true,
          'owner': AccountIdentity.hash(owner),
          'values': {
            'cloud_sync_settings_meta_v1': null,
            'notebook_v1': null,
            'cloud_sync_meta_v1': null,
            'pinned_assignments_v2': null,
            'pinned_assignment_ids_v1': null,
            'course_term_preferences_v1': null,
          },
        }),
        'cloud_sync_settings_meta_v1': '{"unfinished":true}',
      });
      final repo = LocalAssignmentRepository();
      expect(await repo.loadCourseworkState(owner), completed);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get(checkpointKey), isNull);
      expect(prefs.get('cloud_sync_settings_meta_v1'), isNull);
      expect(repo.recoveryWarning, isNull);
    },
  );

  test(
    'invalid sync checkpoint is backed up before removing the lock',
    () async {
      final completed = LocalCourseworkState().withLocallyCompleted(
        work,
        const [],
        true,
      );
      final invalid = jsonEncode({
        'notebookTransaction': true,
        'settingsTransaction': true,
        'owner': AccountIdentity.hash(owner),
        'values': {courseworkKey: null, 'unexpected': 'fixture'},
      });
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': AccountIdentity.hash(owner),
        courseworkKey: completed.encode(),
        checkpointKey: invalid,
      });
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(owner);
      expect(await repo.loadCourseworkState(owner), completed);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get(checkpointKey), isNull);
      expect(prefs.get('${checkpointKey}_recovery_backup'), invalid);
      expect(repo.recoveryWarning, isNotNull);
      final observer = LocalAssignmentRepository();
      await expectLater(
        observer.loadCloudSettingsSnapshot(owner, canCommit: () async => true),
        throwsA(isA<LocalStorageWriteException>()),
      );
      expect(observer.syncCheckpointNeedsRecovery, isTrue);
      await expectLater(
        repo.loadCloudSettingsSnapshot(owner, canCommit: () async => true),
        throwsA(isA<LocalStorageWriteException>()),
      );
      final fingerprint = repo.checkpointRecoveryFingerprint!;
      final replacing = jsonEncode({'notebookTransaction': false});
      await prefs.setString(checkpointKey, replacing);
      await observer.activateAccount(owner);
      expect(
        await repo.clearCloudCheckpointRecoveryBackup(
          owner,
          fingerprint: fingerprint,
          canCommit: () async => true,
        ),
        isFalse,
      );
      expect(prefs.get('${checkpointKey}_recovery_backup'), invalid);
      expect(prefs.getStringList('${checkpointKey}_recovery_backups'), [
        replacing,
      ]);
      await repo.clearCloudCheckpointRecoveryBackup(
        owner,
        fingerprint: repo.checkpointRecoveryFingerprint!,
        canCommit: () async => true,
      );
      expect(prefs.get('${checkpointKey}_recovery_backup'), isNull);
      expect(repo.syncCheckpointNeedsRecovery, isFalse);
      expect(await repo.loadCourseworkState(owner), completed);
      await repo.loadCloudSettingsSnapshot(owner, canCommit: () async => true);
      await observer.loadCloudSettingsSnapshot(
        owner,
        canCommit: () async => true,
      );
      expect(observer.syncCheckpointNeedsRecovery, isFalse);
    },
  );

  test(
    'present malformed transaction markers never restore an account scope',
    () async {
      final saved = <String, Object>{
        'notebook_v1': StudyNotebook().encode(),
        'pinned_assignment_ids_v1': [work],
        'course_term_preferences_v1': '{"version":1,"entries":{}}',
        courseworkKey: LocalCourseworkState()
            .withLocallyCompleted(work, const [], true)
            .encode(),
        'chaoxing_journal_v2': '{"fixture":"saved journal"}',
      };
      for (final markers in [
        {'notebookTransaction': false},
        {'notebookTransaction': 'true'},
        {'notebookTransaction': true, 'settingsTransaction': false},
        {'settingsTransaction': true},
      ]) {
        final invalid = jsonEncode({
          ...markers,
          'owner': AccountIdentity.hash(owner),
          'values': {'notebook_v1': null},
        });
        SharedPreferences.setMockInitialValues({
          ...saved,
          'journal_account_owner': AccountIdentity.hash(owner),
          checkpointKey: invalid,
        });
        final repo = LocalAssignmentRepository();
        await repo.activateAccount(owner);
        final prefs = await SharedPreferences.getInstance();
        for (final entry in saved.entries) {
          expect(prefs.get(entry.key), entry.value, reason: '$markers');
        }
        expect(prefs.get(checkpointKey), isNull);
        expect(prefs.get('${checkpointKey}_recovery_backup'), invalid);
        expect(repo.syncCheckpointNeedsRecovery, isTrue);
      }
    },
  );

  test(
    'coursework CAS rejects touched changes yet preserves unrelated edits',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalAssignmentRepository();
      await repo.activateAccount(owner);
      Future<bool> canCommit() async => true;
      final snapshot = await repo.loadCloudSettingsSnapshot(
        owner,
        canCommit: canCommit,
      );
      final peer = LocalAssignmentRepository();
      await peer.saveCourseworkState(
        LocalCourseworkState().withLocallyCompleted(otherWork, const [], true),
        owner,
      );
      final after = LocalCourseworkState()
          .withLocallyCompleted(work, const [], true)
          .entries[work];
      Future<bool> apply() => repo.commitCloudSettingsSnapshot(
        owner,
        snapshot,
        const PinnedAssignments.empty(),
        const CourseTermPreferences.empty(),
        '{"fixture":true}',
        canCommit: canCommit,
        courseworkChanges: {work: (before: null, after: after)},
      );
      expect(await apply(), isTrue);
      final merged = await peer.loadCourseworkState(owner);
      expect(merged.entries.keys, {work, otherWork});
      final newSnapshot = await repo.loadCloudSettingsSnapshot(
        owner,
        canCommit: canCommit,
      );
      expect(
        await repo.commitCloudSettingsSnapshot(
          owner,
          newSnapshot,
          const PinnedAssignments.empty(),
          const CourseTermPreferences.empty(),
          '{"fixture":false}',
          canCommit: canCommit,
          courseworkChanges: {work: (before: null, after: null)},
        ),
        isFalse,
      );
      expect(await peer.loadCourseworkState(owner), merged);
      expect(
        (await repo.loadCloudSettingsSnapshot(
          owner,
          canCommit: canCommit,
        )).metadataRaw,
        '{"fixture":true}',
      );
    },
  );

  test('an empty settings checkpoint remains as a recovery backup', () async {
    final invalid = jsonEncode({
      'owner': AccountIdentity.hash(owner),
      'notebookTransaction': true,
      'settingsTransaction': true,
      'values': <String, Object?>{},
    });
    SharedPreferences.setMockInitialValues({
      'journal_account_owner': AccountIdentity.hash(owner),
      checkpointKey: invalid,
    });
    final repo = LocalAssignmentRepository();
    await repo.activateAccount(owner);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.get(checkpointKey), isNull);
    expect(prefs.get('${checkpointKey}_recovery_backup'), invalid);
    expect(repo.syncCheckpointNeedsRecovery, isTrue);
  });

  for (final hasOldArchive in [false, true]) {
    test(
      'fused account round trip keeps local-only data (old archive=$hasOldArchive)',
      () async {
        const other = 'another-student';
        const notebookKey = 'notebook_v1';
        final ownerHash = AccountIdentity.hash(owner);
        final otherHash = AccountIdentity.hash(other);
        final unreadable = jsonEncode({
          'notebookTransaction': true,
          'owner': ownerHash,
          'values': <String, String>{},
        });
        final owned = StudyNotebook(
          entries: [
            ManualEntry(
              id: 'owned',
              title: 'Owned',
              kind: ManualEntry.kindTodo,
            ),
          ],
        );
        final otherNotebook = StudyNotebook(
          entries: [
            ManualEntry(
              id: 'other',
              title: 'Other',
              kind: ManualEntry.kindTodo,
            ),
          ],
        );
        final ownerArchive = jsonEncode({
          'owner': ownerHash,
          'trustedProvenance': 1,
          'values': {notebookKey: owned.encode()},
        });
        final otherArchive = jsonEncode({
          'owner': otherHash,
          'trustedProvenance': 1,
          'values': {notebookKey: otherNotebook.encode()},
        });
        SharedPreferences.setMockInitialValues({
          'journal_account_owner': ownerHash,
          'journal_account_switch_recovery_state_v1': jsonEncode({
            'version': 1,
            'nextGen': 0,
            'activeScopeProvenanceOwner': ownerHash,
            'rawBackupPendingOwners': <String>[],
            'accounts': <String, Object?>{},
          }),
          notebookKey: owned.encode(),
          if (hasOldArchive)
            'journal_account_archive_$ownerHash': jsonEncode({
              'owner': ownerHash,
              'trustedProvenance': 1,
              'values': {notebookKey: StudyNotebook().encode()},
            }),
          'journal_account_archive_$otherHash': otherArchive,
          checkpointKey: unreadable,
        });
        final repo = LocalAssignmentRepository();
        await repo.activateAccount(owner);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(notebookKey), owned.encode());
        expect(prefs.get('journal_account_owner'), ownerHash);
        expect(prefs.get('${checkpointKey}_recovery_backup'), unreadable);
        expect(prefs.get('journal_account_archive_$otherHash'), otherArchive);
        final restarted = LocalAssignmentRepository();
        await restarted.activateAccount(owner);
        expect(restarted.syncCheckpointNeedsRecovery, isTrue);
        await restarted.activateAccount(other, previousAccount: owner);
        expect(
          (await restarted.loadNotebook()).encode(),
          otherNotebook.encode(),
        );
        await restarted.activateAccount(owner, previousAccount: other);
        expect((await restarted.loadNotebook()).encode(), owned.encode());
        expect(prefs.get('journal_account_archive_$ownerHash'), ownerArchive);
        expect(prefs.get('journal_account_archive_$otherHash'), otherArchive);
        expect(restarted.syncCheckpointNeedsRecovery, isTrue);
        expect(
          await restarted.clearCloudCheckpointRecoveryBackup(
            owner,
            fingerprint: restarted.checkpointRecoveryFingerprint!,
            canCommit: () async => true,
          ),
          isTrue,
        );
        await restarted.activateAccount(other, previousAccount: owner);
        await restarted.activateAccount(owner, previousAccount: other);
        expect((await restarted.loadNotebook()).encode(), owned.encode());
      },
    );
  }

  for (final marker in [
    {},
    {'notebookTransaction': true},
  ]) {
    test(
      'an incomplete checkpoint cannot erase notebook or coursework',
      () async {
        final book = StudyNotebook(
          entries: [
            ManualEntry(
              id: 'local',
              title: 'Local',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ).encode();
        final data = LocalCourseworkState()
            .withLocallyCompleted(work, const [], true)
            .encode();
        final pending = jsonEncode({
          ...marker,
          'owner': AccountIdentity.hash(owner),
          'values': {
            'notebook_v1': null,
            if (marker.isEmpty) 'cloud_sync_meta_v1': null,
          },
        });
        SharedPreferences.setMockInitialValues({
          'journal_account_owner': AccountIdentity.hash(owner),
          'notebook_v1': book,
          courseworkKey: data,
          checkpointKey: pending,
        });
        final repo = LocalAssignmentRepository();
        await repo.activateAccount(owner);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get('notebook_v1'), book);
        expect(prefs.get(courseworkKey), data);
        expect(prefs.get('${checkpointKey}_recovery_backup'), pending);
        expect(repo.syncCheckpointNeedsRecovery, isTrue);
      },
    );
  }

  for (final invalid in ['{"values":{}}', '{"notebookTransaction":true,']) {
    test(
      'invalid first-account checkpoint leaves the active notebook untouched',
      () async {
        final book = StudyNotebook(
          entries: [
            ManualEntry(
              id: 'local',
              title: 'Local',
              kind: ManualEntry.kindTodo,
            ),
          ],
        );
        SharedPreferences.setMockInitialValues({
          'journal_account_owner': AccountIdentity.hash(owner),
          'notebook_v1': book.encode(),
          checkpointKey: invalid,
        });
        final repo = LocalAssignmentRepository();
        await repo.activateAccount(owner, previousAccount: owner);
        expect((await repo.loadNotebook()).encode(), book.encode());
        expect(repo.syncCheckpointNeedsRecovery, isTrue);
      },
    );
  }

  test(
    'switch and logout discard retired sweep state without re-archiving it',
    () async {
      final alice = AccountIdentity.hash('alice');
      final bob = AccountIdentity.hash('bob');
      const legacyValues = {
        'historical_sweep_state_v1': 'retired state',
        'historical_sweep_state_v1_recovery_backup': 'retired backup',
        'historical_sweep_state_v1_recovery_backups': 'retired backup history',
      };
      SharedPreferences.setMockInitialValues({
        'journal_account_owner': alice,
        'journal_account_switch_recovery_state_v1': jsonEncode({
          'version': 1,
          'nextGen': 0,
          'activeScopeProvenanceOwner': alice,
          'rawBackupPendingOwners': <String>[],
          'accounts': <String, Object?>{},
        }),
        ...legacyValues,
        'journal_account_archive_$bob': jsonEncode({
          'owner': bob,
          'trustedProvenance': 1,
          'values': {
            ...legacyValues,
            'unfollowed_courses': ['10:20'],
          },
        }),
      });
      final repository = LocalAssignmentRepository();
      final prefs = await SharedPreferences.getInstance();

      await repository.activateAccount('bob');
      expect(prefs.getKeys().intersection(legacyValues.keys.toSet()), isEmpty);
      expect(prefs.getStringList('unfollowed_courses'), ['10:20']);
      final aliceArchive =
          jsonDecode(prefs.getString('journal_account_archive_$alice')!)
              as Map<String, dynamic>;
      final archivedKeys = (aliceArchive['values'] as Map<String, dynamic>).keys
          .toSet();
      expect(archivedKeys.intersection(legacyValues.keys.toSet()), isEmpty);

      await repository.activateAccount('alice');
      expect(prefs.getKeys().intersection(legacyValues.keys.toSet()), isEmpty);
      for (final entry in legacyValues.entries) {
        await prefs.setString(entry.key, entry.value);
      }
      await repository.clear();
      expect(prefs.getKeys().intersection(legacyValues.keys.toSet()), isEmpty);
      expect(prefs.getString('journal_account_archive_$bob'), isNull);
    },
  );

  test(
    'sync watermarks are validated and cleared on account switch and logout',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      final watermark = CourseSyncWatermark(
        lastSyncedAtUtc: DateTime.utc(2026, 11, 29, 2),
        workListEntries: const {},
        cachedDetails: const {},
        etag: '"etag"\r\nX-Extra: bad',
        lastModified: 'invalid',
      );
      final state = SyncWatermarkState(
        {'1:2': watermark},
        v3FormalConfirmedAtUtc: watermark.lastSyncedAtUtc,
        v3FormalHintUpdated: true,
      );
      await repository.activateAccount('alice');
      await repository.saveSyncWatermarks(state, 'alice');
      final restored = (await LocalAssignmentRepository().loadSyncWatermarks(
        'alice',
      )).courses['1:2']!;
      expect(restored.workListFingerprint, watermark.workListFingerprint);
      expect(restored.lastSyncedAtUtc, watermark.lastSyncedAtUtc);
      expect(restored.lastModified, isNull);
      expect(restored.etag, isNull);
      expect(
        (await repository.loadSyncWatermarks('alice')).v3FormalConfirmedAtUtc,
        watermark.lastSyncedAtUtc,
      );
      await repository.saveSyncWatermarks(
        SyncWatermarkState({'1:2': watermark}),
        'alice',
      );
      expect(
        (await repository.loadSyncWatermarks('alice')).v3FormalConfirmedAtUtc,
        watermark.lastSyncedAtUtc,
      );
      await repository.saveSyncWatermarks(
        SyncWatermarkState({}, v3FormalHintUpdated: true),
        'alice',
      );
      expect(
        (await repository.loadSyncWatermarks('alice')).v3FormalConfirmedAtUtc,
        isNull,
      );
      await repository.saveSyncWatermarks(state, 'alice');

      await repository.activateAccount('bob');
      expect((await repository.loadSyncWatermarks('bob')).courses, isEmpty);
      expect(
        (await repository.loadSyncWatermarks('bob')).v3FormalConfirmedAtUtc,
        isNull,
      );
      await expectLater(
        repository.saveSyncWatermarks(state, 'alice'),
        throwsA(isA<StaleSessionWriteException>()),
      );
      await expectLater(
        repository.loadSyncWatermarks('alice'),
        throwsA(isA<StaleSessionWriteException>()),
      );
      await repository.saveSyncWatermarks(state, 'bob');
      await repository.activateAccount('alice');
      expect((await repository.loadSyncWatermarks('alice')).courses, isEmpty);
      expect(
        (await repository.loadSyncWatermarks('alice')).v3FormalConfirmedAtUtc,
        isNull,
      );
      await repository.activateAccount('bob');
      expect((await repository.loadSyncWatermarks('bob')).courses, isEmpty);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'sync_watermarks_v1',
        '{"version":1,"courses":{"1:2":[]}}',
      );
      expect((await repository.loadSyncWatermarks('bob')).courses, isEmpty);
      await repository.saveSyncWatermarks(state, 'bob');
      await repository.clear();
      await repository.activateAccount('bob');
      expect((await repository.loadSyncWatermarks('bob')).courses, isEmpty);
    },
  );

  for (final persisted in [false, true]) {
    test(
      'personal writes reload when the platform reports failure (durable: $persisted)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repository = LocalAssignmentRepository();
        await repository.activateAccount('alice');
        StudyNotebook notebook(String title) => StudyNotebook(
          entries: [ManualEntry(id: 'todo', title: title, kind: 'todo')],
        );
        await repository.saveNotebook(notebook('旧待办'), 'alice');
        await repository.savePersonalWorkspace(
          PersonalWorkspace(summaryHour: 19),
          'alice',
        );
        final prefs = await SharedPreferences.getInstance();
        final originalStore = SharedPreferencesStorePlatform.instance;
        addTearDown(
          () => SharedPreferencesStorePlatform.instance = originalStore,
        );
        SharedPreferencesStorePlatform.instance = _UncertainPersonalPreferences(
          {for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!},
          persisted: persisted,
        );

        final saveNotebook = repository.saveNotebook(notebook('新待办'), 'alice');
        if (persisted) {
          await saveNotebook;
        } else {
          await expectLater(
            saveNotebook,
            throwsA(isA<LocalStorageWriteException>()),
          );
        }
        expect(
          (await repository.loadNotebook()).entries.single.title,
          persisted ? '新待办' : '旧待办',
        );

        final saveWorkspace = repository.savePersonalWorkspace(
          PersonalWorkspace(summaryHour: 21),
          'alice',
        );
        if (persisted) {
          await saveWorkspace;
        } else {
          await expectLater(
            saveWorkspace,
            throwsA(isA<LocalStorageWriteException>()),
          );
        }
        expect(
          (await repository.loadPersonalWorkspace()).summaryHour,
          persisted ? 21 : 19,
        );
      },
    );
  }

  test(
    'local pins follow the active account and clear with local data',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      await repository.activateAccount('account-a');
      expect(await repository.loadPinnedIds('account-a'), isEmpty);
      await repository.savePinnedIds({
        ' work-2 ',
        'work-1',
        '',
        'work-2',
      }, 'account-a');
      expect(await repository.loadPinnedIds('account-a'), {'work-1', 'work-2'});

      await repository.activateAccount('account-b');
      expect(await repository.loadPinnedIds('account-b'), isEmpty);
      await expectLater(
        repository.loadPinnedIds('account-a'),
        throwsStateError,
      );
      await expectLater(
        repository.savePinnedIds({'wrong-account'}, 'account-a'),
        throwsStateError,
      );
      await repository.savePinnedIds({'work-3'}, 'account-b');

      await repository.activateAccount('account-a');
      expect(await repository.loadPinnedIds('account-a'), {'work-1', 'work-2'});
      await repository.clear();
      await repository.activateAccount('account-b');
      expect(await repository.loadPinnedIds('account-b'), isEmpty);
    },
  );

  test(
    'mergeAssignments skips previously completed assignments when refreshed',
    () {
      final existing = Assignment(
        id: 'web:course-1:work-1',
        courseName: '软件工程',
        title: '需求分析报告',
        deadlineAt: DateTime.parse('2026-05-08T10:00:00.000Z'),
        requirementsText: '提交 PDF',
        status: 'completed',
        completedAt: DateTime.parse('2026-05-05T10:00:00.000Z'),
        lastSyncedAt: DateTime.parse('2026-05-05T09:00:00.000Z'),
      );
      final incoming = Assignment(
        id: 'web:course-1:work-1',
        courseName: '软件工程',
        title: '需求分析报告（更新）',
        deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
        requirementsText: '提交 PDF 和截图',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
      );

      final merged = LocalAssignmentRepository.mergeAssignments(
        [existing],
        [incoming],
      );

      expect(merged, isEmpty);
    },
  );

  test('mergeAssignments skips assignments hidden by manual completion', () {
    final incoming = Assignment(
      id: 'web:course-1:work-1',
      courseName: '软件工程',
      title: '需求分析报告',
      deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
      requirementsText: '提交 PDF',
      status: 'pending',
      lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
    );

    final merged = LocalAssignmentRepository.mergeAssignments(
      [],
      [incoming],
      hiddenCompletedIds: {'web:course-1:work-1'},
    );

    expect(merged, isEmpty);
  });

  test('mergeAndSave hides assignments that are waiting for review', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = LocalAssignmentRepository();
    final reviewing = Assignment(
      id: 'cx:activity:reviewing',
      courseName: '大学英语',
      title: '章节作业',
      deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
      requirementsText: '完成后提交',
      status: 'submitted',
      lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
    );

    final afterSync = await repository.mergeAndSave([reviewing]);
    final afterReload = await repository.loadAssignments();

    expect(afterSync, isEmpty);
    expect(afterReload, isEmpty);
  });

  test(
    'FB-006 submitted null deadline keeps the last trusted deadline',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      final trusted = DateTime.parse('2026-11-20T10:00:00.000Z');
      final first = Assignment(
        id: 'cx:work:course:class:submitted',
        courseName: '大学英语',
        title: '已提交作业',
        deadlineAt: trusted,
        requirementsText: '',
        status: 'submitted',
        deadlineTrusted: true,
        deadlineRawText: '2026-11-20 18:00',
        lastSyncedAt: DateTime.parse('2026-11-16T08:00:00.000Z'),
      );
      final refreshed = first.copyWith(
        deadlineTrusted: false,
        clearDeadlineAt: true,
        clearDeadlineRawText: true,
        lastSyncedAt: DateTime.parse('2026-11-16T09:00:00.000Z'),
      );

      await repository.mergeAndSave([first]);
      await repository.mergeAndSave([refreshed]);

      final stored = (await repository.loadJournal()).singleWhere(
        (item) => item.id == first.id,
      );
      expect(stored.status, 'submitted');
      expect(stored.deadlineAt!.toUtc(), trusted);
      expect(stored.deadlineTrusted, isTrue);
      expect(stored.deadlineRawText, '2026-11-20 18:00');
    },
  );

  test(
    'start evidence round-trips and survives a failed deadline refresh',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      final published = DateTime.utc(2026, 11, 2, 3);
      final available = DateTime.utc(2026, 11, 16, 16);
      final deadline = DateTime.utc(2026, 11, 20, 10);
      final first = Assignment(
        id: 'cx:work:course:class:start',
        courseName: '信息安全技术',
        title: '第二次讨论作业',
        deadlineAt: deadline,
        publishedAt: published,
        availableFromAt: available,
        availableFromText: '2026-11-17 00:00',
        requirementsText: '',
        status: 'pending',
        deadlineTrusted: true,
        deadlineRawText: '2026-11-20 18:00',
        lastSyncedAt: DateTime.utc(2026, 11, 16, 8),
      );
      await repository.mergeAndSave([first]);
      await repository.mergeAndSave([
        first.copyWith(
          deadlineReadFailed: true,
          deadlineTrusted: false,
          clearDeadlineAt: true,
          lastSyncedAt: DateTime.utc(2026, 11, 16, 9),
        ),
      ]);

      final stored = (await repository.loadJournal()).singleWhere(
        (item) => item.id == first.id,
      );
      expect(stored.deadlineAt!.toUtc(), deadline);
      expect(stored.publishedAt!.toUtc(), published);
      expect(stored.availableFromAt!.toUtc(), available);
      expect(stored.availableFromText, '2026-11-17 00:00');

      final json = stored.toJson();
      expect(json['publishedAt'], published.toIso8601String());
      expect(json['availableFromAt'], available.toIso8601String());
      final restored = Assignment.fromJson({
        ...json,
        'publishedAt': '2026-11-02 11:00',
      });
      expect(restored.publishedAt, isNull);
      expect(restored.availableFromAt!.toUtc(), available);
    },
  );

  test(
    'mergeAssignments keeps unfinished peer review and filters completed peer review',
    () {
      final oldPeerReview = Assignment(
        id: 'cx:stu-work:peer-review',
        courseName: '大学英语',
        title: '互评作业',
        deadlineAt: DateTime.parse('2026-05-08T10:00:00.000Z'),
        requirementsText: '互评作业 已完成',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T09:00:00.000Z'),
      );
      final incoming = Assignment(
        id: 'cx:stu-work:normal',
        courseName: '大学英语',
        title: '章节作业',
        deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
        requirementsText: '提交 PDF',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
      );
      final incomingPeerReview = Assignment(
        id: 'cx:stu-work:new-peer-review',
        courseName: '大学英语',
        title: '互评作业',
        deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
        requirementsText: '互评作业 未完成',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
      );

      final merged = LocalAssignmentRepository.mergeAssignments(
        [oldPeerReview],
        [incoming, incomingPeerReview],
      );

      expect(merged.map((item) => item.id), [
        'cx:stu-work:new-peer-review',
        'cx:stu-work:normal',
      ]);
    },
  );

  test(
    'mergeAssignments retains missing pending work until the server confirms its state',
    () {
      final oldPeerReview = Assignment(
        id: 'cx:stu-work:old-peer-review',
        courseName: '大学英语',
        title: '互评作业',
        deadlineAt: DateTime.parse('2026-05-08T10:00:00.000Z'),
        requirementsText: '互评作业',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T09:00:00.000Z'),
      );
      final incoming = Assignment(
        id: 'cx:stu-work:new-work',
        courseName: '大学英语',
        title: '章节作业',
        deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
        requirementsText: '提交 PDF',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
      );

      final merged = LocalAssignmentRepository.mergeAssignments(
        [oldPeerReview],
        [incoming],
      );

      expect(merged.map((item) => item.id), [
        'cx:stu-work:old-peer-review',
        'cx:stu-work:new-work',
      ]);
    },
  );

  test(
    'mergeAssignments filters completed peer review from latest sync result',
    () {
      final completedPeerReview = Assignment(
        id: 'cx:stu-work:completed-peer-review',
        courseName: '大学英语',
        title: '互评作业',
        deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
        requirementsText: '互评作业 已互评',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
      );

      final merged = LocalAssignmentRepository.mergeAssignments([], [
        completedPeerReview,
      ]);

      expect(merged, isEmpty);
    },
  );

  test('updateCompletion hides assignment across later syncs', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = LocalAssignmentRepository();
    final assignment = Assignment(
      id: 'cx:stu-work:work-1',
      courseName: '大学英语',
      title: '章节作业',
      deadlineAt: DateTime.parse('2026-05-09T10:00:00.000Z'),
      requirementsText: '提交 PDF',
      status: 'pending',
      lastSyncedAt: DateTime.parse('2026-05-05T11:00:00.000Z'),
    );

    await repository.mergeAndSave([assignment]);
    final afterComplete = await repository.updateCompletion(
      assignment.id,
      true,
    );
    final afterRefresh = await repository.mergeAndSave([
      assignment.copyWith(
        lastSyncedAt: DateTime.parse('2026-05-05T12:00:00.000Z'),
      ),
    ]);

    expect(afterComplete, isEmpty);
    expect(afterRefresh, isEmpty);
    expect(await repository.loadAssignments(), isEmpty);
  });

  test(
    'batch hide and restore updates every group source atomically',
    () async {
      SharedPreferences.setMockInitialValues({});
      final repository = LocalAssignmentRepository();
      final first = Assignment(
        id: 'cx:exam:1:2:3',
        source: AssignmentSource.exam,
        exam: const ExamInfo(examId: '3', courseId: '1', clazzId: '2'),
        courseName: '高等数学',
        title: '期末考试',
        deadlineAt: null,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: DateTime.parse('2026-11-16T08:00:00.000Z'),
      );
      final second = Assignment(
        id: 'cx:examNotice:inbox:notice',
        source: AssignmentSource.exam,
        exam: const ExamInfo(
          examId: 'notice',
          relatedExamId: '3',
          courseId: '1',
          clazzId: '2',
          noticeOnly: true,
        ),
        courseName: '高等数学',
        title: '考试通知',
        deadlineAt: null,
        requirementsText: '',
        status: 'unknown',
        lastSyncedAt: DateTime.parse('2026-11-16T08:01:00.000Z'),
      );

      await repository.mergeAndSave([first, second]);
      await repository.updateCompletionMany([first.id, second.id], true);

      expect(await repository.loadAssignments(), isEmpty);
      expect(
        (await repository.loadHiddenAssignments())
            .map((item) => item.id)
            .toSet(),
        {first.id, second.id},
      );

      await repository.updateCompletionMany([first.id, second.id], false);
      expect(
        (await repository.loadAssignments()).map((item) => item.id).toSet(),
        {first.id, second.id},
      );
    },
  );

  test('batch hide rejects a stale account/session before writing', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = LocalAssignmentRepository();
    final assignment = Assignment(
      id: 'cx:work:1:2:stale',
      courseName: '大学英语',
      title: '旧会话作业',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.parse('2026-11-16T08:00:00.000Z'),
    );
    await repository.mergeAndSave([assignment]);

    await expectLater(
      repository.updateCompletionMany(
        [assignment.id],
        true,
        canCommit: () async => false,
      ),
      throwsStateError,
    );
    expect(await repository.loadHiddenAssignments(), isEmpty);
    expect((await repository.loadAssignments()).single.id, assignment.id);
  });

  group('Phase 2A PinnedAssignments v2 persistence', () {
    test(
      'migrates v1 pins without manual order, preserves v2 order per account, and rolls back failed writes',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repository = LocalAssignmentRepository();
        await repository.activateAccount('alice');
        await repository.savePinnedIds({'w-b', 'w-a'}, 'alice');

        final migrated = await repository.loadPinnedAssignments('alice');
        expect(migrated.manuallyOrdered, isFalse);
        expect(migrated.keys, unorderedEquals(['w-a', 'w-b']));

        final ordered = PinnedAssignments(
          keys: ['w-b', 'w-c', 'w-a'],
          manuallyOrdered: true,
        );
        await repository.savePinnedAssignments(ordered, 'alice');
        expect((await repository.loadPinnedAssignments('alice')), ordered);
        expect(await repository.loadPinnedIds('alice'), {'w-a', 'w-b', 'w-c'});

        await repository.activateAccount('bob');
        expect((await repository.loadPinnedAssignments('bob')).isEmpty, isTrue);

        await repository.activateAccount('alice');
        expect((await repository.loadPinnedAssignments('alice')), ordered);

        // Failed write reloads SharedPreferences and preserves prior snapshot.
        final prefs = await SharedPreferences.getInstance();
        final originalStore = SharedPreferencesStorePlatform.instance;
        addTearDown(
          () => SharedPreferencesStorePlatform.instance = originalStore,
        );
        SharedPreferencesStorePlatform.instance = _FailingPinPreferences({
          for (final k in prefs.getKeys()) 'flutter.$k': prefs.get(k)!,
        });
        await expectLater(
          repository.savePinnedAssignments(
            PinnedAssignments(keys: ['w-x'], manuallyOrdered: true),
            'alice',
          ),
          throwsA(isA<LocalStorageWriteException>()),
        );
        expect((await repository.loadPinnedAssignments('alice')), ordered);
      },
    );

    test(
      'course metadata persists per account and decodes legacy 3-key course_refs cache',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repository = LocalAssignmentRepository();
        await repository.activateAccount('alice');
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'course_refs',
          jsonEncode([
            {'courseId': '1', 'clazzId': '2', 'name': '旧格式课程'},
          ]),
        );
        final legacyCourses = await repository.loadCourses(account: 'alice');
        expect(legacyCourses.single.teacherNames, isEmpty);
        expect(legacyCourses.single.folderName, isNull);

        const enriched = CourseRef(
          courseId: '1',
          clazzId: '2',
          name: '旧格式课程',
          teacherNames: ['赵老师', '钱老师'],
          folderName: '2026年秋',
        );
        await repository.saveCourses([enriched], account: 'alice');
        await repository.activateAccount('bob');
        expect(await repository.loadCourses(account: 'bob'), isEmpty);
        await repository.activateAccount('alice');
        final reloaded = await repository.loadCourses(account: 'alice');
        expect(reloaded.single.teacherNames, ['赵老师', '钱老师']);
        expect(reloaded.single.folderName, '2026年秋');
      },
    );

    test(
      'M5 verified raw cache skips redundant decode, preserves damaged backup on external corruption, clears on account switch/clear, and saves >32KiB snapshots via Isolate.run',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repository = LocalAssignmentRepository();
        await repository.activateAccount('alice');

        // 1) > 32 KiB notebook + personal workspace + journal roundtrip via real Isolate.run
        final entryNote = '备考笔记' * 250;
        final largeNotebook = StudyNotebook(
          entries: List.generate(
            40,
            (i) => ManualEntry(
              id: 'manual-large-$i',
              title: '大型待办快照测试$i',
              kind: 'todo',
              note: entryNote,
            ),
          ),
        );
        expect(largeNotebook.encode().length, greaterThan(32 * 1024));
        await repository.saveNotebook(largeNotebook, 'alice');
        final loadedNotebook = await repository.loadNotebook();
        expect(loadedNotebook.entries, hasLength(40));
        expect(loadedNotebook.entries.first.note, entryNote);

        // Subsequent save with identical verified raw hits cache cleanly.
        await repository.saveNotebook(loadedNotebook, 'alice');
        expect(repository.recoveryWarning, isNull);

        // 2) External corruption of the same key MUST bypass cache and trigger _backupDamagedValue.
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('notebook_v1', '{corrupted-json');
        await repository.saveNotebook(StudyNotebook(), 'alice');
        expect(
          prefs.getString('notebook_v1_recovery_backup'),
          '{corrupted-json',
        );
        expect(repository.recoveryWarning, isNotNull);

        // 3) Large >32KiB journal mergeAndSave via Isolate.run
        final largeAssignments = List.generate(
          80,
          (i) => Assignment(
            id: 'cx:large:$i',
            courseName: '计算机网络',
            title: '第$i次大作业',
            deadlineAt: DateTime(2026, 5, 20, 18),
            requirementsText: '详细要求内容' * 120,
            status: 'pending',
            lastSyncedAt: DateTime(2026, 5, 10),
          ),
        );
        await repository.mergeAndSave(largeAssignments);
        final loadedJournal = await repository.loadJournal();
        expect(loadedJournal, hasLength(80));

        // 4) Post-encode canCommit re-check aborts stale large snapshot write
        //    after Isolate.run encoding completes.
        var checks = 0;
        await expectLater(
          repository.mergeAndSave(
            largeAssignments,
            canCommit: () async {
              checks++;
              return checks == 1;
            },
          ),
          throwsA(isA<StaleSessionWriteException>()),
        );
        expect(checks, 2);

        // 5) Account switch & clear invalidate verified raw cache safely.
        await repository.activateAccount('bob');
        expect((await repository.loadNotebook()).entries, isEmpty);
        await repository.clear();
        await repository.activateAccount('alice');
        expect((await repository.loadNotebook()).entries, isEmpty);
      },
    );
  });

  test(
    'reconcileExternalSyncState short-circuits on switch checkpoint and owner mismatch before reading timestamps',
    () async {
      await TestStorageSeeder.seedThroughRepositories();
      final store = JournalTestHarness.createControllers(
        notificationService: core_fakes.Notifications(),
        sessionStore: core_fakes.Session(),
        widgetSnapshotService: core_fakes.WidgetService(),
        chaoxingClient: core_fakes.Client(),
        manageBackgroundSchedule: false,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      expect(store.session.isAuthenticated, isTrue);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('journal_account_switch', 'busy');
      await prefs.setInt('sync_data_at', 42);
      expect(await store.syncController.reconcileExternalSyncState(), isFalse);

      await prefs.remove('journal_account_switch');
      await prefs.setString(
        'journal_account_owner',
        AccountIdentity.hash('foreign-student'),
      );
      await prefs.setInt('sync_attempt_at', 42);
      expect(await store.syncController.reconcileExternalSyncState(), isFalse);
    },
  );

  test(
    'direct saveCourseTermPreferences skips reload on hot cache and rejects pending switch checkpoint without recovering it',
    () async {
      final originalPlatform = SharedPreferencesStorePlatform.instance;
      final countingStore = _CountingPreferencesStore();
      SharedPreferencesStorePlatform.instance = countingStore;
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferencesStorePlatform.instance = originalPlatform;
        SharedPreferences.resetStatic();
      });

      final repo = LocalAssignmentRepository();
      addTearDown(repo.dispose);
      await repo.activateAccount('syntheticA');

      final startReads = countingStore.getAllCount;
      await repo.saveCourseTermPreferences(
        const CourseTermPreferences.empty(),
        'syntheticA',
      );
      expect(countingStore.getAllCount - startReads, 0);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('journal_account_switch', '{damaged');
      await expectLater(
        repo.saveCourseTermPreferences(
          const CourseTermPreferences.empty(),
          'syntheticA',
        ),
        throwsA(isA<StaleSessionWriteException>()),
      );
      expect(prefs.containsKey('journal_account_switch'), isTrue);
      expect(
        prefs.containsKey('journal_account_switch_recovery_backup'),
        isFalse,
      );
    },
  );

  test(
    'syncAssignments samples change-log clock inside the scoped write lease after admission',
    () async {
      await TestStorageSeeder.seedThroughRepositories();
      final repo = _ObservedScopedWriteRepository();
      addTearDown(repo.dispose);
      final store = JournalTestHarness.createControllers(
        repository: repo,
        sessionStore: core_fakes.Session(),
        notificationService: core_fakes.Notifications(),
        widgetSnapshotService: core_fakes.WidgetService(),
        chaoxingClient: core_fakes.Client(),
        manageBackgroundSchedule: false,
        clock: () => DateTime.utc(
          2026,
          12,
          7,
          0,
          0,
          Zone.current[_scopedWriteZoneMark] == true ? 2 : 1,
        ),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        AssignmentChangeLog.key,
        '{"version":1,"initialized":true,"events":[]}',
      );
      await store.sync.syncAssignments();

      final seconds = store.sync.changes
          .map((AssignmentChange c) => c.at.toUtc().second)
          .toList();
      expect(seconds, isNotEmpty);
      expect(seconds, everyElement(2));
    },
  );
}

final Object _scopedWriteZoneMark = Object();

class _ObservedScopedWriteRepository extends LocalAssignmentRepository {
  @override
  Future<T> runScopedWrite<T>(
    Future<T> Function(SharedPreferences) action, {
    String? account,
    Future<bool> Function()? canCommit,
    String rejectedMessage = 'rejected',
  }) => super.runScopedWrite(
    (SharedPreferences p) => runZoned(
      () => action(p),
      zoneValues: <Object?, Object?>{_scopedWriteZoneMark: true},
    ),
    account: account,
    canCommit: canCommit,
    rejectedMessage: rejectedMessage,
  );
}

class _CountingPreferencesStore extends InMemorySharedPreferencesStore {
  _CountingPreferencesStore() : super.empty();

  int getAllCount = 0;

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    getAllCount++;
    return super.getAllWithParameters(parameters);
  }
}

class _FailingPinPreferences extends InMemorySharedPreferencesStore {
  _FailingPinPreferences(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.pinned_assignments_v2') return false;
    return super.setValue(valueType, key, value);
  }
}

class _UncertainPersonalPreferences extends InMemorySharedPreferencesStore {
  _UncertainPersonalPreferences(super.data, {required this.persisted})
    : super.withData();

  final bool persisted;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final notebook = key == 'flutter.notebook_v1';
    final workspace = key == 'flutter.personal_workspace_v1';
    if (!notebook && !workspace) return super.setValue(valueType, key, value);
    if (persisted) await super.setValue(valueType, key, value);
    if (workspace) throw StateError('platform did not acknowledge the write');
    return false;
  }
}
