import 'package:collection/collection.dart';
import 'package:journal_core/journal_core.dart';

import '../repositories/notification_ledger_repository.dart';
import '../storage_exceptions.dart';
import 'storage_contract_harness.dart';

/// Authoritative ordered list of behavioral contract cases executed against
/// both the baseline SharedPreferences repositories and any future engine
/// implementation (ruling P2-3, P2-4, P2-5).
const List<String> repositoryContractCaseNames = <String>[
  'CT-01: account switch round-trip keeps edited active notebook across cold reopen',
  'CT-05a: normal notebook corruption backs up original, returns empty fallback, raises warning, and blocks backup export',
  'CT-05b: oversized (>4 MiB) notebook damage throws StateError and preserves raw slot',
  'CT-05c: fifth distinct notebook corruption hits history cap (3) and throws StateError without evicting',
  'CT-05d: failed recovery backup write throws StateError and blocks empty overwrite',
  'CT-06: cleared pending damaged checkpoint keeps recovery fence across reopen and requires latest fingerprint',
  'CT-08: cloud notebook and settings progress CAS mismatches reject with zero writes and zero stageKey calls',
  'P2-5: interrupted two-key notebook sync transaction recovers atomically across cold restart from durable image',
  'CT-09: commitCloudSettingsSnapshot merges non-conflicting coursework, rejects conflicts/overflow with zero writes, and rolls back on mid-transaction failure',
  'CT-10: restoreBackupSnapshot rolls back all 10 domains, cloud metadata, and absent unfollowed/offsets slots on final courseTermPreferences failure',
  'CT-12a: notification recovery rejects cross-category pending and active contamination with zero wrongful cancellations',
  'CT-12b: notification staging recovery cancels only temporary newIds, preserves oldIds, and removes journal',
  'CT-12c: notification committed old-cancel failure stops before writing active and preserves committed journal until retry',
  'CT-12d: notification manual committed allows partial cleanup when getActiveNotifications fails while non-manual refuses',
  'CT-13a: notification commit ACK loss with failed inner reload recovers forward when outer reload observes exact committed batch',
  'CT-13b: notification commit ACK loss keeps both batches and warns when outer reload sees same phase but different batch',
  'CT-13c: notification commit ACK loss recreates missing staging journal before cancelling newIds',
  'CT-14a: journal merge rule 1 promotes legacy peer-review label to submitted while preserving typed classroom tasks',
  'CT-14b: journal merge rule 2 retains exam historical times on refresh without fabricating trusted alarm times',
  'CT-14c: journal merge rule 3 retains multi-alias classroom conflicts and blocks work-URL pollution and generic overwrites',
  'CT-14d: journal merge rule 4 preserves prior trusted deadlines on read failure or completed refresh and excludes epoch-0 backups',
  'CT-14e: journal merge rule 5 migrates hidden flag when collapsing a unique legacy work alias into canonical ID',
  'CT-14f: journal merge rule 6 blocks ambiguous non-returned responses from undoing completed status while allowing explicit returned',
];

const ListEquality<Object?> _listEq = ListEquality<Object?>();
const SetEquality<Object?> _setEq = SetEquality<Object?>();

void _check(bool condition, String message) {
  if (!condition) {
    throw StateError('Contract assertion failed: $message');
  }
}

void _checkEqual(Object? actual, Object? expected, String label) {
  if (actual != expected) {
    throw StateError(
      'Contract assertion failed ($label): expected <$expected>, actual <$actual>',
    );
  }
}

void _checkListEqual(
  List<Object?> actual,
  List<Object?> expected,
  String label,
) {
  if (!_listEq.equals(actual, expected)) {
    throw StateError(
      'Contract assertion failed ($label): expected list $expected, actual $actual',
    );
  }
}

void _checkSetEqual(Set<Object?> actual, Set<Object?> expected, String label) {
  if (!_setEq.equals(actual, expected)) {
    throw StateError(
      'Contract assertion failed ($label): expected set $expected, actual $actual',
    );
  }
}

Future<E> _checkThrows<E extends Object>(
  Future<Object?> Function() action,
  String label,
) async {
  try {
    await action();
  } on E catch (error) {
    return error;
  } catch (other) {
    throw StateError(
      'Contract assertion failed ($label): expected $E, got ${other.runtimeType}: $other',
    );
  }
  throw StateError(
    'Contract assertion failed ($label): expected $E to be thrown, but completed normally',
  );
}

Future<bool> _alwaysCommit() async => true;

StudyNotebook _notebookWith(String id, String title) => StudyNotebook(
  entries: <ManualEntry>[
    ManualEntry(id: id, title: title, kind: ManualEntry.kindTodo),
  ],
);

Assignment _sampleFutureAssignment(String id) => Assignment(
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

Assignment _classroomTask({
  required String id,
  String course = 'c10',
  String clazz = 'cl20',
  String active = 'act30',
  int? type = 35,
  String status = 'pending',
  AssignmentAvailability availability = AssignmentAvailability.available,
  String requirementsText = '',
  DateTime? observedAt,
  String? submitUrl,
}) => Assignment(
  id: id,
  source: AssignmentSource.classroomActivity,
  activityType: type,
  availability: availability,
  courseName: '操作系统',
  title: '课堂讨论',
  requirementsText: requirementsText,
  status: status,
  deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
  deadlineTrusted: true,
  deadlineRawText: '2026-12-20 18:00',
  lastSyncedAt: observedAt ?? DateTime.utc(2026, 12, 1, 8, 0),
  submitUrl:
      submitUrl ??
      'https://mobilelearn.chaoxing.com/page/renwu/task'
          '?courseId=$course&classId=$clazz&activeId=$active',
);

/// Registers the full behavioral contract suite through [register] using a
/// fresh [StorageContractHarness] per case.
///
/// Preconditions use strictly domain repository interfaces and
/// [StorageContractHarness] (zero raw physical storage keys). Returns the
/// ordered list of registered case descriptions for host-side completeness
/// verification (ruling P2-3).
List<String> registerRepositoryContractSuite({
  required ContractTestRegistrar register,
  required Future<StorageContractHarness> Function() createHarness,
}) {
  final registered = <String>[];

  void addCase(
    int index,
    Future<void> Function(StorageContractHarness harness) body,
  ) {
    final name = repositoryContractCaseNames[index];
    registered.add(name);
    register(name, () async {
      final harness = await createHarness();
      try {
        await body(harness);
      } finally {
        await harness.dispose();
      }
    });
  }

  // CT-01 (R1-A1)
  // Preconditions: A saves v1 -> switch B saves bookB -> switch A saves v2 -> cold reopen.
  // Action: activate A and load notebook, switch B and load notebook, switch A and load notebook.
  // Assertions: A keeps v2 across reopen and round-trip (not overwritten by stale archive v1); B reads bookB.
  // Pinned baseline branches: local_assignment_repository.dart:1841,1869-1902.
  addCase(0, (StorageContractHarness harness) async {
    await harness.session.activateAccount('A');
    await harness.personal.saveNotebook(_notebookWith('a-v1', 'A v1'), 'A');
    await harness.session.activateAccount('B', previousAccount: 'A');
    await harness.personal.saveNotebook(_notebookWith('b-1', 'B only'), 'B');
    await harness.session.activateAccount('A', previousAccount: 'B');
    await harness.personal.saveNotebook(_notebookWith('a-v2', 'A v2'), 'A');

    await harness.reopenRepository();
    await harness.session.activateAccount('A');
    final reopenedA = await harness.personal.loadNotebook();
    _checkEqual(reopenedA.entries.length, 1, 'reopened A entry count');
    _checkEqual(reopenedA.entries.single.id, 'a-v2', 'reopened A active v2');

    await harness.session.activateAccount('B', previousAccount: 'A');
    final loadedB = await harness.personal.loadNotebook();
    _checkEqual(loadedB.entries.length, 1, 'B entry count');
    _checkEqual(loadedB.entries.single.id, 'b-1', 'B notebook preserved');

    await harness.session.activateAccount('A', previousAccount: 'B');
    final roundTripA = await harness.personal.loadNotebook();
    _checkEqual(roundTripA.entries.length, 1, 'round-trip A entry count');
    _checkEqual(
      roundTripA.entries.single.id,
      'a-v2',
      'round-trip A keeps latest v2',
    );
  });

  // CT-05a (R1-A2 / Astra B4)
  // Preconditions: active account with corrupted notebook slot (under 4 MiB, backup succeeds).
  // Action: loadNotebook, createBackupSnapshot, cold reopen + loadNotebook.
  // Assertions: returns empty fallback, raises recoveryWarning, preserves raw damaged slot, blocks backup export, never restores damaged backup as valid data.
  // Pinned baseline branches: local_assignment_repository.dart:1445-1448,1544-1546,1594-1596,2697-2722.
  addCase(1, (StorageContractHarness harness) async {
    await harness.session.activateAccount('student');
    await harness.seedCorruptedSlot(
      LogicalStorageSlot.notebook,
      raw: '{damaged-notebook-normal',
    );
    final beforeDigest = await harness.inspectRawSlotDigest(
      LogicalStorageSlot.notebook,
    );
    _check(beforeDigest != null, 'damaged slot digest must exist');

    final loaded = await harness.personal.loadNotebook();
    _check(loaded.entries.isEmpty, 'damaged notebook falls back to empty');
    _check(
      harness.session.recoveryWarning != null,
      'recoveryWarning must be set',
    );
    _checkEqual(
      await harness.inspectRawSlotDigest(LogicalStorageSlot.notebook),
      beforeDigest,
      'raw damaged slot preserved after read fallback',
    );
    final exportErr = await _checkThrows<StateError>(
      () => harness.session.createBackupSnapshot('student'),
      'createBackupSnapshot blocked on recoveryWarning',
    );
    _check(
      exportErr.message.contains('恢复警告'),
      'export error mentions recovery warning',
    );

    await harness.reopenRepository();
    await harness.session.activateAccount('student');
    final reloaded = await harness.personal.loadNotebook();
    _check(
      reloaded.entries.isEmpty,
      'reopened read still returns empty fallback, never backup payload',
    );
    _check(
      harness.session.recoveryWarning != null,
      'recoveryWarning re-raised after reopen',
    );
  });

  // CT-05b (R1-A2 / Astra B4)
  // Preconditions: active account with oversized (>4 MiB) corrupted notebook slot.
  // Action: loadNotebook and saveNotebook(empty).
  // Assertions: both throw StateError (4 MiB cap), recoveryWarning set, raw slot untouched.
  // Pinned baseline branches: local_assignment_repository.dart:2691-2696,1456-1478.
  addCase(2, (StorageContractHarness harness) async {
    await harness.session.activateAccount('student');
    final oversized = '{${'x' * (4 * 1024 * 1024)}';
    await harness.seedCorruptedSlot(
      LogicalStorageSlot.notebook,
      raw: oversized,
    );
    final beforeDigest = await harness.inspectRawSlotDigest(
      LogicalStorageSlot.notebook,
    );

    final loadErr = await _checkThrows<StateError>(
      () => harness.personal.loadNotebook(),
      'oversized damaged load throws StateError',
    );
    _check(loadErr.message.contains('4 MiB'), 'oversized error mentions 4 MiB');
    _check(
      harness.session.recoveryWarning != null,
      'oversized damage sets recoveryWarning',
    );
    await _checkThrows<StateError>(
      () => harness.personal.saveNotebook(StudyNotebook(), 'student'),
      'saveNotebook blocked for oversized damaged primary',
    );
    _checkEqual(
      await harness.inspectRawSlotDigest(LogicalStorageSlot.notebook),
      beforeDigest,
      'oversized damaged raw slot preserved',
    );
  });

  // CT-05c (R1-A2 / Astra B4)
  // Preconditions: 4 distinct corruptions fill primary + 3 history slots, then 5th distinct corruption seeded.
  // Action: loadNotebook and saveNotebook on 5th distinct damaged payload.
  // Assertions: first 4 succeed with empty fallback; 5th throws StateError (3-slot cap) and preserves 5th raw slot.
  // Pinned baseline branches: local_assignment_repository.dart:2707-2712.
  addCase(3, (StorageContractHarness harness) async {
    await harness.session.activateAccount('student');
    for (final raw in <String>['{d-1', '{d-2', '{d-3', '{d-4']) {
      await harness.seedCorruptedSlot(LogicalStorageSlot.notebook, raw: raw);
      final fallback = await harness.personal.loadNotebook();
      _check(fallback.entries.isEmpty, 'damage $raw returns empty fallback');
    }

    await harness.seedCorruptedSlot(LogicalStorageSlot.notebook, raw: '{d-5');
    final fifthDigest = await harness.inspectRawSlotDigest(
      LogicalStorageSlot.notebook,
    );
    final capErr = await _checkThrows<StateError>(
      () => harness.personal.loadNotebook(),
      'fifth distinct corruption throws StateError',
    );
    _check(capErr.message.contains('上限（3 个）'), 'cap error mentions 3-slot cap');
    await _checkThrows<StateError>(
      () => harness.personal.saveNotebook(StudyNotebook(), 'student'),
      'saveNotebook refuses overwrite when recovery history cap reached',
    );
    _checkEqual(
      await harness.inspectRawSlotDigest(LogicalStorageSlot.notebook),
      fifthDigest,
      'fifth damaged payload preserved',
    );
  });

  // CT-05d (R1-A2 / Astra B4)
  // Preconditions: corrupted notebook slot + write fault on notebookRecoveryBackupWrite.
  // Action: loadNotebook and saveNotebook(empty).
  // Assertions: both throw StateError, recoveryWarning reports backup failure, original damaged slot unchanged.
  // Pinned baseline branches: local_assignment_repository.dart:2698-2702.
  addCase(4, (StorageContractHarness harness) async {
    await harness.session.activateAccount('student');
    await harness.seedCorruptedSlot(
      LogicalStorageSlot.notebook,
      raw: '{damaged-backup-write-fail',
    );
    final beforeDigest = await harness.inspectRawSlotDigest(
      LogicalStorageSlot.notebook,
    );
    harness.failWritesOnStep(LogicalWriteStep.notebookRecoveryBackupWrite);

    await _checkThrows<StateError>(
      () => harness.personal.loadNotebook(),
      'backup write failure throws StateError on read',
    );
    _checkEqual(
      harness.writeFaultHitCount(LogicalWriteStep.notebookRecoveryBackupWrite),
      1,
      'loadNotebook must hit notebookRecoveryBackupWrite fault',
    );
    _check(
      harness.session.recoveryWarning?.contains('恢复副本未保存') == true,
      'recoveryWarning indicates backup was not saved',
    );
    harness.failWritesOnStep(LogicalWriteStep.notebookRecoveryBackupWrite);
    await _checkThrows<StateError>(
      () => harness.personal.saveNotebook(StudyNotebook(), 'student'),
      'backup write failure blocks empty overwrite',
    );
    _checkEqual(
      harness.writeFaultHitCount(LogicalWriteStep.notebookRecoveryBackupWrite),
      1,
      'saveNotebook must hit notebookRecoveryBackupWrite fault',
    );
    _checkEqual(
      await harness.inspectRawSlotDigest(LogicalStorageSlot.notebook),
      beforeDigest,
      'original damaged payload untouched when backup write fails',
    );
  });

  // CT-06 (R2-Q2 / Astra B4)
  // Preconditions: damaged checkpoint recovered (pending checkpoint deleted, recovery copy persisted, main state intact) -> cold reopen.
  // Action: inspect cloudPushIsAllowed / loadCloudSettingsSnapshot on reopened repo; seed second damaged checkpoint; attempt clear with stale fingerprint vs latest checkpointRecoveryFingerprint.
  // Assertions: reopened repo still denies push & settings load; stale fingerprint returns false; latest checkpointRecoveryFingerprint clears fence and restores access.
  // Pinned baseline branches: local_assignment_repository.dart:904-906,2112-2142,2282-2301.
  addCase(5, (StorageContractHarness harness) async {
    const owner = 'owner-ct06';
    const work = 'cx:work:1:2:3';
    await harness.session.activateAccount(owner);
    final completed = LocalCourseworkState().withLocallyCompleted(
      work,
      const <String>[],
      true,
    );
    await harness.personal.saveCourseworkState(completed, owner);
    await harness.seedCorruptedSlot(
      LogicalStorageSlot.syncCheckpoint,
      raw: '{damaged-checkpoint-1',
    );
    await harness.session.activateAccount(owner);
    _check(
      harness.session.syncCheckpointNeedsRecovery,
      'first damaged checkpoint enters recovery state',
    );

    await harness.reopenRepository();
    _checkEqual(
      await harness.cloudSync.cloudPushIsAllowed(
        owner,
        canCommit: _alwaysCommit,
      ),
      false,
      'reopened repo must still reject cloud push',
    );
    _check(
      harness.session.syncCheckpointNeedsRecovery,
      'reopened repo preserves syncCheckpointNeedsRecovery',
    );
    await _checkThrows<LocalStorageWriteException>(
      () => harness.cloudSync.loadCloudSettingsSnapshot(
        owner,
        canCommit: _alwaysCommit,
      ),
      'reopened repo blocks loadCloudSettingsSnapshot while recovery pending',
    );
    final oldFingerprint = harness.session.checkpointRecoveryFingerprint;
    _check(
      oldFingerprint != null && oldFingerprint.isNotEmpty,
      'checkpointRecoveryFingerprint must be present',
    );
    final copiesBundle = await harness.session.readCheckpointRecoveryCopies(
      owner,
      canCommit: _alwaysCommit,
    );
    _check(copiesBundle != null, 'recovery copies bundle must be readable');
    _check(
      copiesBundle!.fingerprint != oldFingerprint,
      'bundle fingerprint covers a distinct tuple from checkpointRecoveryFingerprint',
    );

    await harness.seedCorruptedSlot(
      LogicalStorageSlot.syncCheckpoint,
      raw: '{damaged-checkpoint-2',
    );
    await harness.session.activateAccount(owner);
    final latestFingerprint = harness.session.checkpointRecoveryFingerprint;
    _check(
      latestFingerprint != null && latestFingerprint != oldFingerprint,
      'second damaged checkpoint rotates checkpointRecoveryFingerprint',
    );

    _checkEqual(
      await harness.session.clearCloudCheckpointRecoveryBackup(
        owner,
        fingerprint: oldFingerprint!,
        canCommit: _alwaysCommit,
      ),
      false,
      'stale fingerprint must be rejected',
    );
    _check(
      harness.session.syncCheckpointNeedsRecovery,
      'recovery fence stays active after stale fingerprint rejection',
    );
    _checkEqual(
      await harness.cloudSync.cloudPushIsAllowed(
        owner,
        canCommit: _alwaysCommit,
      ),
      false,
      'cloud push stays blocked after stale fingerprint rejection',
    );

    _checkEqual(
      await harness.session.clearCloudCheckpointRecoveryBackup(
        owner,
        fingerprint: latestFingerprint!,
        canCommit: _alwaysCommit,
      ),
      true,
      'latest checkpointRecoveryFingerprint clears recovery backup',
    );
    _checkEqual(
      harness.session.syncCheckpointNeedsRecovery,
      false,
      'recovery fence cleared',
    );
    _checkEqual(
      await harness.cloudSync.cloudPushIsAllowed(
        owner,
        canCommit: _alwaysCommit,
      ),
      true,
      'cloud push allowed after clearing backup',
    );
    await harness.cloudSync.loadCloudSettingsSnapshot(
      owner,
      canCommit: _alwaysCommit,
    );
    _checkEqual(
      await harness.personal.loadCourseworkState(owner),
      completed,
      'intact coursework preserved across recovery and clear',
    );
  });

  // CT-08 (R1-A4 / R2-Q4 / Astra B4)
  // Note (ruling P2-5): under SharedPreferences in a single Dart isolate, peer
  // repositories share the plugin's in-process singleton cache; this verifies
  // CAS mismatch zero-write rejection, not cross-isolate cache invalidation.
  // Preconditions: active account with initialized cloud sync + pins + course terms + settings metadata; open peer repository.
  // Action: mutate each of the 2 notebook sync CAS items and each of the 4 settings CAS items independently via peer, then attempt stale commit/progress writes.
  // Assertions: all 6 stale calls throw StaleSessionWriteException with logicalWriteCount == 0, stageKeyCalls == 0, and peer values intact.
  // Pinned baseline branches: local_assignment_repository.dart:879-882,925,1025-1034.
  addCase(6, (StorageContractHarness harness) async {
    const account = 'alice-ct08';
    await harness.session.activateAccount(account);
    final initialBook = _notebookWith('n-init', 'Initial');
    final initialMeta = CloudSyncMetadata(
      enabled: true,
      vaultId: AccountIdentity.hash('vault-ct08'),
      localWriterSeed: AccountIdentity.hash('seed-ct08'),
      lastServerSeq: 1,
    );
    final bootSnap = await harness.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await harness.cloudSync.commitCloudSyncSnapshot(
      account,
      bootSnap,
      initialBook,
      (metadata: initialMeta, alternateKey: false),
      canCommit: _alwaysCommit,
    );
    await harness.personal.savePinnedAssignments(
      PinnedAssignments(
        keys: const <String>['w-a', 'w-b'],
        manuallyOrdered: true,
      ),
      account,
    );
    await harness.personal.saveCourseTermPreferences(
      CourseTermPreferences(
        entries: const <String, CourseTermOverride>{
          '1:1': CourseTermOverride(manualTermKey: '2026-fall'),
        },
      ),
      account,
    );
    final bootSettingsSnap = await harness.cloudSync.loadCloudSettingsSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await harness.cloudSync.saveCloudSettingsProgress(
      account,
      bootSettingsSnap,
      '{"seq":1}',
      canCommit: _alwaysCommit,
    );

    final peer = await harness.openPeerRepository();

    // 1) commitCloudSyncSnapshot: notebook changed by peer (cloud metadata identical)
    final syncSnap1 = await harness.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerSnap1 = await peer.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerBook1 = _notebookWith('n-peer', 'Peer Edit');
    await peer.cloudSync.commitCloudSyncSnapshot(
      account,
      peerSnap1,
      peerBook1,
      (metadata: initialMeta, alternateKey: false),
      canCommit: _alwaysCommit,
    );
    harness.resetLogicalWriteCount();
    var stageKeyCalls = 0;
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.commitCloudSyncSnapshot(
        account,
        syncSnap1,
        _notebookWith('n-stale', 'Stale'),
        (metadata: initialMeta.copyWith(lastServerSeq: 2), alternateKey: false),
        canCommit: _alwaysCommit,
        stageKey: () async {
          stageKeyCalls++;
        },
      ),
      'commitCloudSyncSnapshot rejects stale notebook',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'notebook CAS mismatch zero writes',
    );
    _checkEqual(stageKeyCalls, 0, 'notebook CAS mismatch zero stageKey calls');
    _checkEqual(
      (await harness.personal.loadNotebook()).entries.single.id,
      'n-peer',
      'peer notebook edit preserved',
    );

    // 2) commitCloudSyncSnapshot: cloud sync metadata changed by peer (notebook identical)
    final syncSnap2 = await harness.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerSnap2 = await peer.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerMeta2 = initialMeta.copyWith(lastServerSeq: 9);
    await peer.cloudSync.commitCloudSyncSnapshot(
      account,
      peerSnap2,
      peerBook1,
      (metadata: peerMeta2, alternateKey: false),
      canCommit: _alwaysCommit,
    );
    harness.resetLogicalWriteCount();
    stageKeyCalls = 0;
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.commitCloudSyncSnapshot(
        account,
        syncSnap2,
        _notebookWith('n-stale-meta', 'Stale Meta'),
        (metadata: initialMeta.copyWith(lastServerSeq: 3), alternateKey: false),
        canCommit: _alwaysCommit,
        stageKey: () async {
          stageKeyCalls++;
        },
      ),
      'commitCloudSyncSnapshot rejects stale cloud metadata',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'cloud meta CAS mismatch zero writes',
    );
    _checkEqual(
      stageKeyCalls,
      0,
      'cloud meta CAS mismatch zero stageKey calls',
    );
    _checkEqual(
      (await harness.cloudSync.loadCloudSyncSettings(
        account,
        canCommit: _alwaysCommit,
      )).metadata?.lastServerSeq,
      9,
      'peer cloud metadata preserved',
    );

    // 3) saveCloudSettingsProgress: pinned_assignments_v2 changed only (order flipped, v1 mirror unchanged)
    final settingsSnapV2 = await harness.cloudSync.loadCloudSettingsSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await peer.personal.savePinnedAssignments(
      PinnedAssignments(
        keys: const <String>['w-b', 'w-a'],
        manuallyOrdered: true,
      ),
      account,
    );
    harness.resetLogicalWriteCount();
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.saveCloudSettingsProgress(
        account,
        settingsSnapV2,
        '{"stale":"v2"}',
        canCommit: _alwaysCommit,
      ),
      'saveCloudSettingsProgress rejects v2 pin reorder',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'pin v2 CAS mismatch zero writes',
    );
    _checkListEqual(
      (await harness.personal.loadPinnedAssignments(account)).keys,
      const <String>['w-b', 'w-a'],
      'peer reordered pins preserved',
    );

    // 4) saveCloudSettingsProgress: pinned_assignment_ids_v1 changed only (v2 unchanged after failed mirror repaired by peer)
    final pinsC = PinnedAssignments(
      keys: const <String>['w-c'],
      manuallyOrdered: true,
    );
    harness.failWritesOnStep(LogicalWriteStep.pinnedLegacyMirrorWrite);
    await _checkThrows<LocalPinMirrorWriteException>(
      () => harness.personal.savePinnedAssignments(pinsC, account),
      'failed mirror write throws LocalPinMirrorWriteException after saving v2',
    );
    harness.clearWriteFaults();
    final settingsSnapMirror = await harness.cloudSync
        .loadCloudSettingsSnapshot(account, canCommit: _alwaysCommit);
    await peer.personal.savePinnedAssignments(pinsC, account);
    harness.resetLogicalWriteCount();
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.saveCloudSettingsProgress(
        account,
        settingsSnapMirror,
        '{"stale":"v1-mirror"}',
        canCommit: _alwaysCommit,
      ),
      'saveCloudSettingsProgress rejects v1 pin mirror change alone',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'pin v1 mirror CAS mismatch zero writes',
    );

    // 5) saveCloudSettingsProgress: course_term_preferences_v1 changed only
    final settingsSnapTerm = await harness.cloudSync.loadCloudSettingsSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerTerms = CourseTermPreferences(
      entries: const <String, CourseTermOverride>{
        '1:1': CourseTermOverride(manualTermKey: '2026-spring'),
      },
    );
    await peer.personal.saveCourseTermPreferences(peerTerms, account);
    harness.resetLogicalWriteCount();
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.saveCloudSettingsProgress(
        account,
        settingsSnapTerm,
        '{"stale":"terms"}',
        canCommit: _alwaysCommit,
      ),
      'saveCloudSettingsProgress rejects stale course terms',
    );
    _checkEqual(harness.logicalWriteCount, 0, 'terms CAS mismatch zero writes');
    _checkEqual(
      (await harness.personal.loadCourseTermPreferences(
        account,
      )).entryFor('1:1')?.manualTermKey,
      '2026-spring',
      'peer course terms preserved',
    );

    // 6) saveCloudSettingsProgress: cloud_sync_settings_meta_v1 changed only
    final settingsSnapMeta = await harness.cloudSync.loadCloudSettingsSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    final peerSettingsSnap = await peer.cloudSync.loadCloudSettingsSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await peer.cloudSync.saveCloudSettingsProgress(
      account,
      peerSettingsSnap,
      '{"seq":42}',
      canCommit: _alwaysCommit,
    );
    harness.resetLogicalWriteCount();
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.saveCloudSettingsProgress(
        account,
        settingsSnapMeta,
        '{"stale":"meta"}',
        canCommit: _alwaysCommit,
      ),
      'saveCloudSettingsProgress rejects stale settings metadata',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'settings meta CAS mismatch zero writes',
    );
    _checkEqual(
      (await harness.cloudSync.loadCloudSettingsSnapshot(
        account,
        canCommit: _alwaysCommit,
      )).metadataRaw,
      '{"seq":42}',
      'peer settings metadata preserved',
    );
  });

  // P2-5 (Ruling P2-5 / Astra B4)
  // Preconditions: active account with cloud sync enabled on notebook v1 + clean metadata.
  // Action: run saveTrackedNotebook adding v2, capture durable image immediately before notebookSyncMetadataWrite (after checkpoint + notebook v2 are durable, before in-process catch rollback runs), then reopenFromImage and activateAccount.
  // Assertions: cold restart recovers checkpoint cleanly back to notebook v1 + clean metadata with zero recoveryWarning and syncCheckpointNeedsRecovery == false.
  // Pinned baseline branches: local_assignment_repository.dart:1178-1190,1216-1288.
  addCase(7, (StorageContractHarness harness) async {
    const account = 'alice-p2-5';
    await harness.session.activateAccount(account);
    final v1 = _notebookWith('entry-v1', 'Before Crash');
    final cleanMeta = CloudSyncMetadata(
      enabled: true,
      vaultId: AccountIdentity.hash('vault-p2-5'),
      localWriterSeed: AccountIdentity.hash('seed-p2-5'),
      lastServerSeq: 5,
    );
    final boot = await harness.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await harness.cloudSync.commitCloudSyncSnapshot(account, boot, v1, (
      metadata: cleanMeta,
      alternateKey: false,
    ), canCommit: _alwaysCommit);

    final interruptedImage = await harness.captureInterruptedStateAt(
      LogicalWriteStep.notebookSyncMetadataWrite,
      () => harness.personal.saveTrackedNotebook(
        account,
        (StudyNotebook current) => StudyNotebook(
          entries: <ManualEntry>[
            ...current.entries,
            const ManualEntry(
              id: 'entry-v2',
              title: 'Half Committed',
              kind: ManualEntry.kindTodo,
            ),
          ],
        ),
        now: DateTime.utc(2026, 12, 7, 12, 0),
        canCommit: _alwaysCommit,
      ),
    );

    await harness.reopenFromImage(interruptedImage);
    await harness.session.activateAccount(account);

    final recoveredBook = await harness.personal.loadNotebook();
    _checkListEqual(
      recoveredBook.entries.map((ManualEntry e) => e.id).toList(),
      const <String>['entry-v1'],
      'half-committed v2 notebook must roll back to v1 on cold restart',
    );
    final recoveredMeta = (await harness.cloudSync.loadCloudSyncSettings(
      account,
      canCommit: _alwaysCommit,
    )).metadata;
    _check(recoveredMeta != null, 'cloud sync metadata must remain present');
    _checkSetEqual(
      recoveredMeta!.dirtyEntryIds,
      const <String>{},
      'dirtyEntryIds rolled back to clean pre-image',
    );
    _checkEqual(
      harness.session.syncCheckpointNeedsRecovery,
      false,
      'valid interrupted checkpoint recovers cleanly',
    );
    _checkEqual(
      harness.session.recoveryWarning,
      null,
      'clean checkpoint recovery leaves no warning',
    );
  });

  // CT-09 (R1-A4 / R2-Q4 / Astra B4)
  // Preconditions: active account + peer repository.
  // Action: (1) non-conflicting merge with peer's unrelated coursework edit; (2) re-read snapshot -> touched coursework conflict; (3) settings snapshot mismatch; (4) maxEntries overflow; (5) mid-transaction failure on cloudSettingsCourseworkWrite with all preceding keys mutated.
  // Assertions: (1) returns true & keeps both entries; (2) returns false with 0 writes; (3) throws StaleSessionWriteException with 0 writes; (4) returns false with 0 writes; (5) throws LocalStorageWriteException and cold reopen confirms all preceding keys rolled back and peer's untouched coursework intact.
  // Pinned baseline branches: local_assignment_repository.dart:953,959-960,967,986-1004,1197-1213.
  addCase(8, (StorageContractHarness harness) async {
    const owner = 'owner-ct09';
    const work = 'cx:work:1:2:3';
    const otherWork = 'cx:work:1:2:4';
    const work2 = 'cx:work:1:2:5';
    await harness.session.activateAccount(owner);
    final peer = await harness.openPeerRepository();

    // 1) Non-conflicting merge
    final snap1 = await harness.cloudSync.loadCloudSettingsSnapshot(
      owner,
      canCommit: _alwaysCommit,
    );
    final otherCompleted = LocalCourseworkState().withLocallyCompleted(
      otherWork,
      const <String>[],
      true,
    );
    await peer.personal.saveCourseworkState(otherCompleted, owner);
    final workRow = LocalCourseworkState()
        .withLocallyCompleted(work, const <String>[], true)
        .entries[work]!;
    final pins1 = PinnedAssignments(
      keys: const <String>[work],
      manuallyOrdered: true,
    );
    final terms1 = CourseTermPreferences(
      entries: const <String, CourseTermOverride>{
        '1:2': CourseTermOverride(manualTermKey: '2026-fall'),
      },
    );
    final mergedOk = await harness.cloudSync.commitCloudSettingsSnapshot(
      owner,
      snap1,
      pins1,
      terms1,
      '{"v":1}',
      canCommit: _alwaysCommit,
      courseworkChanges: <String, CourseworkSyncChange>{
        work: (before: null, after: workRow),
      },
    );
    _checkEqual(mergedOk, true, 'non-conflicting coursework merge succeeds');
    final mergedState = await peer.personal.loadCourseworkState(owner);
    _checkSetEqual(
      mergedState.entries.keys.toSet(),
      const <String>{work, otherWork},
      'merged coursework keeps both work and peer otherWork',
    );

    // 2) Re-read snapshot -> touched coursework conflict -> returns false, zero writes
    final snap2 = await harness.cloudSync.loadCloudSettingsSnapshot(
      owner,
      canCommit: _alwaysCommit,
    );
    harness.resetLogicalWriteCount();
    final conflictResult = await harness.cloudSync.commitCloudSettingsSnapshot(
      owner,
      snap2,
      const PinnedAssignments.empty(),
      const CourseTermPreferences.empty(),
      '{"v":2}',
      canCommit: _alwaysCommit,
      courseworkChanges: const <String, CourseworkSyncChange>{
        work: (before: null, after: null),
      },
    );
    _checkEqual(
      conflictResult,
      false,
      'touched coursework conflict returns false',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'touched conflict performs zero writes',
    );
    _checkEqual(
      (await harness.cloudSync.loadCloudSettingsSnapshot(
        owner,
        canCommit: _alwaysCommit,
      )).metadataRaw,
      '{"v":1}',
      'metadata unchanged after coursework conflict',
    );

    // 3) Settings snapshot mismatch -> throws StaleSessionWriteException, zero writes
    final peerPins = PinnedAssignments(
      keys: const <String>[otherWork],
      manuallyOrdered: true,
    );
    await peer.personal.savePinnedAssignments(peerPins, owner);
    harness.resetLogicalWriteCount();
    await _checkThrows<StaleSessionWriteException>(
      () => harness.cloudSync.commitCloudSettingsSnapshot(
        owner,
        snap2,
        pins1,
        terms1,
        '{"v":3}',
        canCommit: _alwaysCommit,
      ),
      'settings snapshot mismatch throws StaleSessionWriteException',
    );
    _checkEqual(
      harness.logicalWriteCount,
      0,
      'settings mismatch performs zero writes',
    );
    _checkEqual(
      await harness.personal.loadPinnedAssignments(owner),
      peerPins,
      'peer pins preserved after settings mismatch',
    );

    // 4) Exceeding LocalCourseworkState.maxEntries -> returns false, zero writes
    final fullEntries = <String, LocalCourseworkEntry>{
      for (var i = 0; i < LocalCourseworkState.maxEntries; i++)
        'cx:work:9:9:$i': const LocalCourseworkEntry(locallyCompleted: true),
    };
    await peer.personal.saveCourseworkState(
      LocalCourseworkState(entries: fullEntries),
      owner,
    );
    final snap3 = await harness.cloudSync.loadCloudSettingsSnapshot(
      owner,
      canCommit: _alwaysCommit,
    );
    harness.resetLogicalWriteCount();
    final overflowResult = await harness.cloudSync.commitCloudSettingsSnapshot(
      owner,
      snap3,
      pins1,
      terms1,
      '{"v":4}',
      canCommit: _alwaysCommit,
      courseworkChanges: const <String, CourseworkSyncChange>{
        'cx:work:9:9:overflow': (
          before: null,
          after: LocalCourseworkEntry(locallyCompleted: true),
        ),
      },
    );
    _checkEqual(
      overflowResult,
      false,
      'overflow beyond maxEntries returns false',
    );
    _checkEqual(harness.logicalWriteCount, 0, 'overflow performs zero writes');

    // 5) Mid-transaction write failure on cloudSettingsCourseworkWrite rolls back all mutated preceding keys
    await peer.personal.saveCourseworkState(otherCompleted, owner);
    final snap4 = await harness.cloudSync.loadCloudSettingsSnapshot(
      owner,
      canCommit: _alwaysCommit,
    );
    final mutatedPins = PinnedAssignments(
      keys: const <String>[work2, otherWork],
      manuallyOrdered: true,
    );
    final mutatedTerms = CourseTermPreferences(
      entries: const <String, CourseTermOverride>{
        '1:2': CourseTermOverride(manualTermKey: '2026-spring'),
      },
    );
    harness.failWritesOnStep(LogicalWriteStep.cloudSettingsCourseworkWrite);
    await _checkThrows<LocalStorageWriteException>(
      () => harness.cloudSync.commitCloudSettingsSnapshot(
        owner,
        snap4,
        mutatedPins,
        mutatedTerms,
        '{"v":5}',
        canCommit: _alwaysCommit,
        courseworkChanges: <String, CourseworkSyncChange>{
          work2: (before: null, after: workRow),
        },
      ),
      'mid-transaction coursework write failure throws LocalStorageWriteException',
    );
    _checkEqual(
      harness.writeFaultHitCount(LogicalWriteStep.cloudSettingsCourseworkWrite),
      1,
      'commitCloudSettingsSnapshot must reach and hit cloudSettingsCourseworkWrite fault',
    );
    harness.clearWriteFaults();

    await harness.reopenRepository();
    await harness.session.activateAccount(owner);
    _checkEqual(
      await harness.personal.loadPinnedAssignments(owner),
      peerPins,
      'pins rolled back after coursework write failure',
    );
    _checkEqual(
      await harness.personal.loadCourseTermPreferences(owner),
      terms1,
      'course terms rolled back after coursework write failure',
    );
    _checkEqual(
      (await harness.cloudSync.loadCloudSettingsSnapshot(
        owner,
        canCommit: _alwaysCommit,
      )).metadataRaw,
      '{"v":1}',
      'settings metadata rolled back after coursework write failure',
    );
    _checkEqual(
      await harness.personal.loadCourseworkState(owner),
      otherCompleted,
      'peer untouched coursework preserved after rollback',
    );
    // Re-running a CAS-protected settings write against the pre-failure
    // snapshot (`snap4`) checks all 4 settings checkpoint keys including the
    // legacy pin compatibility mirror, catching a partial rollback that
    // restores v2 pins while leaving the legacy pin mirror dirty.
    final postRollbackProgress = await harness.cloudSync
        .saveCloudSettingsProgress(
          owner,
          snap4,
          '{"v":1}',
          canCommit: _alwaysCommit,
        );
    _checkEqual(
      postRollbackProgress.metadataRaw,
      '{"v":1}',
      'pre-failure 4-key settings CAS (including legacy pin mirror) passes after rollback',
    );
  });

  // CT-10 (R1-A4 / R2-Q4 / Astra B4)
  // Preconditions: active account with absent unfollowed/offsets slots, active cloud sync tracking, and initial data across all domains; valid same-account backup with incremental data in all 10 categories; write fault on final backupCourseTermWrite.
  // Action: restoreBackupSnapshot -> catch failure -> cold reopen and read back all 10 domains + cloud metadata + absent slot flags.
  // Assertions: throws LocalStorageWriteException; all 10 domains + cloud metadata match pre-restore values and unfollowed/offsets remain absent.
  // Pinned baseline branches: local_assignment_repository.dart:1649-1659,1670-1685,1737-1745,1807-1823.
  addCase(9, (StorageContractHarness harness) async {
    const account = 'alice-ct10';
    final now = DateTime.utc(2026, 12, 7, 10, 0);
    await harness.session.activateAccount(account);
    _checkEqual(
      await harness.hasLogicalSlot(LogicalStorageSlot.unfollowedCourses),
      false,
      'unfollowed slot initially absent',
    );
    _checkEqual(
      await harness.hasLogicalSlot(LogicalStorageSlot.reminderOffsets),
      false,
      'reminderOffsets slot initially absent',
    );

    final initialAssignment = _sampleFutureAssignment('cx:work:1:1:init');
    await harness.coursework.mergeAndSave(<Assignment>[initialAssignment]);
    const initialCourse = CourseRef(courseId: '1', clazzId: '1', name: '初始课程');
    await harness.coursework.saveCourses(const <CourseRef>[
      initialCourse,
    ], account: account);
    final initialPersonal = PersonalWorkspace(
      work: const <String, PersonalWork>{
        'cx:work:1:1:init': PersonalWork(note: 'initial-note'),
      },
      summaryHour: 19,
    );
    await harness.personal.savePersonalWorkspace(initialPersonal, account);

    final initialBook = _notebookWith('todo-init', '初始待办');
    final initialCloudMeta = CloudSyncMetadata(
      enabled: true,
      vaultId: AccountIdentity.hash('vault-ct10'),
      localWriterSeed: AccountIdentity.hash('seed-ct10'),
      lastServerSeq: 3,
    );
    final cloudSnap = await harness.cloudSync.loadCloudSyncSnapshot(
      account,
      canCommit: _alwaysCommit,
    );
    await harness.cloudSync.commitCloudSyncSnapshot(
      account,
      cloudSnap,
      initialBook,
      (metadata: initialCloudMeta, alternateKey: false),
      canCommit: _alwaysCommit,
    );
    final initNoticeId = 'cx:notice:${AccountIdentity.hash('notice-init')}';
    final importedNoticeId =
        'cx:notice:${AccountIdentity.hash('notice-imported')}';
    final initialNotices = CourseNoticeCollection(
      items: <CourseNotice>[
        CourseNotice(
          id: initNoticeId,
          courseId: '1',
          clazzId: '1',
          courseName: '初始课程',
          title: '初始通知',
          lastSyncedAt: now,
        ),
      ],
    );
    await harness.personal.saveCourseNotices(initialNotices, account);
    final initialChapters = CourseChapterCatalog(
      byCourse: <String, CourseChapterSnapshot>{
        '1:1': CourseChapterSnapshot(
          courseId: '1',
          clazzId: '1',
          courseName: '初始课程',
          lastSyncedAt: now,
        ),
      },
    );
    await harness.personal.saveCourseChapters(initialChapters, account);
    final initialPins = PinnedAssignments(
      keys: const <String>['cx:work:1:1:init'],
      manuallyOrdered: true,
    );
    await harness.personal.savePinnedAssignments(initialPins, account);
    final initialCoursework = LocalCourseworkState().withLocallyCompleted(
      'cx:work:1:1:init',
      const <String>[],
      true,
    );
    await harness.personal.saveCourseworkState(initialCoursework, account);
    final initialTerms = CourseTermPreferences(
      entries: const <String, CourseTermOverride>{
        '1:1': CourseTermOverride(manualTermKey: '2026-fall'),
      },
    );
    await harness.personal.saveCourseTermPreferences(initialTerms, account);

    final backup = BackupSnapshot.create(
      owner: BackupSnapshot.ownerFor(account),
      createdAt: now,
      records: <Assignment>[_sampleFutureAssignment('cx:work:2:2:imported')],
      hidden: const <String>{},
      courses: const <CourseRef>[
        CourseRef(courseId: '2', clazzId: '2', name: '备份新增课程'),
      ],
      unfollowed: const <String>{'2:2'},
      reminderOffsets: const <int>[45],
      autoSyncIntervalMinutes: 30,
      personal: PersonalWorkspace(
        work: const <String, PersonalWork>{
          'cx:work:2:2:imported': PersonalWork(note: 'backup-note'),
        },
        plans: const <DailyPlanItem>[
          DailyPlanItem('cx:work:2:2:imported', '2026-12-08', 30),
        ],
      ),
      notebook: _notebookWith('todo-imported', '备份新增待办'),
      notices: CourseNoticeCollection(
        items: <CourseNotice>[
          CourseNotice(
            id: importedNoticeId,
            courseId: '2',
            clazzId: '2',
            courseName: '备份新增课程',
            title: '备份新增通知',
            lastSyncedAt: now,
          ),
        ],
      ),
      chapters: CourseChapterCatalog(
        byCourse: <String, CourseChapterSnapshot>{
          '2:2': CourseChapterSnapshot(
            courseId: '2',
            clazzId: '2',
            courseName: '备份新增课程',
            lastSyncedAt: now,
          ),
        },
      ),
      pinned: PinnedAssignments(
        keys: const <String>['cx:work:2:2:imported'],
        manuallyOrdered: true,
      ),
      courseworkState: LocalCourseworkState().withLocallyCompleted(
        'cx:work:2:2:imported',
        const <String>[],
        true,
      ),
      courseTermPreferences: CourseTermPreferences(
        entries: const <String, CourseTermOverride>{
          '2:2': CourseTermOverride(manualTermKey: '2026-spring'),
        },
      ),
    );

    harness.failWritesOnStep(LogicalWriteStep.backupCourseTermWrite);
    await _checkThrows<LocalStorageWriteException>(
      () => harness.session.restoreBackupSnapshot(backup, account),
      'final courseTermPreferences write failure aborts restoreBackupSnapshot',
    );
    _checkEqual(
      harness.writeFaultHitCount(LogicalWriteStep.backupCourseTermWrite),
      1,
      'restoreBackupSnapshot must reach and hit final backupCourseTermWrite fault',
    );
    harness.clearWriteFaults();

    await harness.reopenRepository();
    await harness.session.activateAccount(account);

    _checkListEqual(
      (await harness.coursework.loadJournal())
          .map((Assignment a) => a.id)
          .toList(),
      const <String>['cx:work:1:1:init'],
      'journal rolled back',
    );
    _checkListEqual(
      (await harness.coursework.loadCourses(
        account: account,
      )).map((CourseRef c) => c.key).toList(),
      const <String>['1:1'],
      'courses rolled back',
    );
    _checkEqual(
      await harness.hasLogicalSlot(LogicalStorageSlot.unfollowedCourses),
      false,
      'unfollowedCourses rolled back to absent',
    );
    _checkEqual(
      await harness.hasLogicalSlot(LogicalStorageSlot.reminderOffsets),
      false,
      'reminderOffsets rolled back to absent',
    );
    final rolledPersonal = await harness.personal.loadPersonalWorkspace();
    _checkSetEqual(rolledPersonal.work.keys.toSet(), const <String>{
      'cx:work:1:1:init',
    }, 'personal workspace rolled back');
    _checkEqual(rolledPersonal.plans.length, 0, 'personal plans rolled back');
    _checkListEqual(
      (await harness.personal.loadNotebook()).entries
          .map((ManualEntry e) => e.id)
          .toList(),
      const <String>['todo-init'],
      'notebook rolled back',
    );
    final rolledCloud = (await harness.cloudSync.loadCloudSyncSettings(
      account,
      canCommit: _alwaysCommit,
    )).metadata;
    _check(rolledCloud != null, 'cloud sync metadata kept');
    _checkSetEqual(
      rolledCloud!.dirtyEntryIds,
      const <String>{},
      'cloud sync metadata dirtyEntryIds rolled back',
    );
    _checkListEqual(
      (await harness.personal.loadCourseNotices()).items
          .map((CourseNotice n) => n.id)
          .toList(),
      <String>[initNoticeId],
      'course notices rolled back',
    );
    _checkSetEqual(
      (await harness.personal.loadCourseChapters()).byCourse.keys.toSet(),
      const <String>{'1:1'},
      'course chapters rolled back',
    );
    _checkEqual(
      await harness.personal.loadPinnedAssignments(account),
      initialPins,
      'pins rolled back',
    );
    _checkEqual(
      await harness.personal.loadCourseworkState(account),
      initialCoursework,
      'coursework state rolled back',
    );
    _checkEqual(
      await harness.personal.loadCourseTermPreferences(account),
      initialTerms,
      'course term preferences rolled back',
    );
  });

  // CT-12a (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: three independent categories each trigger exactly one v2 ownership guard without shadowing:
  //   (1) assignments staging journal overlaps campus active ID 901 (pins :771-777);
  //   (2) manual staging journal claims pending ID 2000000912 carrying assignments payload 'a:...' with no foreign manifest overlap (pins :837-839);
  //   (3) summary staging journal claims active ID 2000000922 carrying 'd:...' payload on manualV3Channel with no foreign manifest overlap (pins :853-855).
  // Action: recoverPendingSchedules.
  // Assertions: all three contaminated journals are rejected independently with zero cancellations, pending IDs intact, all three journals preserved, and warning mentions all three causes.
  // Pinned baseline branches: local_notification_transactions.dart:771-777,837-839,853-855.
  addCase(10, (StorageContractHarness harness) async {
    final notif = harness.notifications;

    // (1) Foreign active manifest overlap (:771-777)
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 901, payload: 'a:assignment-owned'),
    );
    await notif.seedLedgerActiveIds('campus', const <int>[901]);
    await notif.seedLedgerJournal(
      'assignments',
      const NotificationScheduleJournal(
        version: 2,
        category: 'assignments',
        phase: 'staging',
        oldIds: <int>[901],
        newIds: <int>[2000000902],
      ),
    );

    // (2) Pending cross-category payload ownership mismatch (:837-839)
    notif.seedPendingNotification(
      const ContractPendingNotification(
        id: 2000000912,
        payload: 'a:assignment-owned',
      ),
    );
    await notif.seedLedgerJournal(
      'manual',
      const NotificationScheduleJournal(
        version: 2,
        category: 'manual',
        phase: 'staging',
        oldIds: <int>[911],
        newIds: <int>[2000000912],
      ),
    );

    // (3) Active notification payload vs native channel conflict (:853-855)
    notif.seedActiveNotification(
      const ContractActiveNotification(
        id: 2000000922,
        payload: 'd:daily-digest',
        channelId: NotificationSchedulePolicy.manualV3Channel,
      ),
    );
    await notif.seedLedgerJournal(
      'summary',
      const NotificationScheduleJournal(
        version: 2,
        category: 'summary',
        phase: 'staging',
        oldIds: <int>[921],
        newIds: <int>[2000000922],
      ),
    );

    await notif.recoverPendingSchedules();

    _checkListEqual(
      notif.cancelledPluginIds,
      const <int>[],
      'cross-category rejection performs zero cancellations',
    );
    _check(
      notif.pendingPluginIds.contains(901),
      'foreign-manifest notification 901 preserved',
    );
    _check(
      notif.pendingPluginIds.contains(2000000912),
      'cross-category pending notification 2000000912 preserved',
    );
    _check(
      await notif.readJournal('assignments') != null,
      'assignments foreign-manifest contaminated journal preserved',
    );
    _check(
      await notif.readJournal('manual') != null,
      'manual cross-category pending journal preserved',
    );
    _check(
      await notif.readJournal('summary') != null,
      'summary payload/channel conflict journal preserved',
    );
    final warning = notif.lastWarning ?? '';
    _check(
      warning.contains('事务包含 campus 类别'),
      'warning reports foreign active manifest overlap',
    );
    _check(
      warning.contains('实际属于 assignments 通知类别'),
      'warning reports pending cross-category payload ownership failure',
    );
    _check(
      warning.contains('payload 与原生渠道归属冲突'),
      'warning reports active payload vs native channel conflict',
    );
  });

  // CT-12b (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: pending oldId 701 (a:old) & staging newId 2000000702 (a:new); active=[701]; staging journal.
  // Action: recoverPendingSchedules.
  // Assertions: only newId 2000000702 cancelled, oldId 701 kept, active stays [701], journal removed.
  // Pinned baseline branches: local_notification_transactions.dart:723-730.
  addCase(11, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 701, payload: 'a:old'),
    );
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 2000000702, payload: 'a:new'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[701]);
    await notif.seedLedgerJournal(
      'assignments',
      const NotificationScheduleJournal(
        version: 2,
        category: 'assignments',
        phase: 'staging',
        oldIds: <int>[701],
        newIds: <int>[2000000702],
      ),
    );

    await notif.recoverPendingSchedules();

    _checkListEqual(notif.cancelledPluginIds, const <int>[
      2000000702,
    ], 'staging cancels only newIds');
    _checkSetEqual(notif.pendingPluginIds, const <int>{701}, 'oldId kept');
    _checkListEqual(await notif.readActiveIds('assignments'), const <int>[
      701,
    ], 'active manifest stays on oldId');
    _checkEqual(
      await notif.readJournal('assignments'),
      null,
      'staging journal cleared after cleanup',
    );
  });

  // CT-12c (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: pending oldId 703 & newId 2000000704; active=[703]; committed journal; failCancelIds={703}.
  // Action: recoverPendingSchedules (fails old cancel) -> clear failure -> recoverPendingSchedules (retry).
  // Assertions: first run stops BEFORE writing active (active remains [703]), keeps committed journal & newId 2000000704; retry cancels 703, writes active=[2000000704], removes journal.
  // Pinned baseline branches: local_notification_transactions.dart:732-740.
  addCase(12, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 703, payload: 'a:old'),
    );
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 2000000704, payload: 'a:new'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[703]);
    await notif.seedLedgerJournal(
      'assignments',
      const NotificationScheduleJournal(
        version: 2,
        category: 'assignments',
        phase: 'committed',
        oldIds: <int>[703],
        newIds: <int>[2000000704],
      ),
    );
    notif.configurePluginFailure(failCancelIds: const <int>{703});

    await notif.recoverPendingSchedules();

    _checkListEqual(
      await notif.readActiveIds('assignments'),
      const <int>[703],
      'old-cancel failure stops before updating active manifest',
    );
    _checkEqual(
      (await notif.readJournal('assignments'))?.phase,
      'committed',
      'committed journal retained for retry',
    );
    _checkSetEqual(notif.pendingPluginIds, const <int>{
      703,
      2000000704,
    }, 'new batch not cancelled when old cancel fails');
    _check(
      notif.lastWarning?.contains('旧通知清理失败') == true,
      'warning mentions old cancellation failure',
    );

    notif.configurePluginFailure();
    await notif.recoverPendingSchedules();

    _checkSetEqual(notif.pendingPluginIds, const <int>{
      2000000704,
    }, 'retry cancels oldId and keeps newId');
    _checkListEqual(await notif.readActiveIds('assignments'), const <int>[
      2000000704,
    ], 'retry writes active=[newId]');
    _checkEqual(
      await notif.readJournal('assignments'),
      null,
      'retry clears committed journal',
    );
  });

  // CT-12d (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: failGetActiveNotifications=true.
  //   (1) manual committed journal with oldIds=[801(pending p:m1), 802(absent/delivered)] and newIds=[2000000803(pending p:m3)].
  //   (2) assignments committed journal with oldIds=[811(pending a:old)] and newIds=[2000000812(pending a:new)].
  // Action: recoverPendingSchedules.
  // Assertions: manual cancels provable pending 801, writes active=[2000000803], shrinks retained committed journal to oldIds=[802]; assignments refuses and cancels nothing.
  // Pinned baseline branches: local_notification_transactions.dart:741-755,783-831.
  addCase(13, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 801, payload: 'p:m1'),
    );
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 2000000803, payload: 'p:m3'),
    );
    await notif.seedLedgerActiveIds('manual', const <int>[801, 802]);
    await notif.seedLedgerJournal(
      'manual',
      const NotificationScheduleJournal(
        version: 2,
        category: 'manual',
        phase: 'committed',
        oldIds: <int>[801, 802],
        newIds: <int>[2000000803],
      ),
    );

    notif.seedPendingNotification(
      const ContractPendingNotification(id: 811, payload: 'a:old'),
    );
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 2000000812, payload: 'a:new'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[811]);
    await notif.seedLedgerJournal(
      'assignments',
      const NotificationScheduleJournal(
        version: 2,
        category: 'assignments',
        phase: 'committed',
        oldIds: <int>[811],
        newIds: <int>[2000000812],
      ),
    );
    notif.configurePluginFailure(failGetActiveNotifications: true);

    await notif.recoverPendingSchedules();

    _checkListEqual(
      notif.cancelledPluginIds,
      const <int>[801],
      'only provable pending manual oldId 801 cancelled',
    );
    _checkListEqual(
      await notif.readActiveIds('manual'),
      const <int>[2000000803],
      'manual active manifest advances to newIds',
    );
    final retainedManual = await notif.readJournal('manual');
    _check(
      retainedManual != null,
      'manual journal retained for unresolved 802',
    );
    _checkEqual(retainedManual!.phase, 'committed', 'retained manual phase');
    _checkListEqual(retainedManual.oldIds, const <int>[
      802,
    ], 'retained manual oldIds shrunk to unresolved [802]');
    _checkListEqual(retainedManual.newIds, const <int>[
      2000000803,
    ], 'retained manual newIds preserved');

    _check(
      notif.pendingPluginIds.contains(811),
      'non-manual assignments oldId 811 untouched when getActiveNotifications fails',
    );
    _checkListEqual(
      await notif.readActiveIds('assignments'),
      const <int>[811],
      'assignments active manifest unchanged',
    );
    _checkListEqual(
      (await notif.readJournal('assignments'))?.oldIds ?? const <int>[],
      const <int>[811],
      'assignments committed journal preserved intact',
    );
  });

  // CT-13a (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: pending oldId 804; commit write fault = ackLostInnerReloadFailsOuterSeesCommitted.
  // Action: rescheduleAssignments([futureAssignment]).
  // Assertions: inner reload fails so outer catch runs, outer reload matches exact committed batch -> recovers forward: cancels 804, keeps newId, active=[newId], journal cleared.
  // Pinned baseline branches: local_notification_transactions.dart:458-476,1000-1003.
  addCase(14, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 804, payload: 'a:old'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[804]);
    notif.configureCommitWriteFault(
      NotificationCommitWriteFault.ackLostInnerReloadFailsOuterSeesCommitted,
    );

    final newIds = await notif.rescheduleAssignments(<Assignment>[
      _sampleFutureAssignment('cx:work:13:1:ack'),
    ]);

    _checkEqual(newIds.length, 1, 'one new notification scheduled');
    final newId = newIds.single;
    _check(
      notif.cancelledPluginIds.contains(804),
      'oldId 804 cancelled on forward recovery',
    );
    _check(
      !notif.cancelledPluginIds.contains(newId),
      'committed newId must not be cancelled',
    );
    _checkSetEqual(notif.pendingPluginIds, <int>{newId}, 'only newId remains');
    _checkListEqual(
      await notif.readActiveIds('assignments'),
      <int>[newId],
      'active manifest updated to newId',
    );
    _checkEqual(
      await notif.readJournal('assignments'),
      null,
      'committed journal removed after forward recovery',
    );
  });

  // CT-13b (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: pending oldId 805; commit write fault = ackLostOuterSeesDifferentBatch (same phase='committed', different batch IDs).
  // Action: rescheduleAssignments([futureAssignment]).
  // Assertions: outer catch rejects mismatch (does NOT treat phase=='committed' alone as match), cancels neither old nor new batch, preserves journal, sets warning.
  // Pinned baseline branches: local_notification_transactions.dart:472-481.
  addCase(15, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 805, payload: 'a:old'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[805]);
    notif.configureCommitWriteFault(
      NotificationCommitWriteFault.ackLostOuterSeesDifferentBatch,
    );

    final newIds = await notif.rescheduleAssignments(<Assignment>[
      _sampleFutureAssignment('cx:work:13:2:mismatch'),
    ]);

    _checkEqual(newIds.length, 1, 'one new notification scheduled');
    final newId = newIds.single;
    _checkListEqual(
      notif.cancelledPluginIds,
      const <int>[],
      'ambiguous different batch cancels neither old nor new batch',
    );
    _checkSetEqual(notif.pendingPluginIds, <int>{
      805,
      newId,
    }, 'both old and new batches retained');
    _check(
      await notif.readJournal('assignments') != null,
      'ambiguous journal retained',
    );
    _check(
      notif.lastWarning?.contains('无法核实') == true,
      'warning reports unverified commit state',
    );
  });

  // CT-13c (R1-A7 / R2-Q3 / Astra B4)
  // Preconditions: pending oldId 806; commit write fault = ackLostOuterSeesMissingStaging + failCancelNewlyScheduled=true so compensation fails right after staging recreation.
  // Action: rescheduleAssignments -> inspect recreated staging journal -> clear faults -> recoverPendingSchedules.
  // Assertions: missing staging is recreated BEFORE cancel (visible as durable staging journal when cancel fails), and subsequent recovery cancels newId and preserves 806.
  // Pinned baseline branches: local_notification_transactions.dart:482-504.
  addCase(16, (StorageContractHarness harness) async {
    final notif = harness.notifications;
    notif.seedPendingNotification(
      const ContractPendingNotification(id: 806, payload: 'a:old'),
    );
    await notif.seedLedgerActiveIds('assignments', const <int>[806]);
    notif.configureCommitWriteFault(
      NotificationCommitWriteFault.ackLostOuterSeesMissingStaging,
    );
    notif.configurePluginFailure(failCancelNewlyScheduled: true);

    final newIds = await notif.rescheduleAssignments(<Assignment>[
      _sampleFutureAssignment('cx:work:13:3:missing-staging'),
    ]);

    _checkEqual(newIds.length, 1, 'one new notification scheduled');
    final newId = newIds.single;
    final recreated = await notif.readJournal('assignments');
    _check(
      recreated != null,
      'missing staging journal must be recreated before cancelling newIds',
    );
    _checkEqual(recreated!.phase, 'staging', 'recreated journal phase');
    _checkListEqual(recreated.oldIds, const <int>[806], 'recreated oldIds');
    _checkListEqual(recreated.newIds, <int>[newId], 'recreated newIds');
    _checkSetEqual(
      notif.pendingPluginIds,
      <int>{806, newId},
      'both batches still pending while compensation failed',
    );

    notif.configureCommitWriteFault(NotificationCommitWriteFault.none);
    notif.configurePluginFailure();
    await notif.recoverPendingSchedules();

    _check(
      notif.cancelledPluginIds.contains(newId),
      'recovery cancels recreated staging newId',
    );
    _checkSetEqual(notif.pendingPluginIds, const <int>{
      806,
    }, 'oldId 806 preserved after staging recovery');
    _checkEqual(
      await notif.readJournal('assignments'),
      null,
      'recreated staging journal cleared after recovery',
    );
  });

  // CT-14a (R1-B4 Rule 1 / Astra B4)
  // Preconditions: pure merge input with legacy peer-review pending row + typed classroom task with same text.
  // Action: mergeAssignmentsPure(existing, [], includeCompleted: true / false).
  // Assertions: legacy peer-review row promoted to submitted (excluded from pending); typed classroom task stays pending.
  // Pinned baseline branches: local_assignment_repository.dart:2764-2766,2804-2813,3048-3050.
  addCase(17, (StorageContractHarness harness) async {
    final legacyPeerReview = Assignment(
      id: 'cx:work:14:1:peer',
      courseName: '软件工程',
      title: '互评实验',
      deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
      requirementsText: '互评作业 已互评',
      status: 'pending',
      lastSyncedAt: DateTime.utc(2026, 12, 1, 8, 0),
    );
    final typedClassroom = _classroomTask(
      id: 'cx:activity:14:1:35',
      course: '14',
      clazz: '1',
      active: '35',
      type: 35,
      status: 'pending',
      requirementsText: '互评作业 已互评',
    );

    final all = harness.mergeAssignmentsPure(
      <Assignment>[legacyPeerReview, typedClassroom],
      const <Assignment>[],
      includeCompleted: true,
    );
    _checkEqual(
      all.singleWhere((Assignment a) => a.id == legacyPeerReview.id).status,
      'submitted',
      'legacy peer-review label promoted to submitted',
    );
    _checkEqual(
      all.singleWhere((Assignment a) => a.id == typedClassroom.id).status,
      'pending',
      'typed classroom task is not falsely promoted',
    );

    final pending = harness.mergeAssignmentsPure(
      <Assignment>[legacyPeerReview, typedClassroom],
      const <Assignment>[],
      includeCompleted: false,
    );
    _checkListEqual(
      pending.map((Assignment a) => a.id).toList(),
      <String>[typedClassroom.id],
      'pending list excludes promoted peer-review row',
    );
  });

  // CT-14b (R1-B4 Rule 2 / Astra B4)
  // Preconditions: synced exam with trusted start/end times.
  // Action: mergeAndSave newer exam observation missing start/end times.
  // Assertions: historical start/end times retained for display while trusted flags become false (no alarm fabrication).
  // Pinned baseline branches: local_assignment_repository.dart:2975-2991.
  addCase(18, (StorageContractHarness harness) async {
    final start = DateTime.utc(2026, 12, 25, 1, 0);
    final end = DateTime.utc(2026, 12, 25, 3, 0);
    final first = Assignment(
      id: 'cx:exam:14:2:900',
      source: AssignmentSource.exam,
      exam: ExamInfo(
        examId: '900',
        courseId: '14',
        clazzId: '2',
        startAt: start,
        endAt: end,
        startTrusted: true,
        endTrusted: true,
        location: '工科楼A101',
      ),
      courseName: '编译原理',
      title: '期末考试',
      deadlineAt: end,
      deadlineTrusted: true,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.utc(2026, 12, 1, 8, 0),
    );
    final refreshed = Assignment(
      id: 'cx:exam:14:2:900',
      source: AssignmentSource.exam,
      exam: const ExamInfo(examId: '900', courseId: '14', clazzId: '2'),
      courseName: '编译原理',
      title: '期末考试',
      deadlineAt: null,
      deadlineTrusted: false,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.utc(2026, 12, 2, 8, 0),
    );

    await harness.coursework.mergeAndSave(<Assignment>[first]);
    await harness.coursework.mergeAndSave(<Assignment>[refreshed]);
    final stored = (await harness.coursework.loadJournal()).single;
    _checkEqual(
      stored.exam?.startAt?.toUtc(),
      start,
      'historical exam startAt retained',
    );
    _checkEqual(
      stored.exam?.endAt?.toUtc(),
      end,
      'historical exam endAt retained',
    );
    _checkEqual(
      stored.deadlineAt?.toUtc(),
      end,
      'historical exam deadlineAt retained',
    );
    _checkEqual(
      stored.deadlineTrusted,
      false,
      'retained historical exam time stays untrusted for alarms',
    );
  });

  // CT-14c (R1-B4 Rule 3 / Astra B4)
  // Preconditions: (1) restoreBackupSnapshot seeds two typed classroom aliases sharing one courseTaskKey; (2) restoreBackupSnapshot seeds one opaque typed classroom task.
  // Action: (1) mergeAndSave submitted canonical task; (2) mergeAndSave generic untyped activity with same courseTaskKey, then typed task carrying wrong work URL.
  // Assertions: (1) both aliases retained, old alias downgraded to unknown, canonical submitted, identityConflictCount==1 and identityConflictSources=={'classroomActivity:35'}; (2) generic observation ignored and work URL rejected while keeping prior activity URL.
  // Pinned baseline branches: local_assignment_repository.dart:2874-2893,2913-2920,2999-3007.
  addCase(19, (StorageContractHarness harness) async {
    const account = 'alice-ct14c';
    final t1 = DateTime.utc(2026, 12, 1, 8, 0);
    final t2 = DateTime.utc(2026, 12, 2, 8, 0);
    final t3 = DateTime.utc(2026, 12, 3, 8, 0);
    await harness.session.activateAccount(account);

    final oldAlias = _classroomTask(
      id: 'cx:activity:old-alias',
      course: '14',
      clazz: '3',
      active: '101',
      observedAt: t1,
    );
    final canonical = _classroomTask(
      id: 'cx:activity:14:3:101',
      course: '14',
      clazz: '3',
      active: '101',
      observedAt: t1,
    );
    final opaqueSingle = _classroomTask(
      id: 'cx:activity:opaque-single',
      course: '14',
      clazz: '3',
      active: '202',
      status: 'submitted',
      observedAt: t1,
    );
    final seedBackup = BackupSnapshot.create(
      owner: BackupSnapshot.ownerFor(account),
      createdAt: t1,
      records: <Assignment>[oldAlias, canonical, opaqueSingle],
      courseTaskKeys: <String, String>{
        oldAlias.id: 'cx:activity:14:3:101',
        canonical.id: 'cx:activity:14:3:101',
        opaqueSingle.id: 'cx:activity:14:3:202',
      },
      hidden: const <String>{},
      courses: const <CourseRef>[],
      unfollowed: const <String>{},
      reminderOffsets: const <int>[60],
      autoSyncIntervalMinutes: 30,
    );
    await harness.session.restoreBackupSnapshot(seedBackup, account);

    // 1) Multi-alias conflict
    await harness.coursework.mergeAndSave(<Assignment>[
      _classroomTask(
        id: 'cx:activity:14:3:101',
        course: '14',
        clazz: '3',
        active: '101',
        status: 'submitted',
        observedAt: t2,
      ),
    ]);
    final afterConflict = await harness.coursework.loadJournal();
    _checkEqual(
      afterConflict.singleWhere((Assignment a) => a.id == oldAlias.id).status,
      'unknown',
      'conflicting old alias downgraded to unknown instead of deleted',
    );
    _checkEqual(
      afterConflict.singleWhere((Assignment a) => a.id == canonical.id).status,
      'submitted',
      'canonical alias updated to submitted',
    );
    _checkEqual(
      harness.coursework.identityConflictCount,
      1,
      'identityConflictCount incremented',
    );
    _checkSetEqual(
      harness.coursework.identityConflictSources,
      const <String>{'classroomActivity:35'},
      'identityConflictSources records classroomActivity:35',
    );

    // 2) Generic untyped activity cannot overwrite typed task; work URL cannot pollute activity URL
    // First make opaqueSingle a genuine typed sync with its verified activity URL.
    await harness.coursework.mergeAndSave(<Assignment>[
      _classroomTask(
        id: 'cx:activity:14:3:202',
        course: '14',
        clazz: '3',
        active: '202',
        status: 'submitted',
        observedAt: t2,
      ),
    ]);
    final genericIncoming = Assignment(
      id: 'cx:activity:14:3:202',
      source: AssignmentSource.classroomActivity,
      activityType: null,
      courseName: '操作系统',
      title: '泛化活动覆盖尝试',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: t3,
      submitUrl:
          'https://mobilelearn.chaoxing.com/page/renwu/task'
          '?courseId=14&classId=3&activeId=202',
    );
    await harness.coursework.mergeAndSave(<Assignment>[genericIncoming]);
    final afterGeneric = (await harness.coursework.loadJournal()).singleWhere(
      (Assignment a) => a.id == opaqueSingle.id,
    );
    _checkEqual(
      afterGeneric.status,
      'submitted',
      'generic untyped observation must not overwrite typed classroom task',
    );

    final pollutedUrlIncoming = _classroomTask(
      id: 'cx:activity:14:3:202',
      course: '14',
      clazz: '3',
      active: '202',
      status: 'pending',
      observedAt: t3,
      submitUrl:
          'https://mooc1.chaoxing.com/mooc-ans/work/doHomeWorkNew'
          '?courseId=14&classId=3&workId=999',
    ).copyWith(persistedCourseTaskKey: 'cx:activity:14:3:202');
    await harness.coursework.mergeAndSave(<Assignment>[pollutedUrlIncoming]);
    final afterPolluted = (await harness.coursework.loadJournal()).singleWhere(
      (Assignment a) => a.id == opaqueSingle.id,
    );
    _checkEqual(
      afterPolluted.submitUrl,
      opaqueSingle.submitUrl,
      'work URL must not pollute retained classroom activity URL',
    );
  });

  // CT-14d (R1-B4 Rule 4 / Astra B4)
  // Preconditions: (1) genuine sync with trusted deadline & start evidence; (2) genuine submitted sync with trusted deadline; (3) backup-restored epoch-0 observation with start evidence.
  // Action: mergeAndSave newer observations with deadlineReadFailed / completed-without-deadline / genuine sync omitting start evidence.
  // Assertions: (1) & (2) preserve prior trusted deadline & genuine start evidence; (3) epoch-0 backup does NOT carry forward publishedAt/availableFromAt.
  // Pinned baseline branches: local_assignment_repository.dart:2936-2963.
  addCase(20, (StorageContractHarness harness) async {
    const account = 'alice-ct14d';
    final t1 = DateTime.utc(2026, 12, 1, 8, 0);
    final t2 = DateTime.utc(2026, 12, 2, 8, 0);
    final published = DateTime.utc(2026, 11, 20, 4, 0);
    final available = DateTime.utc(2026, 11, 21, 0, 0);
    final deadline = DateTime.utc(2026, 12, 25, 10, 0);
    await harness.session.activateAccount(account);

    final genuinePending = Assignment(
      id: 'cx:work:14:4:fail-dl',
      courseName: '离散数学',
      title: '证明题',
      deadlineAt: deadline,
      deadlineTrusted: true,
      deadlineRawText: '2026-12-25 18:00',
      publishedAt: published,
      availableFromAt: available,
      availableFromText: '2026-11-21 08:00',
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: t1,
    );
    final genuineSubmitted = Assignment(
      id: 'cx:work:14:4:done-dl',
      courseName: '离散数学',
      title: '已提交作业',
      deadlineAt: deadline,
      deadlineTrusted: true,
      deadlineRawText: '2026-12-25 18:00',
      requirementsText: '',
      status: 'submitted',
      lastSyncedAt: t1,
    );
    await harness.coursework.mergeAndSave(<Assignment>[
      genuinePending,
      genuineSubmitted,
    ]);

    final backupEpoch0 = BackupSnapshot.create(
      owner: BackupSnapshot.ownerFor(account),
      createdAt: t1,
      records: <Assignment>[
        Assignment(
          id: 'cx:work:14:4:backup-epoch0',
          courseName: '离散数学',
          title: '备份记录',
          deadlineAt: deadline,
          publishedAt: published,
          availableFromAt: available,
          availableFromText: '2026-11-21 08:00',
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: t1,
        ),
      ],
      hidden: const <String>{},
      courses: const <CourseRef>[],
      unfollowed: const <String>{},
      reminderOffsets: const <int>[60],
      autoSyncIntervalMinutes: 30,
    );
    await harness.session.restoreBackupSnapshot(backupEpoch0, account);

    await harness.coursework.mergeAndSave(<Assignment>[
      genuinePending.copyWith(
        deadlineReadFailed: true,
        deadlineTrusted: false,
        clearDeadlineAt: true,
        clearDeadlineRawText: true,
        clearPublishedAt: true,
        clearAvailableFromAt: true,
        clearAvailableFromText: true,
        lastSyncedAt: t2,
      ),
      genuineSubmitted.copyWith(
        deadlineTrusted: false,
        clearDeadlineAt: true,
        clearDeadlineRawText: true,
        lastSyncedAt: t2,
      ),
      Assignment(
        id: 'cx:work:14:4:backup-epoch0',
        courseName: '离散数学',
        title: '备份记录',
        deadlineAt: deadline,
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: t2,
      ),
    ]);

    final journal = await harness.coursework.loadJournal();
    final keptPending = journal.singleWhere(
      (Assignment a) => a.id == genuinePending.id,
    );
    _checkEqual(
      keptPending.deadlineAt?.toUtc(),
      deadline,
      'failed deadline read keeps prior deadlineAt',
    );
    _checkEqual(
      keptPending.publishedAt?.toUtc(),
      published,
      'genuine sync preserves publishedAt',
    );
    _checkEqual(
      keptPending.availableFromAt?.toUtc(),
      available,
      'genuine sync preserves availableFromAt',
    );

    final keptSubmitted = journal.singleWhere(
      (Assignment a) => a.id == genuineSubmitted.id,
    );
    _checkEqual(
      keptSubmitted.deadlineAt?.toUtc(),
      deadline,
      'completed missing deadline keeps prior trusted deadlineAt',
    );
    _checkEqual(
      keptSubmitted.deadlineTrusted,
      true,
      'completed missing deadline keeps deadlineTrusted',
    );

    final fromBackup = journal.singleWhere(
      (Assignment a) => a.id == 'cx:work:14:4:backup-epoch0',
    );
    _checkEqual(
      fromBackup.publishedAt,
      null,
      'epoch-0 backup observation must not carry forward publishedAt',
    );
    _checkEqual(
      fromBackup.availableFromAt,
      null,
      'epoch-0 backup observation must not carry forward availableFromAt',
    );
  });

  // CT-14e (R1-B4 Rule 5 / Astra B4)
  // Preconditions:
  //   (1) Pure merge input with legacy work alias 'legacy:work:42' carrying a Chaoxing work URL and hiddenCompletedIds={'legacy:work:42'}.
  //   (2) Persisted untyped classroom activity alias 'cx:activity:legacy-opaque-42' with courseTaskKey 'cx:activity:10:20:42' seeded in hidden via restoreBackupSnapshot.
  // Action: mergeAssignmentsPure and mergeAndSave with canonical incoming IDs.
  // Assertions: both aliases collapse into canonical IDs and migrate hidden flags to canonical IDs (verified via both pure output and persisted loadHiddenAssignments).
  // Pinned baseline branches: local_assignment_repository.dart:3023-3029 (line 3028 hidden migration).
  addCase(21, (StorageContractHarness harness) async {
    const account = 'alice-ct14e';
    const oldWorkAliasId = 'legacy:work:42';
    const canonicalWorkId = 'cx:work:10:20:42';
    const workUrl =
        'https://mooc1.chaoxing.com/mooc-ans/work/doHomeWorkNew'
        '?courseId=10&classId=20&workId=42';
    final t1 = DateTime.utc(2026, 12, 1, 8, 0);
    final t2 = DateTime.utc(2026, 12, 2, 8, 0);

    // 1) Pure merge: legacy work URL alias migrates hidden flag to canonical ID
    final legacyWork = Assignment(
      id: oldWorkAliasId,
      courseName: '数据库系统',
      title: 'SQL实验',
      deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
      requirementsText: '',
      status: 'pending',
      submitUrl: workUrl,
      lastSyncedAt: t1,
    );
    final canonicalWork = Assignment(
      id: canonicalWorkId,
      courseName: '数据库系统',
      title: 'SQL实验',
      deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
      requirementsText: '',
      status: 'pending',
      submitUrl: workUrl,
      lastSyncedAt: t2,
    );
    final unhiddenPure = harness.mergeAssignmentsPure(
      <Assignment>[legacyWork],
      <Assignment>[canonicalWork],
      includeCompleted: true,
    );
    _checkListEqual(
      unhiddenPure.map((Assignment a) => a.id).toList(),
      const <String>[canonicalWorkId],
      'control merge collapses legacy work alias into canonical ID',
    );
    final hiddenPure = harness.mergeAssignmentsPure(
      <Assignment>[legacyWork],
      <Assignment>[canonicalWork],
      hiddenCompletedIds: const <String>{oldWorkAliasId},
      includeCompleted: true,
    );
    _check(
      hiddenPure.isEmpty,
      'hidden flag migrated from legacy work alias so canonical row stays hidden',
    );

    // 2) Persisted merge: untyped classroom activity alias migrates hidden flag to canonical ID
    const oldActivityAliasId = 'cx:activity:legacy-opaque-42';
    const canonicalActivityId = 'cx:activity:10:20:42';
    await harness.session.activateAccount(account);
    final legacyActivity = Assignment(
      id: oldActivityAliasId,
      source: AssignmentSource.classroomActivity,
      persistedCourseTaskKey: canonicalActivityId,
      courseName: '数据库系统',
      title: '课堂测验',
      deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: t1,
    );
    final backup = BackupSnapshot.create(
      owner: BackupSnapshot.ownerFor(account),
      createdAt: t1,
      records: <Assignment>[legacyActivity],
      courseTaskKeys: const <String, String>{
        oldActivityAliasId: canonicalActivityId,
      },
      hidden: const <String>{oldActivityAliasId},
      courses: const <CourseRef>[],
      unfollowed: const <String>{},
      reminderOffsets: const <int>[60],
      autoSyncIntervalMinutes: 30,
    );
    await harness.session.restoreBackupSnapshot(backup, account);
    _checkListEqual(
      (await harness.coursework.loadHiddenAssignments())
          .map((Assignment a) => a.id)
          .toList(),
      const <String>[oldActivityAliasId],
      'precondition preserves old activity alias in hidden set before merge',
    );

    await harness.coursework.mergeAndSave(<Assignment>[
      Assignment(
        id: canonicalActivityId,
        source: AssignmentSource.classroomActivity,
        courseName: '数据库系统',
        title: '课堂测验',
        deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
        requirementsText: '',
        status: 'pending',
        submitUrl:
            'https://mobilelearn.chaoxing.com/page/renwu/task'
            '?courseId=10&classId=20&activeId=42',
        lastSyncedAt: t2,
      ),
    ]);

    _check(
      (await harness.coursework.loadJournal()).isEmpty,
      'merged canonical activity remains hidden from active journal',
    );
    _checkListEqual(
      (await harness.coursework.loadHiddenAssignments())
          .map((Assignment a) => a.id)
          .toList(),
      const <String>[canonicalActivityId],
      'persisted hidden flag migrated from legacy alias to canonical activity ID',
    );
  });

  // CT-14f (R1-B4 Rule 6 / Astra B4)
  // Preconditions: synced completed assignment with completedAt.
  // Action: mergeAndSave newer ambiguous 'pending' response, then mergeAndSave explicit 'returned' response.
  // Assertions: ambiguous 'pending' preserves 'completed' and completedAt; explicit 'returned' reopens to 'returned'.
  // Pinned baseline branches: local_assignment_repository.dart:3039-3046.
  addCase(22, (StorageContractHarness harness) async {
    final completedAt = DateTime.utc(2026, 12, 1, 9, 0);
    final completed = Assignment(
      id: 'cx:work:14:6:completed',
      courseName: '数据结构',
      title: '二叉树实验',
      deadlineAt: DateTime.utc(2026, 12, 20, 10, 0),
      requirementsText: '',
      status: 'completed',
      completedAt: completedAt,
      lastSyncedAt: DateTime.utc(2026, 12, 1, 10, 0),
    );
    await harness.coursework.mergeAndSave(<Assignment>[completed]);

    await harness.coursework.mergeAndSave(<Assignment>[
      completed.copyWith(
        status: 'pending',
        clearCompletedAt: true,
        lastSyncedAt: DateTime.utc(2026, 12, 2, 10, 0),
      ),
    ]);
    final afterAmbiguous = (await harness.coursework.loadJournal()).single;
    _checkEqual(
      afterAmbiguous.status,
      'completed',
      'ambiguous pending response must not undo completed status',
    );
    _checkEqual(
      afterAmbiguous.completedAt?.toUtc(),
      completedAt,
      'completedAt preserved on ambiguous response',
    );

    await harness.coursework.mergeAndSave(<Assignment>[
      completed.copyWith(
        status: 'returned',
        clearCompletedAt: true,
        lastSyncedAt: DateTime.utc(2026, 12, 3, 10, 0),
      ),
    ]);
    final afterReturned = (await harness.coursework.loadJournal()).single;
    _checkEqual(
      afterReturned.status,
      'returned',
      'explicit returned status reopens completed assignment',
    );
  });

  return List<String>.unmodifiable(registered);
}
