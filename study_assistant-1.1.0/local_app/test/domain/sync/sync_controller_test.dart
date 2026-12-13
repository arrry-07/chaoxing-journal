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
  List<SyncSourceResult>? cannedSourceResults;
  List<SyncIssue> cannedIssues = const <SyncIssue>[];
  String? cannedWarning;
  Assignment? returnedWork;
  Assignment? returnedAccountExam;
  int fetchCalls = 0;
  int returnedAccountExamCalls = 0;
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
    sourceResults =
        cannedSourceResults ??
        <SyncSourceResult>[
          const SyncSourceResult(
            source: 'courseWork',
            phase: SyncSourcePhase.success,
            succeededCourses: 1,
          ),
        ];
    issues = List<SyncIssue>.of(cannedIssues);
    lastSyncWarning = cannedWarning;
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
  Future<List<Assignment>> fetchAssignments() => fetchAssignmentsWithOptions();

  @override
  Future<Assignment?> fetchReturnedWork(Assignment target) async =>
      returnedWork;

  @override
  Future<Assignment?> fetchReturnedAccountExam(Assignment target) async {
    returnedAccountExamCalls++;
    return returnedAccountExam;
  }
}

class _CountingRepository extends LocalAssignmentRepository {
  _CountingRepository({super.backgroundReminderGateway, super.clock});

  int mergeAndSaveCalls = 0;
  int loadCourseworkStateCalls = 0;
  int loadJournalCalls = 0;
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
    loadCourseworkStateCalls++;
    await onBeforeLoadCourseworkState?.call();
    return super.loadCourseworkState(account, canCommit: canCommit);
  }

  @override
  Future<List<Assignment>> loadJournal() {
    loadJournalCalls++;
    return super.loadJournal();
  }
}

class _StubSyncMetadataRepository extends SharedPrefsSyncMetadataRepository {
  _StubSyncMetadataRepository({required super.repository});

  ExternalSyncTimestamps? externalTimestampsOverride;
  PersistedSyncReportReload? Function()? reloadPersistedReportOverride;
  Future<void> Function()? onLoadExternalTimestamps;
  Future<void> Function()? onReloadPersistedReport;
  bool failNonRunningReportSaves = false;
  int savedCancelledReports = 0;

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    if (failNonRunningReportSaves && report.phase != SyncPhase.running) {
      throw StateError('模拟最终报告写入失败');
    }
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
    if (reloadPersistedReportOverride != null) {
      return reloadPersistedReportOverride!();
    }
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

    test(
      'account-A sync/chapter error is cleared on logout and remains clear after switching to account-B',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneSync();
        addTearDown(() {
          h.sync.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('account-a');
        await h.repo.saveCourses(const <CourseRef>[
          CourseRef(courseId: '101', clazzId: '202', name: '甲账号机密高等数学'),
        ], account: 'account-a');
        await h.session.loginChaoxing(
          account: 'account-a',
          password: 'pw',
          agreementAccepted: true,
        );
        h.client.chapterHandlers['101:202'] = () async {
          throw StateError('甲账号专属章节鉴权失败');
        };

        expect(await h.sync.syncCourseChapters(), isFalse);
        expect(h.sync.errorMessage, contains('甲账号机密高等数学'));
        expect(
          h.sync.stateListenable.value.errorMessage,
          contains('甲账号专属章节鉴权失败'),
        );

        await h.session.logout();
        expect(h.sync.error, isNull);
        expect(h.sync.errorMessage, isNull);
        expect(h.sync.stateListenable.value.error, isNull);
        expect(h.sync.stateListenable.value.errorMessage, isNull);

        await h.session.loginChaoxing(
          account: 'account-b',
          password: 'pw',
          agreementAccepted: true,
        );
        expect(h.sync.error, isNull);
        expect(h.sync.stateListenable.value.error, isNull);
      },
    );

    test(
      'SyncStateSnapshot exposes unmodifiable SyncReport collections so subscribers cannot mutate persisted or future reports, and final report save failure sets typed SyncReportPersistFailedError',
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

        final rawReasonCodes = <String>['examPcSupplementUnavailable'];
        final rawSources = <SyncSourceResult>[
          SyncSourceResult(
            source: 'exam',
            phase: SyncSourcePhase.partial,
            succeededCourses: 2,
            failedCourses: 0,
            recordCount: 3,
            unconfirmedCount: 1,
            detailUnconfirmedCount: 0,
            reasonCodes: rawReasonCodes,
          ),
        ];
        h.client.cannedAssignments = <Assignment>[_homework('801')];
        h.client.cannedSourceResults = rawSources;
        h.client.cannedIssues = <SyncIssue>[
          const SyncIssue(SyncIssueKind.partial, '单门课程超时'),
        ];
        h.client.cannedWarning = '单门课程超时';
        SyncStateSnapshot? observedSnapshot;
        var sourceMutationBlocked = false;
        var reasonClearBlocked = false;
        var reasonAddBlocked = false;
        var issueClearBlocked = false;
        var issueAddBlocked = false;
        h.sync.stateListenable.addListener(() {
          final snap = h.sync.stateListenable.value;
          if (snap.syncReport.sourceResults.isNotEmpty &&
              snap.syncReport.issues.isNotEmpty) {
            observedSnapshot = snap;
            // Mutate caller's original input list before final disk persistence.
            rawReasonCodes
              ..clear()
              ..add('callerTampered');
            try {
              snap.syncReport.sourceResults.first.reasonCodes.clear();
            } on UnsupportedError {
              reasonClearBlocked = true;
            }
            try {
              snap.syncReport.sourceResults.first.reasonCodes.add(
                'subscriberTampered',
              );
            } on UnsupportedError {
              reasonAddBlocked = true;
            }
            try {
              snap.syncReport.sourceResults.clear();
            } on UnsupportedError {
              sourceMutationBlocked = true;
            }
            try {
              snap.syncReport.issues.clear();
            } on UnsupportedError {
              issueClearBlocked = true;
            }
            try {
              snap.syncReport.issues.add(
                const SyncIssue(SyncIssueKind.network, '篡改注入'),
              );
            } on UnsupportedError {
              issueAddBlocked = true;
            }
          }
        });

        await h.sync.syncAssignments();
        expect(observedSnapshot, isNotNull);
        expect(sourceMutationBlocked, isTrue);
        expect(reasonClearBlocked, isTrue);
        expect(reasonAddBlocked, isTrue);
        expect(issueClearBlocked, isTrue);
        expect(issueAddBlocked, isTrue);
        for (final src in <SyncSourceResult>[
          observedSnapshot!.syncReport.sourceResults.single,
          h.sync.syncReport.sourceResults.single,
          h.sync.lastSyncSourceResults.single,
        ]) {
          expect(src.source, 'exam');
          expect(src.phase, SyncSourcePhase.partial);
          expect(src.succeededCourses, 2);
          expect(src.failedCourses, 0);
          expect(src.recordCount, 3);
          expect(src.unconfirmedCount, 1);
          expect(src.detailUnconfirmedCount, 0);
          expect(src.reasonCodes, <String>['examPcSupplementUnavailable']);
          expect(src.isNormalDegradation, isTrue);
        }
        expect(observedSnapshot!.syncReport.issues, hasLength(1));
        expect(h.sync.syncReport.issues, hasLength(1));
        final diskReport = (await h.syncMeta.loadSyncMetadata(
          'student-1',
        )).report!;
        expect(diskReport.sourceResults, hasLength(1));
        final diskSource = diskReport.sourceResults.single;
        expect(diskSource.source, 'exam');
        // SyncSourceResult.fromJson normalizes partial + nonDegradingReasonCodes to success,
        // proving the persisted JSON kept the exact non-empty reasonCodes intact.
        expect(diskSource.phase, SyncSourcePhase.success);
        expect(diskSource.succeededCourses, 2);
        expect(diskSource.failedCourses, 0);
        expect(diskSource.recordCount, 3);
        expect(diskSource.unconfirmedCount, 1);
        expect(diskSource.detailUnconfirmedCount, 0);
        expect(diskSource.reasonCodes, <String>['examPcSupplementUnavailable']);
        expect(diskReport.issues, hasLength(1));

        // Typed SyncReportPersistFailedError on final report write failure.
        h.client.cannedSourceResults = null;
        h.client.cannedIssues = const <SyncIssue>[];
        h.client.cannedWarning = null;
        h.syncMeta.failNonRunningReportSaves = true;
        await h.sync.syncAssignments();
        expect(h.sync.error, const SyncReportPersistFailedError());
        expect(observedSnapshot!.syncReport.issues, hasLength(1));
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

          // Branch 6a: first timestamp read succeeds, second report reload hits checkpoint/owner mismatch (returns null) -> zero coursework/journal load or stale publish.
          final workerTime2 = DateTime.utc(2026, 12, 8, 11, 0);
          await h.repo.mergeAndSave(<Assignment>[
            _homework('501'),
            _homework('502'),
          ]);
          await h.syncMeta.saveSyncAttemptAt(workerTime2, account: 'student-1');
          await h.syncMeta.saveSyncDataAt(workerTime2, account: 'student-1');
          final courseworkCallsBefore6a = h.repo.loadCourseworkStateCalls;
          final journalCallsBefore6a = h.repo.loadJournalCalls;
          final attemptBefore6a = h.sync.lastSyncAttemptAt;
          final reportBefore6a = h.sync.syncReport;
          expect(attemptBefore6a?.isAtSameMomentAs(workerTime), isTrue);
          final observed6aSnapshots = <SyncStateSnapshot>[];
          void record6aSnapshots() {
            observed6aSnapshots.add(h.sync.stateListenable.value);
          }

          h.sync.stateListenable.addListener(record6aSnapshots);
          h.syncMeta.reloadPersistedReportOverride = () => null;
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          h.sync.stateListenable.removeListener(record6aSnapshots);
          expect(
            observed6aSnapshots.every(
              (s) =>
                  s.lastSyncAttemptAt == attemptBefore6a &&
                  s.syncReport == reportBefore6a,
            ),
            isTrue,
          );
          expect(h.repo.loadCourseworkStateCalls, courseworkCallsBefore6a);
          expect(h.repo.loadJournalCalls, journalCallsBefore6a);
          expect(h.sync.lastSyncAttemptAt, attemptBefore6a);
          expect(h.sync.assignments.map((a) => a.id), <String>[
            'cx:work:101:202:501',
          ]);
          h.syncMeta.reloadPersistedReportOverride = null;

          // Branch 6b: session rotates right at reloadPersistedSyncReport boundary while repository returns non-null old-session report -> neither written nor published.
          final staleReport = SyncReport(
            phase: SyncPhase.partial,
            attemptedAt: workerTime2,
            lastDataSuccessAt: workerTime2,
            issues: const <SyncIssue>[
              SyncIssue(SyncIssueKind.partial, '旧会话残留报告'),
            ],
          );
          final observedSnapshots = <SyncStateSnapshot>[];
          void recordSnapshots() {
            observedSnapshots.add(h.sync.stateListenable.value);
          }

          h.sync.stateListenable.addListener(recordSnapshots);
          Future<void>? logoutInFlight;
          h.syncMeta.reloadPersistedReportOverride = () {
            logoutInFlight = h.session.logout();
            return (
              report: staleReport,
              syncAttemptAt: workerTime2,
              serverBackoffUntil: workerTime2.add(const Duration(minutes: 30)),
            );
          };
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          await logoutInFlight;
          h.sync.stateListenable.removeListener(recordSnapshots);
          expect(
            observedSnapshots.any(
              (s) =>
                  (s.lastSyncAttemptAt?.isAtSameMomentAs(workerTime2) ??
                      false) ||
                  s.syncReport.issues.any((i) => i.message == '旧会话残留报告'),
            ),
            isFalse,
          );
          expect(h.sync.lastSyncAttemptAt, isNull);
          expect(h.sync.serverBackoffUntil, isNull);
          expect(h.sync.syncReport.phase, SyncPhase.idle);

          // Branch 6c: session rotates during loadCourseworkState after report reload succeeds -> aborts before reloadJournal.
          h.syncMeta.reloadPersistedReportOverride = null;
          await h.repo.activateAccount('student-1');
          await h.session.loginChaoxing(
            account: 'student-1',
            password: 'pw',
            agreementAccepted: true,
          );
          final workerTime3 = DateTime.utc(2026, 12, 8, 11, 30);
          await h.syncMeta.saveSyncAttemptAt(workerTime3, account: 'student-1');
          await h.syncMeta.saveSyncDataAt(workerTime3, account: 'student-1');
          final journalCallsBefore6c = h.repo.loadJournalCalls;
          Future<void>? logoutDuringCourseworkRead;
          h.repo.onBeforeLoadCourseworkState = () async {
            h.repo.onBeforeLoadCourseworkState = null;
            logoutDuringCourseworkRead = h.session.logout();
          };
          expect(await h.sync.reconcileExternalSyncState(), isFalse);
          expect(h.repo.loadJournalCalls, journalCallsBefore6c);
          await logoutDuringCourseworkRead;
          expect(h.sync.assignments, isEmpty);
          expect(h.sync.lastSyncAttemptAt, isNull);
          expect(h.sync.syncReport.phase, SyncPhase.idle);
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

    test(
      'routes account exam return check to fetchReturnedAccountExam and keeps noticeOnly on fetchAssignments',
      () async {
        TestStorageSeeder.empty();
        final h = _assembleStandaloneSync();
        addTearDown(() {
          h.sync.dispose();
          h.session.dispose();
          h.queue.dispose();
        });
        await h.repo.activateAccount('student-1');
        final accountExam = ChaoxingExamParser.make(
          id: '9001',
          title: '账号统考',
          status: 'pending',
          stateText: '未开始',
          now: DateTime.utc(2026, 12, 8, 8),
        );
        final noticeExam = Assignment(
          id: 'cx:examNotice:inbox:n-9002',
          courseName: '考试通知',
          title: '统考通知',
          deadlineAt: DateTime.utc(2026, 12, 20),
          requirementsText: '',
          status: 'unknown',
          lastSyncedAt: DateTime.utc(2026, 12, 8, 8),
          source: AssignmentSource.exam,
          exam: const ExamInfo(
            examId: 'n-9002',
            lifecycle: 'scheduled',
            noticeOnly: true,
          ),
        );
        await h.repo.mergeAndSave(<Assignment>[accountExam, noticeExam]);
        await h.session.restoreSession();

        h.client.returnedAccountExam = accountExam.copyWith(
          status: 'submitted',
          completedAt: DateTime.utc(2026, 12, 8, 10),
          lastSyncedAt: DateTime.utc(2026, 12, 8, 10),
        );
        h.sync.beginAssignmentVisit(accountExam.id);
        h.sync.markAssignmentVisitLeftApp();
        await h.sync.checkReturnedAssignment();
        expect(h.client.returnedAccountExamCalls, 1);
        expect(h.client.fetchCalls, 0);
        expect(
          h.sync.consumeReturnCheckConfirmation()?.assignmentId,
          accountExam.id,
        );

        h.client.cannedAssignments = <Assignment>[noticeExam];
        h.sync.beginAssignmentVisit(noticeExam.id);
        h.sync.markAssignmentVisitLeftApp();
        await h.sync.checkReturnedAssignment();
        expect(h.client.returnedAccountExamCalls, 1);
        expect(h.client.fetchCalls, 1);
      },
    );
  });
}
