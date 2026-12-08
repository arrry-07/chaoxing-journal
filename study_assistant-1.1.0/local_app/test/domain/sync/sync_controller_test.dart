import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/domain/serial_operation_queue.dart';
import 'package:study_assistant_mobile/src/domain/session/session_controller.dart';
import 'package:study_assistant_mobile/src/domain/sync/sync_controller.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

import '../../support/test_assembler.dart';

Assignment _homework(
  String workId, {
  String title = '高等数学作业',
  String status = 'pending',
  DateTime? completedAt,
}) => Assignment(
  id: 'cx:work:101:202:$workId',
  courseName: '高等数学',
  title: title,
  deadlineAt: DateTime.utc(2026, 12, 25, 12),
  requirementsText: '',
  status: status,
  completedAt: completedAt,
  lastSyncedAt: DateTime.utc(2026, 12, 8, 8),
);

class _ControllableSyncClient extends ChaoxingLocalClient {
  _ControllableSyncClient({super.clock});

  Completer<void>? fetchStarted;
  Completer<List<Assignment>>? fetchCompleter;
  List<Assignment> cannedAssignments = const <Assignment>[];
  Assignment? returnedWork;
  int fetchCalls = 0;
  final Map<String, Future<CourseChapterSnapshot> Function()> chapterHandlers =
      <String, Future<CourseChapterSnapshot> Function()>{};

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true, displayName: '张同学');

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    fetchCalls++;
    if (fetchStarted != null && !fetchStarted!.isCompleted) {
      fetchStarted!.complete();
    }
    if (fetchCompleter != null) {
      return fetchCompleter!.future;
    }
    sourceResults = const <SyncSourceResult>[
      SyncSourceResult(
        source: 'courseWork',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
    ];
    issues = const <SyncIssue>[];
    lastSyncWarning = null;
    return cannedAssignments;
  }

  @override
  Future<CourseChapterSnapshot> fetchCourseChapters(ChaoxingCourseRef course) {
    final handler = chapterHandlers['${course.courseId}:${course.clazzId}'];
    if (handler != null) return handler();
    return Future<CourseChapterSnapshot>.value(
      CourseChapterSnapshot(
        courseId: course.courseId,
        clazzId: course.clazzId,
        courseName: course.courseName,
        completedPoints: 3,
        totalPoints: 5,
        progressTrusted: true,
        lastSyncedAt: DateTime.utc(2026, 12, 8, 8),
      ),
    );
  }

  @override
  Future<Assignment?> fetchReturnedWork(Assignment target) async =>
      returnedWork;
}

class _CountingRepository extends LocalAssignmentRepository {
  _CountingRepository({super.backgroundReminderGateway, super.clock});

  int mergeAndSaveCalls = 0;
  Future<void> Function()? onBeforeLoadCourseworkState;

  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) {
    mergeAndSaveCalls++;
    return super.mergeAndSave(
      incoming,
      completeSync: completeSync,
      canCommit: canCommit,
    );
  }

  @override
  Future<LocalCourseworkState> loadCourseworkState(
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    await onBeforeLoadCourseworkState?.call();
    return super.loadCourseworkState(account, canCommit: canCommit);
  }
}

class _StubSyncMetadataRepository extends SharedPrefsSyncMetadataRepository {
  _StubSyncMetadataRepository({required super.repository});

  ExternalSyncTimestamps? externalTimestampsOverride;
  Future<void> Function()? onLoadExternalTimestamps;
  Future<void> Function()? onReloadPersistedReport;
  int savedCancelledReports = 0;

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    await super.saveSyncReport(report, account: account, canCommit: canCommit);
    if (report.phase == SyncPhase.cancelled) {
      savedCancelledReports++;
    }
  }

  @override
  Future<ExternalSyncTimestamps> loadExternalSyncTimestamps(
    String account, {
    bool Function()? isSessionActive,
  }) async {
    await onLoadExternalTimestamps?.call();
    if (externalTimestampsOverride != null) {
      return externalTimestampsOverride!;
    }
    return super.loadExternalSyncTimestamps(
      account,
      isSessionActive: isSessionActive,
    );
  }

  @override
  Future<PersistedSyncReportReload?> reloadPersistedSyncReport(
    String account, {
    bool Function()? isSessionCurrent,
  }) async {
    await onReloadPersistedReport?.call();
    return super.reloadPersistedSyncReport(
      account,
      isSessionCurrent: isSessionCurrent,
    );
  }
}

class _PeerLeaseGateway extends FakeBackgroundReminderGateway {
  _PeerLeaseGateway({required this.leaseResult}) : super(available: true);

  SyncLeaseResult leaseResult;

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => leaseResult;
}

({
  SerialOperationQueue queue,
  SessionController session,
  SyncController sync,
  _CountingRepository repo,
  _StubSyncMetadataRepository syncMeta,
  _ControllableSyncClient client,
})
_assembleStandaloneSync({
  DateTime Function()? clock,
  FakeBackgroundReminderGateway? gateway,
  bool nativeDelivery = false,
}) {
  final effectiveClock = clock ?? () => DateTime.utc(2026, 12, 8, 10, 0);
  final effectiveGateway =
      gateway ?? FakeBackgroundReminderGateway(available: nativeDelivery);
  final queue = SerialOperationQueue();
  final repo = _CountingRepository(
    backgroundReminderGateway: effectiveGateway,
    clock: effectiveClock,
  );
  final syncMeta = _StubSyncMetadataRepository(repository: repo);
  final client = _ControllableSyncClient(clock: effectiveClock);
  final session = JournalTestHarness.createSessionController(
    sessionStore: FakeSecureSessionStore(account: 'student-1', password: 'pw'),
    accountSessionRepository: repo,
    chaoxingClient: client,
    backgroundReminderGateway: effectiveGateway,
    clock: effectiveClock,
    operationQueue: queue,
    manageBackgroundSchedule: false,
    nativeReminderDeliveryEnabled: nativeDelivery,
  );
  CourseChapterCatalog chapters = CourseChapterCatalog();
  LocalCourseworkState courseworkState = const LocalCourseworkState.empty();
  final sync = JournalTestHarness.createSyncController(
    session: session,
    courseworkRepository: repo,
    personalStateRepository: repo,
    syncMetadata: syncMeta,
    chaoxingClient: client,
    backgroundReminderGateway: effectiveGateway,
    clock: effectiveClock,
    operationQueue: queue,
    hooks: SyncCollaborationHooks(
      refreshChaoxingSession: ({syncOperation}) =>
          session.refreshChaoxingSession(syncOperation: syncOperation),
      readCourseChapters: () => chapters,
      writeCourseChapters: (next) {
        chapters = next;
      },
      readCourseworkState: () => courseworkState,
      writeCourseworkState: (next) {
        courseworkState = next;
      },
    ),
  );
  session.bindHooks(
    SessionCollaborationHooks(
      isSyncOperationActive: sync.isSyncOperationActive,
      restoreAccountData: ({afterBackupImport = false}) async {
        await sync.restoreSyncMetadataStage();
        await sync.restoreCoursesStage();
        await sync.restoreJournalStage(updateDependents: false);
        await sync.restoreAssignmentChangesStage();
        return true;
      },
      resetAccountMemoryState: sync.resetAccountMemoryState,
      onLoginStarting: sync.handleLoginStarting,
      onLogoutImmediateReset: sync.handleLogoutImmediateReset,
      onQueuedOperationFinally: sync.clearActiveSyncAndPreviewOnQueueFinally,
    ),
  );
  return (
    queue: queue,
    session: session,
    sync: sync,
    repo: repo,
    syncMeta: syncMeta,
    client: client,
  );
}

void main() {
  group('SyncController standalone cancellation & chapter guards (Ruling P3-2)', () {
    test(
      'same-account cancelSynchronization rejects late business writes while legally persisting cancelled report; epoch rotation rejects cancelled report too',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneSync();
        addTearDown(() {
          h.sync.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-1');
        await h.session.restoreSession();

        // 1. Same-account cancellation: late fetch resolves with homework, business write is rejected, cancelled report persists.
        h.client.fetchStarted = Completer<void>();
        h.client.fetchCompleter = Completer<List<Assignment>>();
        final syncFuture = h.sync.syncAssignments();
        await h.client.fetchStarted!.future;

        h.sync.cancelSynchronization();
        h.client.fetchCompleter!.complete(<Assignment>[_homework('301')]);
        await syncFuture;

        expect(h.repo.mergeAndSaveCalls, 0);
        expect(await h.repo.loadJournal(), isEmpty);
        expect(h.sync.error, const SyncCancelledError());
        expect(h.sync.errorMessage, '本次同步已取消');
        expect(h.sync.syncReport.phase, SyncPhase.cancelled);
        expect(h.syncMeta.savedCancelledReports, 1);
        final persistedAfterSameAccountCancel = await h.syncMeta
            .loadSyncMetadata('student-1');
        expect(persistedAfterSameAccountCancel.rawReportPhase, 'cancelled');

        // 2. Epoch rotation before sync error settles: even the cancelled report write is rejected.
        h.client.fetchStarted = Completer<void>();
        h.client.fetchCompleter = Completer<List<Assignment>>();
        final secondSync = h.sync.syncAssignments();
        await h.client.fetchStarted!.future;

        final logoutFuture = h.session.logout();
        h.client.fetchCompleter!.completeError(const SyncCancelledException());
        await secondSync;
        await logoutFuture;

        expect(h.syncMeta.savedCancelledReports, 1);
      },
    );

    test(
      'syncCourseChapters allocates independent chapterOperation and mid-batch cancel keeps first course while reporting partial cancel',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneSync();
        addTearDown(() {
          h.sync.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-1');
        await h.repo.saveCourses(const <CourseRef>[
          CourseRef(courseId: '101', clazzId: '202', name: '高等数学'),
          CourseRef(courseId: '102', clazzId: '203', name: '线性代数'),
        ], account: 'student-1');
        await h.session.restoreSession();

        final secondCourseStarted = Completer<void>();
        final releaseSecondCourse = Completer<CourseChapterSnapshot>();
        h.client.chapterHandlers['102:203'] = () async {
          secondCourseStarted.complete();
          return releaseSecondCourse.future;
        };

        final chapterFuture = h.sync.syncCourseChapters();
        await secondCourseStarted.future;
        expect(h.sync.stateListenable.value.isChapterSyncing, isTrue);
        expect(
          h.sync.stateListenable.value.chapterSyncProgressText,
          '正在读取 线性代数（2/2）',
        );

        h.sync.cancelSynchronization();
        releaseSecondCourse.complete(
          CourseChapterSnapshot(
            courseId: '102',
            clazzId: '203',
            courseName: '线性代数',
            lastSyncedAt: DateTime.utc(2026, 12, 8, 9),
          ),
        );
        final ok = await chapterFuture;

        expect(ok, isFalse);
        expect(h.sync.stateListenable.value.isChapterSyncing, isFalse);
        expect(h.sync.error, const SyncChapterCancelledError(updatedCount: 1));
        expect(h.sync.errorMessage, '已取消读取，已保存前 1 门课的章节进度');
        final persistedChapters = await h.repo.loadCourseChapters();
        expect(persistedChapters.byCourse.keys, <String>['101:202']);
      },
    );
  });

  group(
    'SyncController reconcileExternalSyncState 6 branches & peer lease reload (P3 §2.3 & P3-2)',
    () {
      test(
        'covers all 6 early-return branches without consuming timestamps and reconciles when valid',
        () async {
          TestStorageSeeder.empty();
          var now = DateTime.utc(2026, 12, 8, 10, 0);
          final h = _assembleStandaloneSync(clock: () => now);
          addTearDown(() {
            h.sync.dispose();
            h.session.dispose();
            h.queue.dispose();
          });

          // Branch 1a: unauthenticated returns false immediately.
          expect(await h.sync.reconcileExternalSyncState(), isFalse);

          await h.repo.activateAccount('student-1');
          await h.session.restoreSession();

          // Branch 5: no external timestamp advance returns false.
          expect(await h.sync.reconcileExternalSyncState(), isFalse);

          // Simulate headless worker writing newer durable assignment + timestamps + report.
          final workerTime = DateTime.utc(2026, 12, 8, 10, 30);
          await h.repo.mergeAndSave(<Assignment>[_homework('501')]);
          await h.syncMeta.saveSyncAttemptAt(workerTime, account: 'student-1');
          await h.syncMeta.saveSyncDataAt(workerTime, account: 'student-1');
          await h.syncMeta.saveSyncReport(
            SyncReport(
              phase: SyncPhase.success,
              attemptedAt: workerTime,
              lastDataSuccessAt: workerTime,
              lastCurrentSuccessAt: workerTime,
              lastFullSuccessAt: workerTime,
            ),
            account: 'student-1',
          );

          // Branch 1b: busy queue returns false without consuming durable timestamps.
          final holdQueue = Completer<void>();
          final blocker = h.queue.run(
            () => holdQueue.future,
            isDisposed: () => false,
          );
          await Future<void>.delayed(Duration.zero);
          expect(h.sync.isSyncing, isTrue);
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          holdQueue.complete();
          await blocker;

          // Branch 3: switchCheckpointPresent == true returns false.
          h.syncMeta.externalTimestampsOverride = (
            switchCheckpointPresent: true,
            ownerMatches: true,
            syncAttemptAt: workerTime,
            syncDataAt: workerTime,
          );
          expect(await h.sync.reconcileExternalSyncState(), isFalse);

          // Branch 4: ownerMatches == false returns false.
          h.syncMeta.externalTimestampsOverride = (
            switchCheckpointPresent: false,
            ownerMatches: false,
            syncAttemptAt: workerTime,
            syncDataAt: workerTime,
          );
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          h.syncMeta.externalTimestampsOverride = null;

          // Branch 2: session becomes busy during loadExternalSyncTimestamps -> returns false.
          Completer<void>? innerHold;
          Future<void>? innerBlocker;
          h.syncMeta.onLoadExternalTimestamps = () async {
            innerHold = Completer<void>();
            innerBlocker = h.queue.run(
              () => innerHold!.future,
              isDisposed: () => false,
            );
            await Future<void>.delayed(Duration.zero);
          };
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          h.syncMeta.onLoadExternalTimestamps = null;
          innerHold!.complete();
          await innerBlocker;

          // Valid external reconciliation succeeds and loads worker homework + report.
          expect(await h.sync.reconcileExternalSyncState(), isTrue);
          expect(h.sync.assignments.map((a) => a.id), <String>[
            'cx:work:101:202:501',
          ]);
          expect(h.sync.syncReport.phase, SyncPhase.success);

          // Branch 6: session rotates inside _runSyncOperation after report reload -> aborts cleanly.
          final workerTime2 = DateTime.utc(2026, 12, 8, 11, 0);
          await h.repo.mergeAndSave(<Assignment>[
            _homework('501'),
            _homework('502'),
          ]);
          await h.syncMeta.saveSyncAttemptAt(workerTime2, account: 'student-1');
          await h.syncMeta.saveSyncDataAt(workerTime2, account: 'student-1');
          Future<void>? logoutInFlight;
          h.repo.onBeforeLoadCourseworkState = () async {
            h.repo.onBeforeLoadCourseworkState = null;
            logoutInFlight = h.session.logout();
          };
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          await logoutInFlight;
        },
      );

      test(
        'peer sync-lease wait reloads peer result without remote fetch on full success and sets SyncPeerCheckFailedCoalescedError on peer failure',
        () async {
          TestStorageSeeder.empty();
          // Local 10:00 (UTC+8 18:00 or UTC 10:00) -> force local daytime window at 12:00 local.
          final now = DateTime(2026, 12, 8, 12, 0);
          final peerDone = now.add(const Duration(seconds: 5));
          final gateway = _PeerLeaseGateway(
            leaseResult: SyncLeaseResult(
              acquired: true,
              waited: true,
              lastAttemptAt: peerDone,
              lastFullSuccessAt: peerDone,
            ),
          );
          final h = _assembleStandaloneSync(
            clock: () => now,
            gateway: gateway,
            nativeDelivery: true,
          );
          addTearDown(() {
            h.sync.dispose();
            h.session.dispose();
            h.queue.dispose();
          });
          await h.repo.activateAccount('student-1');
          await h.session.restoreSession();

          await h.repo.mergeAndSave(<Assignment>[_homework('601')]);
          await h.syncMeta.saveSyncAttemptAt(peerDone, account: 'student-1');
          await h.syncMeta.saveSyncDataAt(peerDone, account: 'student-1');
          await h.syncMeta.saveSyncReport(
            SyncReport(
              phase: SyncPhase.success,
              attemptedAt: peerDone,
              lastDataSuccessAt: peerDone,
              lastCurrentSuccessAt: peerDone,
              lastFullSuccessAt: peerDone,
            ),
            account: 'student-1',
          );

          await h.sync.syncAssignmentsForTrigger(
            BackgroundSyncTrigger.foregroundDue,
            bypassDaytimeWindow: true,
          );
          expect(h.client.fetchCalls, 0);
          expect(h.sync.assignments.map((a) => a.id), <String>[
            'cx:work:101:202:601',
          ]);

          // Peer failed (lastAttemptAt > requestedAt, lastFullSuccessAt == null) -> coalesces without retrying.
          gateway.leaseResult = SyncLeaseResult(
            acquired: true,
            waited: true,
            lastAttemptAt: peerDone,
            lastFullSuccessAt: null,
          );
          await h.sync.syncAssignmentsForTrigger(
            BackgroundSyncTrigger.foregroundDue,
            bypassDaytimeWindow: true,
          );
          expect(h.client.fetchCalls, 0);
          expect(h.sync.error, const SyncPeerCheckFailedCoalescedError());
        },
      );
    },
  );

  group('ReturnCheckTracker & checkReturnedAssignment state machine', () {
    test(
      'ignores unleft or cancelled visits and emits ReturnCheckConfirmation once when homework transitions to completed',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneSync();
        addTearDown(() {
          h.sync.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-1');
        await h.repo.mergeAndSave(<Assignment>[
          _homework('701', title: '离散数学作业'),
        ]);
        await h.session.restoreSession();

        // 1. Visit without leaving app is ignored.
        h.sync.beginAssignmentVisit('cx:work:101:202:701');
        await h.sync.checkReturnedAssignment();
        expect(h.sync.pendingReturnConfirmation, isNull);

        // 2. Cancelled visit is ignored.
        h.sync.beginAssignmentVisit('cx:work:101:202:701');
        h.sync.markAssignmentVisitLeftApp();
        h.sync.cancelAssignmentVisit('cx:work:101:202:701');
        await h.sync.checkReturnedAssignment();
        expect(h.sync.pendingReturnConfirmation, isNull);

        // 3. Visit + leave app + completed return emits confirmation and drains once.
        h.client.returnedWork = _homework(
          '701',
          title: '离散数学作业',
          status: 'completed',
          completedAt: DateTime.utc(2026, 12, 8, 10, 5),
        );
        h.sync.beginAssignmentVisit('cx:work:101:202:701');
        h.sync.markAssignmentVisitLeftApp();
        await h.sync.checkReturnedAssignment();

        final confirmation = h.sync.consumeReturnCheckConfirmation();
        expect(confirmation, isNotNull);
        expect(confirmation!.assignmentId, 'cx:work:101:202:701');
        expect(confirmation.message, '《离散数学作业》已确认提交');
        expect(h.sync.consumeReturnCheckConfirmation(), isNull);
      },
    );
  });
}
