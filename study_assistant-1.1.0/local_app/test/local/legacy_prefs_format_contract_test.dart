import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/testing.dart';

import '../support/shared_prefs_contract_harness.dart';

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

  String archiveJson(String ownerHash, Map<String, Object?> values) =>
      jsonEncode(<String, Object?>{'owner': ownerHash, 'values': values});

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
          await fixture.readRawString('journal_account_switch_recovery_owner'),
          hashA,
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
      'CT-03a: damaged switch without formal A archive archives distinguishable B raw notebook into A archive',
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
        expect(
          await fixture.readRawString('journal_account_switch_recovery_owner'),
          hashA,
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
        final archivedA = await fixture.readRawString(
          'journal_account_archive_$hashA',
        );
        expect(archivedA, isNotNull);
        expect(
          ((jsonDecode(archivedA!) as Map<String, dynamic>)['values']
              as Map<String, dynamic>)['notebook_v1'],
          fromB,
        );

        await fixture.repository.activateAccount('A', previousAccount: 'B');
        expect(
          (await fixture.repository.loadNotebook()).entries.single.id,
          'from-B-unarchived',
        );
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
                }),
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
      'Issue-b probe (ruling P2-7): first activateAccount(A) after damaged switch with B raw notebook currently returns early and exposes B notebook on loadNotebook',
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

        // Confirmed baseline behavior (issue b, P0, ruling P2-7):
        // First activation of A returns early at line 1841, so loadNotebook()
        // reads B's raw `only-B` data directly instead of A's formal archive.
        expect(loadedOnFirstActivate.entries.single.id, 'only-B');
        expect(fixture.repository.syncCheckpointNeedsRecovery, isTrue);
        expect(
          await fixture.readRawString('journal_account_switch_recovery_owner'),
          hashA,
        );
        expect(
          await fixture.readRawString('journal_account_archive_$hashA'),
          formalA,
        );
      },
    );
  });
}
