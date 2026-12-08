import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';

import '../support/test_assembler.dart';

String _noticeId(String hexChar) => 'cx:notice:${hexChar * 64}';

Assignment _homework({
  required String id,
  required String title,
  required DateTime deadlineAt,
  String courseName = '高等数学',
}) => Assignment(
  id: id,
  courseName: courseName,
  title: title,
  deadlineAt: deadlineAt,
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: DateTime.utc(2026, 12, 8, 8, 0),
);

class _ControllableSyncClient extends ChaoxingLocalClient {
  _ControllableSyncClient({super.clock, this.fetchedCourses});

  final List<ChaoxingCourseRef>? fetchedCourses;
  Completer<void>? fetchStarted;
  Completer<void>? fetchReleaseGate;
  List<Assignment> assignmentsToReturn = const <Assignment>[];
  List<CourseNotice> noticesToReturn = const <CourseNotice>[];
  List<CourseNotice> _lastFetchedNotices = const <CourseNotice>[];
  int cancelActiveRequestsCalls = 0;

  @override
  List<CourseNotice> get lastFetchedNotices => _lastFetchedNotices;

  @override
  bool get needsSessionInitialization => false;

  @override
  void cancelActiveRequests({bool reportCancelled = true}) {
    cancelActiveRequestsCalls++;
    super.cancelActiveRequests(reportCancelled: reportCancelled);
  }

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    courses =
        fetchedCourses ??
        <ChaoxingCourseRef>[
          ChaoxingCourseRef(
            courseId: '101',
            clazzId: '202',
            courseName: '高等数学',
          ),
        ];
    hasCourseResponse = true;
    return ChaoxingLoginResult(success: true, displayName: '用户$account');
  }

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    if (fetchStarted != null && !fetchStarted!.isCompleted) {
      fetchStarted!.complete();
    }
    if (fetchReleaseGate != null) {
      await fetchReleaseGate!.future;
    }
    courses =
        fetchedCourses ??
        <ChaoxingCourseRef>[
          ChaoxingCourseRef(
            courseId: '101',
            clazzId: '202',
            courseName: '高等数学',
          ),
        ];
    hasCourseResponse = true;
    reusedCourseDirectory = false;
    syncReadWasRestricted = false;
    _lastFetchedNotices = collectCourseNotices
        ? List<CourseNotice>.of(noticesToReturn)
        : const <CourseNotice>[];
    sourceResults = <SyncSourceResult>[
      const SyncSourceResult(
        source: 'courseWork',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
      const SyncSourceResult(
        source: 'exam',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
      if (collectCourseNotices)
        const SyncSourceResult(
          source: 'courseNotice',
          phase: SyncSourcePhase.success,
          succeededCourses: 1,
        ),
    ];
    issues = const <SyncIssue>[];
    lastSyncWarning = null;
    return assignmentsToReturn;
  }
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

class _GatedAndCountingRepository extends LocalAssignmentRepository {
  _GatedAndCountingRepository({super.clock, super.backgroundReminderGateway});

  Completer<void>? filterWriteEntered;
  Completer<void>? filterWriteReleaseGate;
  int diskMutationCount = 0;

  @override
  Future<void> saveHomeFilters(HomeFilters filters, String account) async {
    if (filterWriteReleaseGate != null &&
        !filterWriteReleaseGate!.isCompleted) {
      if (filterWriteEntered != null && !filterWriteEntered!.isCompleted) {
        filterWriteEntered!.complete();
      }
      await filterWriteReleaseGate!.future;
    }
    diskMutationCount++;
    return super.saveHomeFilters(filters, account);
  }

  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) {
    diskMutationCount++;
    return super.mergeAndSave(
      incoming,
      completeSync: completeSync,
      canCommit: canCommit,
    );
  }

  @override
  Future<(StudyNotebook, CloudSyncSettings)> saveTrackedNotebook(
    String account,
    StudyNotebook Function(StudyNotebook) update, {
    required DateTime now,
    required Future<bool> Function() canCommit,
  }) {
    diskMutationCount++;
    return super.saveTrackedNotebook(
      account,
      update,
      now: now,
      canCommit: canCommit,
    );
  }

  @override
  Future<void> saveCourseNotices(CourseNoticeCollection value, String account) {
    diskMutationCount++;
    return super.saveCourseNotices(value, account);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestStorageSeeder.empty();
    TestStorageSeeder.seedSecureStorage();
  });

  group('Integrated domain write guards (C3 mandatory 4-pack)', () {
    test('1. Same-account cancelSynchronization (Ruling P3-2) rejects late '
        'coursework/notice persistence while committing cancelled SyncReport '
        'under active epoch and rejecting even report after logout', () async {
      final now = DateTime.utc(2026, 12, 8, 9, 0);
      DateTime clock() => now;
      final client = _ControllableSyncClient(clock: clock)
        ..assignmentsToReturn = <Assignment>[
          _homework(
            id: 'cx:work:101:202:901',
            title: '取消后迟到的作业回包',
            deadlineAt: DateTime.utc(2026, 12, 18, 12),
          ),
        ]
        ..noticesToReturn = <CourseNotice>[
          CourseNotice(
            id: _noticeId('a'),
            courseId: '101',
            clazzId: '202',
            courseName: '高等数学',
            title: '取消后迟到的通知',
            summary: '不应落盘',
            publishedAt: now,
            lastSyncedAt: now,
          ),
        ];
      final repo = _GatedAndCountingRepository(clock: clock);
      final syncMeta = SharedPrefsSyncMetadataRepository(repository: repo);
      final harness = JournalTestHarness(
        sessionStore: FakeSecureSessionStore(
          account: 'student-a',
          password: 'pw',
        ),
        seedAutoSyncDisabled: true,
      );
      final store = harness.buildControllers(
        repository: repo,
        syncMetadata: syncMeta,
        chaoxingClient: client,
        clock: clock,
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      expect(store.session.isAuthenticated, isTrue);
      expect(store.session.account, 'student-a');

      client.fetchStarted = Completer<void>();
      client.fetchReleaseGate = Completer<void>();

      final syncFlight = store.sync.syncAssignments();
      await client.fetchStarted!.future;
      expect(store.sync.syncReport.phase, SyncPhase.running);

      // Cancel on the SAME account while fetchAssignmentsWithOptions is in-flight.
      store.sync.cancelSynchronization();
      expect(client.cancelActiveRequestsCalls, greaterThanOrEqualTo(1));

      // Release late HTTP payload from the cancelled request.
      client.fetchReleaseGate!.complete();
      await syncFlight;

      expect(
        store.home.visibleAssignments,
        isEmpty,
        reason: 'Late coursework after cancelSynchronization must be dropped',
      );
      expect(
        store.courses.courseNotices.items,
        isEmpty,
        reason: 'Late notices after cancelSynchronization must be dropped',
      );
      expect(await repo.loadJournal(), isEmpty);
      expect((await repo.loadCourseNotices()).items, isEmpty);

      // Ruling P3-2: under the SAME active epoch, the cancelled SyncReport
      // itself commits cleanly to memory and disk.
      expect(store.sync.syncReport.phase, SyncPhase.cancelled);
      final persistedCancelled = (await syncMeta.loadSyncMetadata(
        'student-a',
      )).report;
      expect(persistedCancelled?.phase, SyncPhase.cancelled);

      // Second flight: logout mid-flight changes epoch, so even the cancelled
      // report must NOT write into post-logout disk state.
      client.fetchStarted = Completer<void>();
      client.fetchReleaseGate = Completer<void>();
      final logoutInterruptedSync = store.sync.syncAssignments();
      await client.fetchStarted!.future;

      final logoutFuture = store.session.logout();
      client.fetchReleaseGate!.complete();
      await Future.wait(<Future<void>>[logoutInterruptedSync, logoutFuture]);

      expect(store.session.isAuthenticated, isFalse);
      expect(store.home.visibleAssignments, isEmpty);
      expect((await syncMeta.loadSyncMetadata()).report, isNull);
    });

    test(
      '2. Same-account disableCloudSync (++_cloudRevision) rejects pre-pause '
      'late pull response while persisting disabled state across cold restart '
      'and clearing keys on forgetKey: true',
      () async {
        final now = DateTime.utc(2026, 12, 8, 10, 0);
        DateTime clock() => now;
        final sessionStore = FakeSecureSessionStore(
          account: 'student-a',
          password: 'pw',
        );
        final manualTransport = _ControllableCloudTransport(configured: true);
        final settingsTransport = _ControllableCloudTransport(
          configured: false,
        );
        final harness = JournalTestHarness(
          sessionStore: sessionStore,
          seedAutoSyncDisabled: true,
        );
        final assembly = harness.buildAssembly(
          chaoxingClient: _ControllableSyncClient(clock: clock),
          cloudSyncTransport: manualTransport,
          cloudSettingsTransport: settingsTransport,
          clock: clock,
        );
        final store = assembly.controllers;
        await store.restoreSession();

        expect(
          (await store.cloudSync.enableCloudSyncWithNewKey()).status,
          CloudSyncStatus.synced,
        );
        expect(store.cloudSync.snapshot.enabled, isTrue);

        final recoveryCode = await store.cloudSync
            .exportCloudSyncRecoveryCode();
        expect(recoveryCode, isNotNull);
        final derivedKeys = await CloudSyncKeyMaterial.derive(
          masterKey: CloudSyncRecoveryCode.parse(recoveryCode!).masterKeyBytes,
          accountHash: store.session.accountHash!,
        );

        final lateRemoteEntry = ManualEntry(
          id: 'm-late-cloud-1',
          title: '旧版本云同步迟到待办',
          kind: 'todo',
          updatedAt: DateTime.utc(2026, 12, 8, 9, 45),
        );
        final envelope = await const CloudSyncCrypto().encryptManualPayload(
          keys: derivedKeys,
          entryId: lateRemoteEntry.id,
          deleted: false,
          payload: <String, Object?>{
            ...lateRemoteEntry.toJson(portable: true),
            'version': 1,
          },
        );
        manualTransport.remoteItemsToReturn.add(
          CloudSyncRemoteItem(
            entryId: lateRemoteEntry.id,
            version: 1,
            seq: 55,
            deleted: false,
            envelope: envelope,
          ),
        );
        manualTransport.pullStarted = Completer<void>();
        manualTransport.pullReleaseGate = Completer<void>();

        // Start sync under pre-pause revision N.
        final staleSyncFlight = store.cloudSync.syncManualEntriesNow();
        await manualTransport.pullStarted!.future;

        // User pauses cloud sync on the SAME account -> ++_cloudRevision (N+1)
        // & _cloudPauseRequested = true immediately.
        final pauseFlight = store.cloudSync.disableCloudSync(forgetKey: false);
        expect(
          store.cloudSync.snapshot.enabled,
          isFalse,
          reason: 'Pause request must immediately expose enabled=false to UI',
        );

        // Release pre-pause pull response (revision N).
        manualTransport.pullReleaseGate!.complete();

        expect(
          (await staleSyncFlight).status,
          CloudSyncStatus.sessionChanged,
          reason: 'Pre-pause cloud pull must fail _ownsCloudSession/writeGate',
        );
        expect((await pauseFlight).status, CloudSyncStatus.disabled);
        expect(store.cloudSync.snapshot.enabled, isFalse);
        expect(store.notebook.notebook.entries, isEmpty);
        expect((await assembly.repository.loadNotebook()).entries, isEmpty);

        // Cold restart on a brand-new integrated JournalControllers instance
        // sharing backing SharedPreferences & SecureSessionStore.
        store.dispose();

        final restartedStore = harness.buildControllers(
          chaoxingClient: _ControllableSyncClient(clock: clock),
          cloudSyncTransport: _ControllableCloudTransport(configured: true),
          cloudSettingsTransport: settingsTransport,
          clock: clock,
        );
        await restartedStore.restoreSession();
        expect(
          restartedStore.cloudSync.snapshot.enabled,
          isFalse,
          reason:
              'Disabled cloud metadata committed under N+1 revision must '
              'survive cold restart',
        );
        expect(restartedStore.cloudSync.snapshot.hasRecoveryCode, isTrue);

        // Resume, then disableCloudSync(forgetKey: true) must erase recovery
        // keys across another cold restart.
        expect(
          (await restartedStore.cloudSync.resumeCloudSync()).status,
          CloudSyncStatus.synced,
        );
        expect(
          (await restartedStore.cloudSync.disableCloudSync(
            forgetKey: true,
          )).status,
          CloudSyncStatus.disabled,
        );
        restartedStore.dispose();

        final restartedAfterForget = harness.buildControllers(
          chaoxingClient: _ControllableSyncClient(clock: clock),
          cloudSyncTransport: _ControllableCloudTransport(configured: true),
          cloudSettingsTransport: settingsTransport,
          clock: clock,
        );
        addTearDown(restartedAfterForget.dispose);
        await restartedAfterForget.restoreSession();
        expect(restartedAfterForget.cloudSync.snapshot.enabled, isFalse);
        expect(
          restartedAfterForget.cloudSync.snapshot.hasRecoveryCode,
          isFalse,
        );
      },
    );

    test('3. Native session guard skips backgroundReminderGateway.isSessionCurrent '
        'without null dereference when unauthenticated, accountHash is null, '
        'sessionEpoch is 0, or native bridge is disabled', () async {
      final gateway = FakeBackgroundReminderGateway(
        available: true,
        activeEpoch: 9,
      );
      final harness = JournalTestHarness(
        sessionStore: FakeSecureSessionStore(
          account: 'student-a',
          password: 'pw',
        ),
        backgroundReminderGateway: gateway,
        seedAutoSyncDisabled: true,
      );

      // Assembly A: nativeReminderDeliveryEnabled = true, BEFORE restoreSession
      // (unauthenticated, accountHash == null, nativeSessionEpoch == 0).
      final nativeStore = harness.buildControllers(
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
      );
      addTearDown(nativeStore.dispose);

      expect(nativeStore.session.isAuthenticated, isFalse);
      expect(nativeStore.session.accountHash, isNull);
      expect(nativeStore.session.nativeSessionEpoch, 0);

      final unauthSnap = nativeStore.sessionController.captureSnapshot();
      expect(
        await nativeStore.sessionController.scopedWriteGateFor(unauthSnap)(),
        isTrue,
      );
      expect(
        await nativeStore.display.saveDisplay(
          const DisplayPreferences(themeMode: JournalThemeMode.dark),
        ),
        isNull,
      );
      expect(gateway.isSessionCurrentCalls, 0);

      // Restore session so nativeReminderAvailable becomes true.
      await nativeStore.restoreSession();
      expect(nativeStore.session.isAuthenticated, isTrue);
      expect(nativeStore.sessionController.nativeReminderAvailable, isTrue);
      final callsAfterRestore = gateway.isSessionCurrentCalls;

      // Null accountHash precondition -> zero additional native calls, no NPE.
      final nullHashSnap = SessionSnapshot(
        generation: nativeStore.session.accountEpoch,
        account: nativeStore.session.account,
        authenticated: true,
        accountHash: null,
        sessionEpoch: nativeStore.session.nativeSessionEpoch,
      );
      expect(
        await nativeStore.sessionController.scopedWriteGateFor(nullHashSnap)(),
        isTrue,
      );
      expect(gateway.isSessionCurrentCalls, callsAfterRestore);

      // sessionEpoch == 0 precondition -> zero additional native calls, no NPE.
      final zeroEpochSnap = SessionSnapshot(
        generation: nativeStore.session.accountEpoch,
        account: nativeStore.session.account,
        authenticated: true,
        accountHash: nativeStore.session.accountHash,
        sessionEpoch: 0,
      );
      expect(
        await nativeStore.sessionController.scopedWriteGateFor(zeroEpochSnap)(),
        isTrue,
      );
      expect(gateway.isSessionCurrentCalls, callsAfterRestore);

      // Assembly B: nativeReminderDeliveryEnabled = false -> authenticated
      // writes and scopedWriteGateFor skip native bridge completely.
      final nonNativeGateway = FakeBackgroundReminderGateway(
        available: true,
        activeEpoch: 9,
      );
      final nonNativeStore = harness.buildControllers(
        backgroundReminderGateway: nonNativeGateway,
        nativeReminderDeliveryEnabled: false,
      );
      addTearDown(nonNativeStore.dispose);
      await nonNativeStore.restoreSession();
      expect(
        await nonNativeStore.home.saveHomeFilters(
          const HomeFilters(query: '线性代数'),
          nonNativeStore.home.accountEpoch,
        ),
        isTrue,
      );
      expect(
        await nonNativeStore.sessionController.scopedWriteGateFor(
          nonNativeStore.sessionController.captureSnapshot(),
        )(),
        isTrue,
      );
      expect(nonNativeGateway.isSessionCurrentCalls, 0);

      // Positive control on nativeStore: when all 4 preconditions hold,
      // scopedWriteGateFor consults native bridge and blocks on epoch drift.
      gateway.activeEpoch = nativeStore.session.nativeSessionEpoch;
      final activeSnap = nativeStore.sessionController.captureSnapshot();
      expect(
        await nativeStore.sessionController.scopedWriteGateFor(activeSnap)(),
        isTrue,
      );
      expect(gateway.isSessionCurrentCalls, callsAfterRestore + 1);

      gateway.activeEpoch = nativeStore.session.nativeSessionEpoch + 1;
      expect(
        await nativeStore.sessionController.scopedWriteGateFor(activeSnap)(),
        isFalse,
      );
      expect(gateway.isSessionCurrentCalls, callsAfterRestore + 2);
    });

    test(
      '4. Rapid A -> B -> A account switch rejects round-1 A async filter and '
      'notebook writes even though account and accountHash match student-a again',
      () async {
        final now = DateTime.utc(2026, 12, 8, 11, 0);
        DateTime clock() => now;
        final gateway = FakeBackgroundReminderGateway(
          available: true,
          activeEpoch: 1,
        );
        final repo = _GatedAndCountingRepository(
          clock: clock,
          backgroundReminderGateway: gateway,
        );
        final harness = JournalTestHarness(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw-a',
          ),
          backgroundReminderGateway: gateway,
          seedAutoSyncDisabled: true,
        );
        final store = harness.buildControllers(
          repository: repo,
          chaoxingClient: _ControllableSyncClient(clock: clock),
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          clock: clock,
        );
        addTearDown(store.dispose);

        await store.restoreSession();
        final epochA1 = store.session.accountEpoch;
        final hashA1 = store.session.accountHash;
        final snapA1 = store.sessionController.captureSnapshot();
        expect(store.session.account, 'student-a');

        // Seed round-1 A with a clean baseline filter and notebook entry so
        // student-a's archived state on disk has a known non-empty baseline.
        expect(
          await store.home.saveHomeFilters(
            const HomeFilters(query: '账号A干净筛选'),
            epochA1,
          ),
          isTrue,
        );
        final cleanEntry = ManualEntry(
          id: 'm-clean-a',
          title: '账号A干净待办',
          kind: 'todo',
          updatedAt: now,
        );
        expect(
          await store.notebook.saveNotebook(
            (nb) => StudyNotebook(
              entries: <ManualEntry>[...nb.entries, cleanEntry],
            ),
            epochA1,
          ),
          isTrue,
        );

        // Hold `_filterWrites` mid-flight on an identical baseline refresh
        // during round-1 A (`epochA1`) and enqueue a delayed stale round-1 A
        // mutation (`'第一轮A过期筛选'`) behind it. Note the exact baseline storage
        // boundary (`LocalAssignmentRepository.saveHomeFilters` has no
        // `canCommit` callback): the already-entered `heldFilterWriteA1`
        // completes its in-progress preference write (+1) but suppresses post-
        // await memory publication and returns `false`, whereas the queued
        // stale round-1 write `queuedStaleFilterA1` aborts at `_filterWrites`
        // entry with ZERO disk writes despite `account == 'student-a'` matching
        // again in round-2 A (`epochA2`). All `canCommit`-gated domain writes
        // below (`saveNotebook`, `savePersonal`, `markNoticeLocalRead`, and
        // `scopedWriteGateFor(snapA1)`) reject with ZERO disk writes.
        repo.filterWriteEntered = Completer<void>();
        repo.filterWriteReleaseGate = Completer<void>();
        final heldFilterWriteA1 = store.home.saveHomeFilters(
          const HomeFilters(query: '账号A干净筛选'),
          epochA1,
        );
        await repo.filterWriteEntered!.future;
        final queuedStaleFilterA1 = store.home.saveHomeFilters(
          const HomeFilters(query: '第一轮A过期筛选'),
          epochA1,
        );

        // Switch A -> B -> A while `_filterWrites` is suspended outside
        // `operationQueue`.
        await store.session.loginChaoxing(
          account: 'student-b',
          password: 'pw-b',
          agreementAccepted: true,
        );
        final epochB = store.session.accountEpoch;
        expect(store.session.account, 'student-b');
        expect(epochB, greaterThan(epochA1));

        await store.session.loginChaoxing(
          account: 'student-a',
          password: 'pw-a',
          agreementAccepted: true,
        );
        final epochA2 = store.session.accountEpoch;
        expect(store.session.account, 'student-a');
        expect(store.session.accountHash, hashA1);
        expect(epochA2, greaterThan(epochB));

        // Release `_filterWrites` and verify WITHOUT any subsequent overwrite
        // that `queuedStaleFilterA1` ('第一轮A过期筛选') performed ZERO disk or
        // memory writes despite `account == 'student-a'` matching again!
        final mutationsBeforeRelease = repo.diskMutationCount;
        repo.filterWriteReleaseGate!.complete();
        expect(await heldFilterWriteA1, isFalse);
        expect(await queuedStaleFilterA1, isFalse);
        expect(
          repo.diskMutationCount,
          mutationsBeforeRelease + 1,
          reason:
              'Only the already-entered heldFilterWriteA1 resumes; '
              'queuedStaleFilterA1 must abort before touching the repository',
        );
        expect(store.home.homeFilters.query, '账号A干净筛选');
        expect((await repo.loadHomeFilters()).query, '账号A干净筛选');

        // Late round-1 A callbacks across notebook, personal workspace, course
        // notices, and scopedWriteGateFor(snapA1) must all reject under epochA2!
        expect(
          await store.notebook.saveNotebook(
            (nb) => StudyNotebook(
              entries: <ManualEntry>[
                ...nb.entries,
                ManualEntry(
                  id: 'm-stale-a1',
                  title: '第一轮A迟到覆盖待办',
                  kind: 'todo',
                  updatedAt: now,
                ),
              ],
            ),
            epochA1,
          ),
          isFalse,
        );
        expect(
          await store.home.savePersonal((ws) => PersonalWorkspace(), epochA1),
          isFalse,
        );
        expect(
          await store.courses.markNoticeLocalRead(
            _noticeId('9'),
            expectedEpoch: epochA1,
          ),
          isFalse,
        );
        expect(
          await store.sessionController.scopedWriteGateFor(snapA1)(),
          isFalse,
        );

        expect(
          store.notebook.notebook.entries.map((e) => e.id).toList(),
          <String>['m-clean-a'],
        );
        expect(
          (await repo.loadNotebook()).entries.map((e) => e.id).toList(),
          <String>['m-clean-a'],
        );
      },
    );
  });

  group('Queue sharing & foreground selective projection (Rulings P3-1 & P3-5)', () {
    test(
      '5. Ruling P3-1: shared SerialOperationQueue serializes syncAssignments '
      'and markNoticeLocalRead without lost updates while display and filter '
      'writes complete immediately on independent chains without toggling busy',
      () async {
        final now = DateTime.utc(2026, 12, 8, 12, 0);
        DateTime clock() => now;
        final existingId = _noticeId('1');
        final incomingId = _noticeId('2');
        final existingNotice = CourseNotice(
          id: existingId,
          courseId: '101',
          clazzId: '202',
          courseName: '高等数学',
          title: '已有通知（待标已读）',
          summary: '期中答疑安排',
          publishedAt: now.subtract(const Duration(hours: 2)),
          lastSyncedAt: now.subtract(const Duration(hours: 2)),
        );
        final incomingNotice = CourseNotice(
          id: incomingId,
          courseId: '101',
          clazzId: '202',
          courseName: '高等数学',
          title: '同步新增通知',
          summary: '实验课教室变更',
          publishedAt: now,
          lastSyncedAt: now,
        );
        final incomingHomework = _homework(
          id: 'cx:work:101:202:902',
          title: '同步新增作业',
          deadlineAt: DateTime.utc(2026, 12, 22, 12),
        );

        final client = _ControllableSyncClient(clock: clock)
          ..assignmentsToReturn = <Assignment>[incomingHomework]
          ..noticesToReturn = <CourseNotice>[existingNotice, incomingNotice];
        final harness = JournalTestHarness(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          seedAutoSyncDisabled: true,
        );
        final assembly = harness.buildAssembly(
          chaoxingClient: client,
          clock: clock,
        );
        final store = assembly.controllers;
        addTearDown(store.dispose);

        await assembly.repository.activateAccount('student-a');
        await assembly.repository.saveCourseNotices(
          CourseNoticeCollection(items: <CourseNotice>[existingNotice]),
          'student-a',
        );
        await store.restoreSession();
        expect(store.courses.unreadCourseNoticeCount, 1);
        expect(store.session.isLoading, isFalse);

        // Confirm display & filter saves while idle never toggle global busy.
        final busyTransitionsWhileIdle = <bool>[];
        void recordBusy() =>
            busyTransitionsWhileIdle.add(store.session.isBusyListenable.value);
        store.session.isBusyListenable.addListener(recordBusy);
        expect(
          await store.display.saveDisplay(
            const DisplayPreferences(compact: true),
          ),
          isNull,
        );
        expect(
          await store.home.saveHomeFilters(
            const HomeFilters(query: '实验'),
            store.home.accountEpoch,
          ),
          isTrue,
        );
        store.session.isBusyListenable.removeListener(recordBusy);
        expect(busyTransitionsWhileIdle, isEmpty);

        // Now block syncAssignments mid-flight on the shared SerialOperationQueue.
        client.fetchStarted = Completer<void>();
        client.fetchReleaseGate = Completer<void>();
        final syncFlight = store.sync.syncAssignments();
        await client.fetchStarted!.future;
        expect(store.session.isLoading, isTrue);

        // Independent chains: display.saveDisplay & home.saveHomeFilters MUST
        // complete BEFORE fetchReleaseGate is opened!
        expect(
          await store.display.saveDisplay(
            const DisplayPreferences(
              themeMode: JournalThemeMode.dark,
              compact: true,
            ),
          ),
          isNull,
        );
        expect(store.display.display.themeMode, JournalThemeMode.dark);

        expect(
          await store.home.saveHomeFilters(
            const HomeFilters(),
            store.home.accountEpoch,
          ),
          isTrue,
        );
        expect(store.home.homeFilters.query, isEmpty);

        // Shared queue: markNoticeLocalRead enqueues behind syncAssignments so
        // neither sync's incoming notice nor the user's local-read mark is lost!
        var markReadCompleted = false;
        final markReadFlight = store.courses
            .markNoticeLocalRead(existingId)
            .then((result) {
              markReadCompleted = true;
              return result;
            });
        await Future<void>.delayed(Duration.zero);
        expect(
          markReadCompleted,
          isFalse,
          reason:
              'markNoticeLocalRead must serialize behind active sync on the '
              'shared SerialOperationQueue',
        );

        // Release sync, let both operations finish on the shared queue.
        client.fetchReleaseGate!.complete();
        await syncFlight;
        expect(await markReadFlight, isTrue);
        expect(store.session.isLoading, isFalse);

        // Both results are preserved in memory AND disk!
        expect(
          store.home.visibleAssignments.map((a) => a.id),
          contains('cx:work:101:202:902'),
        );
        final noticesById = <String, CourseNotice>{
          for (final n in store.courses.courseNotices.items) n.id: n,
        };
        expect(noticesById.keys, containsAll(<String>[existingId, incomingId]));
        expect(noticesById[existingId]!.localRead, isTrue);
        expect(noticesById[incomingId]!.localRead, isFalse);

        final diskNotices = <String, CourseNotice>{
          for (final n in (await assembly.repository.loadCourseNotices()).items)
            n.id: n,
        };
        expect(diskNotices[existingId]!.localRead, isTrue);
        expect(diskNotices[incomingId]!.localRead, isFalse);
      },
    );

    testWidgets(
      '6. Ruling P3-5 & selective rebuild isolation: foreground AssignmentListScreen '
      'crossing deadline without disk writes preserves FB-005 overdue-bottom '
      'in both sort directions, and display.saveDisplay notifies zero non-display '
      'domain listenables',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(420, 920));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var now = DateTime(2026, 12, 8, 14, 0);
        DateTime clock() => now;

        final soonExpiring = Assignment(
          id: 'cx:work:101:202:301',
          courseName: '高等数学',
          title: '即将逾期的高数测验',
          deadlineAt: DateTime(2026, 12, 8, 14, 0, 30),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final laterPending = Assignment(
          id: 'cx:work:101:202:302',
          courseName: '高等数学',
          title: '明日截止的高数作业',
          deadlineAt: DateTime(2026, 12, 9, 18, 0),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final farPending = Assignment(
          id: 'cx:work:101:202:303',
          courseName: '高等数学',
          title: '下周截止的高数大作业',
          deadlineAt: DateTime(2026, 12, 15, 18, 0),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );

        final repo = _GatedAndCountingRepository(clock: clock);
        await repo.activateAccount('student-a');
        await repo.mergeAndSave(<Assignment>[
          soonExpiring,
          laterPending,
          farPending,
        ]);

        final harness = JournalTestHarness(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          seedAutoSyncDisabled: false,
        );
        final store = harness.buildControllers(
          repository: repo,
          chaoxingClient: _ControllableSyncClient(clock: clock),
          clock: clock,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        // Selective ValueListenable isolation check: display.saveDisplay must
        // fire ONLY displayListenable (1) and ZERO notifications on all other
        // domain feeds.
        var displayTicks = 0;
        var homeTicks = 0;
        var coursesTicks = 0;
        var notebookTicks = 0;
        var syncTicks = 0;
        var reminderTicks = 0;
        var cloudTicks = 0;
        store.display.displayListenable.addListener(() => displayTicks++);
        store.home.listenable.addListener(() => homeTicks++);
        store.courses.listenable.addListener(() => coursesTicks++);
        store.notebook.listenable.addListener(() => notebookTicks++);
        store.sync.listenable.addListener(() => syncTicks++);
        store.reminders.listenable.addListener(() => reminderTicks++);
        store.cloudSync.listenable.addListener(() => cloudTicks++);

        expect(
          await store.display.saveDisplay(
            const DisplayPreferences(clawdVisibility: ClawdVisibilityMode.off),
          ),
          isNull,
        );
        expect(displayTicks, 1);
        expect(homeTicks, 0);
        expect(coursesTicks, 0);
        expect(notebookTicks, 0);
        expect(syncTicks, 0);
        expect(reminderTicks, 0);
        expect(cloudTicks, 0);

        // Mount AssignmentListScreen in the foreground under JournalScope.
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(home: AssignmentListScreen(clock: clock)),
          ),
        );
        await tester.pump();

        double topOfTitle(String text) => tester.getTopLeft(find.text(text)).dy;

        // Before 14:00:30 under default deadlineAsc:
        // soonExpiring (14:00:30) < laterPending (tomorrow) < farPending (next week).
        expect(topOfTitle('即将逾期的高数测验'), lessThan(topOfTitle('明日截止的高数作业')));
        expect(topOfTitle('明日截止的高数作业'), lessThan(topOfTitle('下周截止的高数大作业')));

        // Reset mutation counter, keep page stationary in foreground with ZERO
        // disk writes, advance wall-clock across soonExpiring.deadlineAt, and
        // pump the 1-minute foreground timer!
        repo.diskMutationCount = 0;
        now = DateTime(2026, 12, 8, 14, 1, 0);
        await tester.pump(const Duration(minutes: 1));
        await tester.pump();

        expect(
          repo.diskMutationCount,
          0,
          reason:
              'Foreground wall-clock crossing must perform zero disk writes',
        );

        // FB-005 under deadlineAsc: newly-overdue item automatically moves into
        // the bottom collapsed '已逾期 1 项' section with zero disk writes;
        // expanding that section shows the overdue row strictly at the bottom.
        expect(find.text('已逾期 1 项'), findsOneWidget);
        expect(topOfTitle('明日截止的高数作业'), lessThan(topOfTitle('下周截止的高数大作业')));
        expect(topOfTitle('下周截止的高数大作业'), lessThan(topOfTitle('已逾期 1 项')));
        await tester.tap(find.text('已逾期 1 项'));
        await tester.pumpAndSettle();
        expect(repo.diskMutationCount, 0);
        expect(topOfTitle('下周截止的高数大作业'), lessThan(topOfTitle('即将逾期的高数测验')));

        // Verify FB-005 in reverse direction (`deadlineDesc`) AND verify
        // selective notification isolation on `home.saveHomeFilters` (must fire
        // ONLY `home.listenable` and ZERO notifications on `courses`,
        // `notebook`, `sync`, `reminders`, `cloudSync`, or `display`):
        displayTicks = 0;
        homeTicks = 0;
        coursesTicks = 0;
        notebookTicks = 0;
        syncTicks = 0;
        reminderTicks = 0;
        cloudTicks = 0;
        expect(
          await store.home.saveHomeFilters(
            const HomeFilters(sortOrder: HomeSortOrder.deadlineDesc),
            store.home.accountEpoch,
          ),
          isTrue,
        );
        expect(homeTicks, 1);
        expect(displayTicks, 0);
        expect(coursesTicks, 0);
        expect(notebookTicks, 0);
        expect(syncTicks, 0);
        expect(reminderTicks, 0);
        expect(cloudTicks, 0);
        await tester.pump();

        expect(topOfTitle('下周截止的高数大作业'), lessThan(topOfTitle('明日截止的高数作业')));
        expect(topOfTitle('明日截止的高数作业'), lessThan(topOfTitle('即将逾期的高数测验')));
      },
    );

    test(
      '7. Defensive course snapshot immutability: mutating caller teacherNames '
      'list after construction/sync leaves published snapshots & persistence '
      'untouched, and mutating published snapshot teacherNames throws '
      'UnsupportedError',
      () async {
        final now = DateTime(2026, 12, 8, 15, 0);
        final callerTeachers = <String>['张教授', '李讲师'];
        final callerCourseRef = CourseRef(
          courseId: '101',
          clazzId: '202',
          name: '编译原理',
          teacherNames: callerTeachers,
        );

        // Caller mutates its own retained list immediately after publishing
        // CourseCatalogSnapshot.
        final directSnapshot = CourseCatalogSnapshot(
          courses: <CourseRef>[callerCourseRef],
        );
        callerTeachers
          ..clear()
          ..add('被篡改教师');

        expect(directSnapshot.courses.single.teacherNames, <String>[
          '张教授',
          '李讲师',
        ]);
        expect(
          () => directSnapshot.courses.single.teacherNames.clear(),
          throwsUnsupportedError,
        );

        // Verify end-to-end through SyncController -> CourseworkRepository ->
        // CourseCatalogActions snapshot as well.
        final clientTeachers = <String>['王教授'];
        final client = _ControllableSyncClient(
          clock: () => now,
          fetchedCourses: <ChaoxingCourseRef>[
            ChaoxingCourseRef(
              courseId: '303',
              clazzId: '404',
              courseName: '操作系统',
              teacherNames: clientTeachers,
            ),
          ],
        );
        final harness = JournalTestHarness(
          sessionStore: FakeSecureSessionStore(
            account: 'student-a',
            password: 'pw',
          ),
        );
        final assembly = harness.buildAssembly(
          chaoxingClient: client,
          clock: () => now,
        );
        final store = assembly.controllers;
        addTearDown(store.dispose);
        await store.restoreSession();

        await store.sync.syncAssignments();
        clientTeachers.add('事后外部篡改');

        expect(store.courses.snapshot.courses.single.teacherNames, <String>[
          '王教授',
        ]);
        expect(store.courses.courses.single.teacherNames, <String>['王教授']);
        expect(store.home.courses.single.teacherNames, <String>['王教授']);
        expect(
          (await assembly.repository.loadCourses()).single.teacherNames,
          <String>['王教授'],
        );
        expect(
          () => store.courses.snapshot.courses.single.teacherNames.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => store.courses.courses.single.teacherNames.add('非法写入'),
          throwsUnsupportedError,
        );
        expect(
          () => store.home.courses.single.teacherNames.clear(),
          throwsUnsupportedError,
        );

        // Public SyncStateSnapshot and SessionContext constructors must also
        // defensive-copy and deep-freeze collection parameters (including nested
        // SyncReport.issues, SyncReport.sourceResults, and reasonCodes).
        final callerIssues = <SyncIssue>[
          const SyncIssue(
            SyncIssueKind.partial,
            '部分详情超时',
            courseKey: '303:404',
          ),
        ];
        final callerReasonCodes = <String>['detail_timeout'];
        final callerSourceResults = <SyncSourceResult>[
          SyncSourceResult(
            source: 'courseWork',
            phase: SyncSourcePhase.partial,
            succeededCourses: 1,
            failedCourses: 0,
            recordCount: 1,
            unconfirmedCount: 1,
            detailUnconfirmedCount: 1,
            reasonCodes: callerReasonCodes,
          ),
        ];
        final callerChanges = <AssignmentChange>[
          AssignmentChange(
            kind: AssignmentChangeKind.published,
            assignmentId: 'cx:work:303:404:1',
            courseName: '操作系统',
            title: '进程调度实验',
            at: now,
            before: '',
            after: '新发布',
          ),
        ];
        final callerPendingIds = <String>{'cx:work:303:404:1'};
        final syncSnapshot = SyncStateSnapshot(
          syncReport: SyncReport(
            phase: SyncPhase.partial,
            issues: callerIssues,
            sourceResults: callerSourceResults,
          ),
          changes: callerChanges,
          homePendingDeadlineIds: callerPendingIds,
        );
        callerIssues.clear();
        callerReasonCodes
          ..clear()
          ..add('tampered_reason');
        callerSourceResults.clear();
        callerChanges.clear();
        callerPendingIds.clear();
        expect(syncSnapshot.syncReport.issues, hasLength(1));
        expect(syncSnapshot.syncReport.sourceResults, hasLength(1));
        expect(
          syncSnapshot.syncReport.sourceResults.single.reasonCodes,
          <String>['detail_timeout'],
        );
        expect(syncSnapshot.changes, hasLength(1));
        expect(syncSnapshot.homePendingDeadlineIds, <String>{
          'cx:work:303:404:1',
        });
        expect(
          () => syncSnapshot.syncReport.issues.clear(),
          throwsUnsupportedError,
        );
        expect(
          () => syncSnapshot.syncReport.sourceResults.clear(),
          throwsUnsupportedError,
        );
        expect(
          () =>
              syncSnapshot.syncReport.sourceResults.single.reasonCodes.clear(),
          throwsUnsupportedError,
        );
        expect(() => syncSnapshot.changes.clear(), throwsUnsupportedError);
        expect(
          () => syncSnapshot.homePendingDeadlineIds.clear(),
          throwsUnsupportedError,
        );

        final callerWarnings = <String>['恢复告警1'];
        final sessionCtx = SessionContext(recoveryWarnings: callerWarnings);
        callerWarnings.add('外部篡改告警');
        expect(sessionCtx.recoveryWarnings, <String>['恢复告警1']);
        expect(
          () => sessionCtx.recoveryWarnings.clear(),
          throwsUnsupportedError,
        );

        // Derived CourseTermCatalog notification check: mutating a manual
        // deadline on a past-term course transitions `isCourseActive` to true
        // (recalled) and MUST notify `courses.listenable`!
        final pastUnscheduled = Assignment(
          id: 'cx:work:909:808:55',
          courseName: '往期信号处理',
          title: '补交课程报告',
          deadlineAt: null,
          deadlineTrusted: false,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        await assembly.repository.saveCourses(<CourseRef>[
          const CourseRef(
            courseId: '303',
            clazzId: '404',
            name: '操作系统',
            folderName: '2026年秋',
          ),
          const CourseRef(
            courseId: '909',
            clazzId: '808',
            name: '往期信号处理',
            folderName: '2025年春',
          ),
        ]);
        await assembly.repository.mergeAndSave(<Assignment>[pastUnscheduled]);
        final recallStore = harness.buildControllers(
          repository: assembly.repository,
          clock: () => now,
        );
        addTearDown(recallStore.dispose);
        await recallStore.restoreSession();
        expect(recallStore.courses.isCourseActive('909:808'), isFalse);

        var courseCatalogNotifications = 0;
        var observedActiveInListener = false;
        var observedActiveWhileBusy = false;
        recallStore.courses.listenable.addListener(() {
          courseCatalogNotifications++;
          if (recallStore.courses.isCourseActive('909:808')) {
            observedActiveInListener = true;
            if (recallStore.courses.isLoading) {
              observedActiveWhileBusy = true;
            }
          }
        });
        expect(
          await recallStore.home.setManualDeadline(
            pastUnscheduled,
            now.add(const Duration(days: 2)),
          ),
          isTrue,
        );
        expect(courseCatalogNotifications, greaterThanOrEqualTo(2));
        expect(
          observedActiveWhileBusy,
          isTrue,
          reason:
              'Personal mutation publishes while operationQueue is busy, so '
              'courses.listenable must fire after recall flips active=true '
              'rather than merely on the initial pre-mutation busy tick',
        );
        expect(observedActiveInListener, isTrue);
        expect(recallStore.courses.isCourseActive('909:808'), isTrue);

        // Integrated JournalControllers must also reject foreign Assignment
        // objects not owned by the active session's coursework catalog.
        final entriesBeforeForeign = Map<String, LocalCourseworkEntry>.of(
          recallStore.home.courseworkState.entries,
        );
        final foreignAssignment = Assignment(
          id: 'cx:work:777:666:foreign',
          courseName: '跨账号异源课程',
          title: '不属于当前会话的作业',
          deadlineAt: now.add(const Duration(days: 3)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        expect(
          await recallStore.home.setLocallyCompleted(foreignAssignment, true),
          isFalse,
        );
        expect(
          await recallStore.home.setManualDeadline(
            foreignAssignment,
            now.add(const Duration(days: 5)),
          ),
          isFalse,
        );
        expect(recallStore.home.courseworkState.entries, entriesBeforeForeign);
      },
    );

    test('8. SyncStateSnapshot.freezeReport is idempotent for already-frozen '
        'and const SyncReport instances while still deep-freezing mutable '
        'issues, sourceResults, and reasonCodes', () {
      // Default const report returns identical instance without throwing.
      const defaultReport = SyncReport();
      expect(
        identical(SyncStateSnapshot.freezeReport(defaultReport), defaultReport),
        isTrue,
      );
      expect(
        identical(
          SyncStateSnapshot(syncReport: defaultReport).syncReport,
          defaultReport,
        ),
        isTrue,
      );

      // Non-default const report does not throw (even if Expando rejects
      // const objects) and re-freezing its returned instance preserves
      // reference identity.
      const partialConstReport = SyncReport(phase: SyncPhase.partial);
      final frozenConst = SyncStateSnapshot.freezeReport(partialConstReport);
      expect(frozenConst.phase, SyncPhase.partial);
      expect(
        identical(SyncStateSnapshot.freezeReport(frozenConst), frozenConst),
        isTrue,
      );
      expect(
        identical(
          SyncStateSnapshot(syncReport: frozenConst).syncReport,
          frozenConst,
        ),
        isTrue,
      );

      // Mutable issues / sourceResults / reasonCodes are still deep-frozen,
      // and re-freezing the frozen report preserves reference identity.
      final mutableIssues = <SyncIssue>[
        const SyncIssue(
          SyncIssueKind.partial,
          '部分课程同步超时',
          courseKey: '101:202',
        ),
      ];
      final mutableReasonCodes = <String>['work_timeout'];
      final mutableSourceResults = <SyncSourceResult>[
        SyncSourceResult(
          source: 'courseWork',
          phase: SyncSourcePhase.partial,
          succeededCourses: 1,
          failedCourses: 1,
          recordCount: 2,
          unconfirmedCount: 1,
          detailUnconfirmedCount: 1,
          reasonCodes: mutableReasonCodes,
        ),
      ];
      final mutableReport = SyncReport(
        phase: SyncPhase.partial,
        issues: mutableIssues,
        sourceResults: mutableSourceResults,
      );

      final frozen = SyncStateSnapshot.freezeReport(mutableReport);
      mutableIssues.clear();
      mutableReasonCodes
        ..clear()
        ..add('tampered_code');
      mutableSourceResults.clear();

      expect(frozen.issues, hasLength(1));
      expect(frozen.sourceResults, hasLength(1));
      expect(frozen.sourceResults.single.reasonCodes, <String>['work_timeout']);
      expect(() => frozen.issues.clear(), throwsUnsupportedError);
      expect(() => frozen.sourceResults.clear(), throwsUnsupportedError);
      expect(
        () => frozen.sourceResults.single.reasonCodes.clear(),
        throwsUnsupportedError,
      );
      expect(identical(SyncStateSnapshot.freezeReport(frozen), frozen), isTrue);
      final snapA = SyncStateSnapshot(syncReport: frozen);
      final snapB = SyncStateSnapshot(syncReport: frozen);
      expect(identical(snapA.syncReport, frozen), isTrue);
      expect(snapA, equals(snapB));
    });
  });
}
