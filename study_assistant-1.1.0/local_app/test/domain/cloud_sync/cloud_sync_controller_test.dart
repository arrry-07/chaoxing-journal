import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/domain/cloud_sync/cloud_sync_controller.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';

import '../../support/test_assembler.dart';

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

class _ControllableCloudTransport implements CloudSyncTransport {
  _ControllableCloudTransport({this.configured = true});

  final bool configured;
  Completer<void>? pullStarted;
  Completer<void>? pullReleaseGate;
  final List<CloudSyncRemoteItem> remoteItemsToReturn = <CloudSyncRemoteItem>[];
  int pullCalls = 0;
  int pushCalls = 0;
  int nextSeq = 1;

  @override
  bool get isConfigured => configured;

  @override
  Future<CloudSyncPullPage> pull({
    required CloudSyncKeyMaterial keys,
    required int sinceSeq,
    required int limit,
  }) async {
    pullCalls++;
    if (pullStarted != null && !pullStarted!.isCompleted) {
      pullStarted!.complete();
    }
    if (pullReleaseGate != null) {
      await pullReleaseGate!.future;
    }
    final items = <CloudSyncRemoteItem>[
      for (final item in remoteItemsToReturn)
        if (item.seq > sinceSeq) item,
    ];
    final maxSeq = items.isEmpty ? sinceSeq : items.last.seq;
    return CloudSyncPullPage(
      items: items,
      nextSinceSeq: maxSeq,
      hasMore: false,
    );
  }

  @override
  Future<CloudSyncPushResult> push({
    required CloudSyncKeyMaterial keys,
    required List<CloudSyncPushOperation> operations,
  }) async {
    pushCalls++;
    final applied = <CloudSyncPushAck>[];
    for (final op in operations) {
      final seq = nextSeq++;
      final ver = op.expectedVersion + 1;
      applied.add(
        CloudSyncPushAck(entryId: op.entryId, version: ver, seq: seq),
      );
      remoteItemsToReturn.removeWhere((r) => r.entryId == op.entryId);
      remoteItemsToReturn.add(
        CloudSyncRemoteItem(
          entryId: op.entryId,
          version: ver,
          seq: seq,
          deleted: op.deleted,
          envelope: op.envelope,
        ),
      );
    }
    return CloudSyncPushResult(
      applied: applied,
      conflicts: const <CloudSyncPushConflict>[],
    );
  }
}

({
  SerialOperationQueue queue,
  SessionController session,
  CloudSyncController cloud,
  LocalAssignmentRepository repo,
  FakeSecureSessionStore sessionStore,
  _ControllableCloudTransport manualTransport,
  _ControllableCloudTransport settingsTransport,
  StudyNotebook Function() readNotebook,
})
_assembleStandaloneCloud({
  FakeSecureSessionStore? existingSessionStore,
  LocalAssignmentRepository? existingRepo,
  _ControllableCloudTransport? manualTransport,
  _ControllableCloudTransport? settingsTransport,
}) {
  DateTime clock() => DateTime.utc(2026, 12, 8, 10, 0);
  final sessionStore =
      existingSessionStore ??
      FakeSecureSessionStore(account: 'student-a', password: 'pw');
  final queue = SerialOperationQueue();
  final repo = existingRepo ?? LocalAssignmentRepository(clock: clock);
  final resolvedManual =
      manualTransport ?? _ControllableCloudTransport(configured: true);
  final resolvedSettings =
      settingsTransport ?? _ControllableCloudTransport(configured: false);
  var currentNotebook = StudyNotebook();
  final session = JournalTestHarness.createSessionController(
    sessionStore: sessionStore,
    accountSessionRepository: repo,
    chaoxingClient: _StubChaoxingClient(clock: clock),
    clock: clock,
    operationQueue: queue,
  );
  final cloud = JournalTestHarness.createCloudSyncController(
    session: session,
    cloudSyncRepository: repo,
    personalStateRepository: repo,
    accountSessionRepository: repo,
    sessionStore: sessionStore,
    cloudSyncTransport: resolvedManual,
    cloudSettingsTransport: resolvedSettings,
    clock: clock,
    operationQueue: queue,
    hooks: CloudSyncCollaborationHooks(
      readNotebook: () => currentNotebook,
      applyCommittedNotebook: (next) {
        currentNotebook = next;
      },
      applyPublishedCloudState:
          ({
            required pins,
            required courses,
            required coursework,
            required notebook,
          }) {
            currentNotebook = notebook;
          },
    ),
  );
  session.bindHooks(
    SessionCollaborationHooks(
      restoreAccountData: ({afterBackupImport = false}) async {
        currentNotebook = await repo.loadNotebook();
        cloud.resetAccountMemoryState();
        await cloud.restoreCloudSyncStage();
        return true;
      },
      resetAccountMemoryState: cloud.resetAccountMemoryState,
      deferRestoreToPendingCloudPublication:
          cloud.deferRestoreToPendingCloudPublication,
      hasPendingCloudPublication: () => cloud.hasPendingCloudPublication,
      republishCloudStateIfPending: cloud.republishCloudStateIfPending,
      onLogoutImmediateReset: cloud.handleLogoutImmediateReset,
      onCloudCheckpointRecoveryCleared:
          cloud.handleCloudCheckpointRecoveryCleared,
    ),
  );
  return (
    queue: queue,
    session: session,
    cloud: cloud,
    repo: repo,
    sessionStore: sessionStore,
    manualTransport: resolvedManual,
    settingsTransport: resolvedSettings,
    readNotebook: () => currentNotebook,
  );
}

void main() {
  group('CloudSyncController write-gate & pause/disable invariants (C3.4)', () {
    test(
      'disableCloudSync increments cloudRevision, commits disabled state using the new revision while pauseRequested is true, and stays paused/disabled across restart (both pause and forgetKey)',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneCloud();
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        // 1. Enable cloud sync with a new recovery key.
        final enabled = await h.cloud.enableCloudSyncWithNewKey();
        expect(enabled.status, CloudSyncStatus.synced);
        expect(h.cloud.state.enabled, isTrue);
        expect(h.cloud.state.hasRecoveryCode, isTrue);
        final revBeforePause = h.cloud.cloudRevision;
        final exportedCode = await h.cloud.exportCloudSyncRecoveryCode();
        expect(exportedCode, isNotNull);

        // 2. Pause cloud sync (forgetKey: false): bumps revision, persists enabled == false, keeps key.
        final pauseFuture = h.cloud.disableCloudSync(forgetKey: false);
        // Immediately after synchronous entry: revision incremented & pauseRequested == true -> UI sees enabled == false.
        expect(h.cloud.cloudRevision, revBeforePause + 1);
        expect(h.cloud.isPauseRequested, isTrue);
        expect(h.cloud.state.enabled, isFalse);

        final pauseResult = await pauseFuture;
        expect(pauseResult.status, CloudSyncStatus.disabled);
        expect(h.cloud.isPauseRequested, isFalse);
        expect(h.cloud.state.enabled, isFalse);
        expect(h.cloud.state.hasRecoveryCode, isTrue);

        // 3. Restart on a fresh controller sharing the same backing storage & secure store: remains paused!
        h.cloud.dispose();
        h.session.dispose();
        h.queue.dispose();

        final restarted = _assembleStandaloneCloud(
          existingSessionStore: h.sessionStore,
        );
        await restarted.session.restoreSession();
        expect(
          restarted.cloud.state.enabled,
          isFalse,
          reason:
              'Paused cloud sync must persist enabled=false to disk with the new revision and survive restart',
        );
        expect(restarted.cloud.state.hasRecoveryCode, isTrue);

        // Resume then test forgetKey: true clears metadata & keys across a second restart.
        final resumed = await restarted.cloud.resumeCloudSync();
        expect(resumed.status, CloudSyncStatus.synced);
        expect(restarted.cloud.state.enabled, isTrue);

        final resetResult = await restarted.cloud.disableCloudSync(
          forgetKey: true,
        );
        expect(resetResult.status, CloudSyncStatus.disabled);
        expect(restarted.cloud.state.enabled, isFalse);
        expect(restarted.cloud.state.hasRecoveryCode, isFalse);

        restarted.cloud.dispose();
        restarted.session.dispose();
        restarted.queue.dispose();

        final restartedAfterForget = _assembleStandaloneCloud(
          existingSessionStore: h.sessionStore,
        );
        addTearDown(() {
          restartedAfterForget.cloud.dispose();
          restartedAfterForget.session.dispose();
          restartedAfterForget.queue.dispose();
        });
        await restartedAfterForget.session.restoreSession();
        expect(restartedAfterForget.cloud.state.enabled, isFalse);
        expect(restartedAfterForget.cloud.state.hasRecoveryCode, isFalse);
      },
    );

    test(
      'rejects late cloud pull response from pre-pause revision without overwriting paused state or local notebook',
      () async {
        TestStorageSeeder.empty();
        final transport = _ControllableCloudTransport(configured: true);
        final h = _assembleStandaloneCloud(manualTransport: transport);
        addTearDown(() {
          h.cloud.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        expect(
          (await h.cloud.enableCloudSyncWithNewKey()).status,
          CloudSyncStatus.synced,
        );
        final keyCode = await h.cloud.exportCloudSyncRecoveryCode();
        final derived = await CloudSyncKeyMaterial.derive(
          masterKey: CloudSyncRecoveryCode.parse(keyCode!).masterKeyBytes,
          accountHash: h.session.accountHash!,
        );

        // Inject a remote item on the transport and stall the pull in-flight.
        final remoteEntry = ManualEntry(
          id: 'm-remote-late-1',
          title: '迟到云端待办',
          kind: 'todo',
          updatedAt: DateTime.utc(2026, 12, 8, 9, 30),
        );
        final envelope = await const CloudSyncCrypto().encryptManualPayload(
          keys: derived,
          entryId: remoteEntry.id,
          deleted: false,
          payload: <String, Object?>{
            ...remoteEntry.toJson(portable: true),
            'version': 1,
          },
        );
        transport.remoteItemsToReturn.add(
          CloudSyncRemoteItem(
            entryId: remoteEntry.id,
            version: 1,
            seq: 99,
            deleted: false,
            envelope: envelope,
          ),
        );
        transport.pullStarted = Completer<void>();
        transport.pullReleaseGate = Completer<void>();

        // Start sync flight with old revision (rev N).
        final oldSyncFlight = h.cloud.syncManualEntriesNow();
        await transport.pullStarted!.future;

        // While old pull is awaiting network, user pauses cloud sync (rev N + 1).
        final disableFlight = h.cloud.disableCloudSync(forgetKey: false);

        // Now release the late pull response for rev N!
        transport.pullReleaseGate!.complete();

        final oldResult = await oldSyncFlight;
        expect(
          oldResult.status,
          CloudSyncStatus.sessionChanged,
          reason:
              'In-flight cloud sync carrying pre-pause revision must be rejected by _ownsCloudSession / _cloudWriteGate',
        );

        final disableResult = await disableFlight;
        expect(disableResult.status, CloudSyncStatus.disabled);
        expect(h.cloud.state.enabled, isFalse);

        // Verify neither memory nor disk accepted the late remote entry, and disk metadata remains disabled.
        expect(h.readNotebook().entries, isEmpty);
        final diskNotebook = await h.repo.loadNotebook();
        expect(diskNotebook.entries, isEmpty);
        final diskSettings = await h.repo.loadCloudSyncSettings(
          'student-a',
          canCommit: () async => true,
        );
        expect(diskSettings.metadata?.enabled, isFalse);
      },
    );

    test(
      'deep-freezes CloudSyncViewSnapshot dirtyEntryIds, isolates caller set mutations, verifies non-const structural equality, and clears state on logout',
      () async {
        TestStorageSeeder.empty();
        final transport = _ControllableCloudTransport(configured: false);
        final h = _assembleStandaloneCloud(manualTransport: transport);
        addTearDown(() {
          h.cloud.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-a');
        await h.session.restoreSession();

        // Trigger a non-synced status error and verify logout clears it.
        final unconfigured = await h.cloud.enableCloudSyncWithNewKey();
        expect(unconfigured.status, CloudSyncStatus.notConfigured);
        expect(
          h.cloud.error,
          const CloudSyncStatusFailureError(CloudSyncStatus.notConfigured),
        );

        await h.session.logout();
        expect(h.cloud.error, isNull);
        expect(h.cloud.state.error, isNull);

        // Caller mutating its own input Set does not affect constructed CloudSyncViewSnapshot; mutating snapshot throws UnsupportedError.
        final callerDirty = <String>{'m-1', 'm-2'};
        final snapA = CloudSyncViewSnapshot(
          isConfigured: true,
          enabled: true,
          hasRecoveryCode: true,
          dirtyEntryIds: callerDirty,
          lastResult: CloudSyncResult(
            CloudSyncStatus.synced,
            pendingCount: int.parse('2'),
          ),
          cloudRevision: int.parse('3'),
        );
        callerDirty.clear();
        callerDirty.add('m-tampered');
        expect(snapA.dirtyEntryIds, <String>{'m-1', 'm-2'});
        expect(snapA.pendingCount, 2);
        expect(
          () => snapA.dirtyEntryIds.add('m-illegal'),
          throwsUnsupportedError,
        );

        // Non-const distinct instances with reversed Set insertion order match structurally.
        final snapB = CloudSyncViewSnapshot(
          isConfigured: true,
          enabled: true,
          hasRecoveryCode: true,
          dirtyEntryIds: <String>{'m-2', 'm-1'},
          lastResult: CloudSyncResult(
            CloudSyncStatus.synced,
            pendingCount: int.parse('2'),
          ),
          cloudRevision: int.parse('3'),
        );
        final snapDiff = CloudSyncViewSnapshot(
          isConfigured: true,
          enabled: false,
          hasRecoveryCode: true,
          dirtyEntryIds: <String>{'m-2', 'm-1'},
          cloudRevision: 3,
        );
        expect(identical(snapA, snapB), isFalse);
        expect(snapA, equals(snapB));
        expect(snapA.hashCode, equals(snapB.hashCode));
        expect(snapA, isNot(equals(snapDiff)));
      },
    );
  });
}
