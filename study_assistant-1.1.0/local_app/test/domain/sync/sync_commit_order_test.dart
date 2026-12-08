import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

import '../../support/test_assembler.dart';

Assignment _sampleHomework({
  String id = 'cx:work:101:202:303',
  String title = '高等数学作业一',
}) => Assignment(
  id: id,
  courseName: '高等数学',
  title: title,
  deadlineAt: DateTime.utc(2026, 12, 20, 12),
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: DateTime.utc(2026, 12, 8, 2),
);

class _OrderRecordingRepository extends LocalAssignmentRepository {
  _OrderRecordingRepository({
    required this.trace,
    required super.backgroundReminderGateway,
    required super.clock,
  });

  final List<String> trace;

  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('repo.mergeAndSave');
    return super.mergeAndSave(
      incoming,
      completeSync: completeSync,
      canCommit: canCommit,
    );
  }

  @override
  Future<void> saveSyncWatermarks(
    SyncWatermarkState state,
    String account, {
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('repo.saveSyncWatermarks');
    await super.saveSyncWatermarks(state, account, canCommit: canCommit);
  }

  @override
  Future<List<Assignment>> loadJournal() async {
    trace.add('repo.loadJournal');
    return super.loadJournal();
  }
}

class _OrderRecordingSyncMetadataRepository
    extends SharedPrefsSyncMetadataRepository {
  _OrderRecordingSyncMetadataRepository({
    required super.repository,
    required this.trace,
  });

  final List<String> trace;
  bool failNonRunningReportSaves = false;

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    if (failNonRunningReportSaves && report.phase != SyncPhase.running) {
      trace.add('syncMeta.saveSyncReport:${report.phase.name}:fail');
      throw StateError('模拟最终同步报告写入失败');
    }
    trace.add('syncMeta.saveSyncReport:${report.phase.name}');
    await super.saveSyncReport(report, account: account, canCommit: canCommit);
  }

  @override
  Future<bool> saveSyncAttemptAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('syncMeta.saveSyncAttemptAt');
    return super.saveSyncAttemptAt(at, account: account, canCommit: canCommit);
  }

  @override
  Future<bool> saveSyncDataAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('syncMeta.saveSyncDataAt');
    return super.saveSyncDataAt(at, account: account, canCommit: canCommit);
  }

  @override
  Future<({List<AssignmentChange> all, List<AssignmentChange> delta})>
  recordAndLoadAssignmentChanges(
    List<Assignment> previous,
    List<Assignment> current,
    Set<String> observedIds, {
    String? account,
    bool completeSync = true,
    DateTime? at,
    DateTime Function()? clock,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('syncMeta.recordAndLoadAssignmentChanges');
    return super.recordAndLoadAssignmentChanges(
      previous,
      current,
      observedIds,
      account: account,
      completeSync: completeSync,
      at: at,
      clock: clock,
      canCommit: canCommit,
    );
  }
}

class _OrderRecordingGateway extends FakeBackgroundReminderGateway {
  _OrderRecordingGateway({required this.trace}) : super(available: true);

  final List<String> trace;

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    trace.add('gateway.markPendingUpdate');
    await super.markPendingUpdate(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
    );
  }

  @override
  Future<ReminderPlanApplyResult> applyPlan({
    required String accountHash,
    required int sessionEpoch,
    required AssignmentReminderPlan plan,
    required DateTime completedAt,
    required String? failure,
    required bool syncCompleted,
    required int expectedMutationVersion,
  }) async {
    trace.add('gateway.applyPlan');
    return super.applyPlan(
      accountHash: accountHash,
      sessionEpoch: sessionEpoch,
      plan: plan,
      completedAt: completedAt,
      failure: failure,
      syncCompleted: syncCompleted,
      expectedMutationVersion: expectedMutationVersion,
    );
  }
}

class _CleanSyncWithWatermarksClient extends ChaoxingLocalClient {
  _CleanSyncWithWatermarksClient({super.clock});

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true, displayName: '张同学');

  @override
  SyncWatermarkState get syncWatermarkUpdates =>
      SyncWatermarkState(<String, CourseSyncWatermark>{
        '101:202': CourseSyncWatermark(
          lastSyncedAtUtc: DateTime.utc(2026, 12, 8, 2),
          workListEntries: <String, String>{'cx:work:101:202:303': 'a' * 64},
          cachedDetails: const <String, String>{},
        ),
      });

  @override
  Future<List<Assignment>> fetchAssignmentsWithOptions({
    bool collectCourseNotices = false,
    bool enableTaskEngineProbe = false,
    bool preferIncrementalDetails = false,
    SyncWatermarkState watermarks = const SyncWatermarkState.empty(),
  }) async {
    sourceResults = const <SyncSourceResult>[
      SyncSourceResult(
        source: 'courseWork',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
      SyncSourceResult(
        source: 'exam',
        phase: SyncSourcePhase.success,
        succeededCourses: 1,
      ),
    ];
    issues = const <SyncIssue>[];
    lastSyncWarning = null;
    return <Assignment>[_sampleHomework()];
  }
}

void main() {
  group('Sync commit order contract (Ruling P3-3)', () {
    test(
      'Fixture 1 (normal success): persists running report, then markPendingUpdate -> mergeAndSave -> watermarks/timestamps -> saveSyncReport(success) strictly before loadJournal and applyPlan',
      () async {
        TestStorageSeeder.empty();
        var now = DateTime.utc(2026, 12, 8, 2, 0);
        DateTime clock() => now;

        final trace = <String>[];
        final gateway = _OrderRecordingGateway(trace: trace);
        final repo = _OrderRecordingRepository(
          trace: trace,
          backgroundReminderGateway: gateway,
          clock: clock,
        );
        await repo.activateAccount('student-1');
        final syncMeta = _OrderRecordingSyncMetadataRepository(
          repository: repo,
          trace: trace,
        );
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          repository: repo,
          syncMetadata: syncMeta,
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          chaoxingClient: _CleanSyncWithWatermarksClient(clock: clock),
          clock: clock,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        trace.clear();
        now = DateTime.utc(2026, 12, 8, 2, 5);
        await store.sync.syncAssignments();

        expect(store.sync.syncReport.phase, SyncPhase.success);
        expect(store.sync.operationError, isNull);
        expect(store.home.assignments.map((a) => a.id), <String>[
          'cx:work:101:202:303',
        ]);

        final runningReportIdx = trace.indexOf(
          'syncMeta.saveSyncReport:running',
        );
        final attemptAtIdx = trace.indexOf('syncMeta.saveSyncAttemptAt');
        final markPendingIdx = trace.indexOf('gateway.markPendingUpdate');
        final mergeAndSaveIdx = trace.indexOf('repo.mergeAndSave');
        final saveDataAtIdx = trace.indexOf('syncMeta.saveSyncDataAt');
        final saveWatermarksIdx = trace.indexOf('repo.saveSyncWatermarks');
        final firstSuccessReportIdx = trace.indexOf(
          'syncMeta.saveSyncReport:success',
        );
        final reloadLoadJournalIdx = trace.indexOf(
          'repo.loadJournal',
          mergeAndSaveIdx,
        );
        final applyPlanIdx = trace.indexOf(
          'gateway.applyPlan',
          mergeAndSaveIdx,
        );
        final recordChangesIdx = trace.indexOf(
          'syncMeta.recordAndLoadAssignmentChanges',
        );

        expect(runningReportIdx, isNonNegative);
        expect(attemptAtIdx, greaterThan(runningReportIdx));
        expect(markPendingIdx, greaterThan(attemptAtIdx));
        expect(mergeAndSaveIdx, greaterThan(markPendingIdx));
        expect(saveDataAtIdx, greaterThan(mergeAndSaveIdx));
        expect(saveWatermarksIdx, greaterThan(saveDataAtIdx));
        expect(firstSuccessReportIdx, greaterThan(saveWatermarksIdx));
        expect(reloadLoadJournalIdx, greaterThan(firstSuccessReportIdx));
        expect(applyPlanIdx, greaterThan(reloadLoadJournalIdx));
        expect(recordChangesIdx, greaterThan(applyPlanIdx));
      },
    );

    test(
      'Fixture 2 (final report write fails): running report succeeds, final report write throws, same round degrades in-memory report to SyncPhase.partial and still reloads journal + applies native plan',
      () async {
        TestStorageSeeder.empty();
        var now = DateTime.utc(2026, 12, 8, 3, 0);
        DateTime clock() => now;

        final trace = <String>[];
        final gateway = _OrderRecordingGateway(trace: trace);
        final repo = _OrderRecordingRepository(
          trace: trace,
          backgroundReminderGateway: gateway,
          clock: clock,
        );
        await repo.activateAccount('student-1');
        final syncMeta = _OrderRecordingSyncMetadataRepository(
          repository: repo,
          trace: trace,
        );
        final store = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          repository: repo,
          syncMetadata: syncMeta,
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          chaoxingClient: _CleanSyncWithWatermarksClient(clock: clock),
          clock: clock,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        trace.clear();
        syncMeta.failNonRunningReportSaves = true;
        now = DateTime.utc(2026, 12, 8, 3, 5);
        await store.sync.syncAssignments();

        expect(store.sync.syncReport.phase, SyncPhase.partial);
        expect(
          store.sync.syncReport.issues.any(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.message == '作业数据已保存，但同步结果记录未能保存；请重新同步核对',
          ),
          isTrue,
        );
        expect(store.sync.operationError, '作业数据已保存，但同步结果记录未能保存；请重新同步核对');
        expect(store.home.assignments.map((a) => a.id), <String>[
          'cx:work:101:202:303',
        ]);

        final runningIdx = trace.indexOf('syncMeta.saveSyncReport:running');
        final mergeIdx = trace.indexOf('repo.mergeAndSave');
        final failFinalReportIdx = trace.indexOf(
          'syncMeta.saveSyncReport:success:fail',
        );
        final reloadIdx = trace.indexOf('repo.loadJournal', failFinalReportIdx);
        final applyPlanIdx = trace.indexOf(
          'gateway.applyPlan',
          failFinalReportIdx,
        );

        expect(runningIdx, isNonNegative);
        expect(mergeIdx, greaterThan(runningIdx));
        expect(failFinalReportIdx, greaterThan(mergeIdx));
        expect(reloadIdx, greaterThan(failFinalReportIdx));
        expect(applyPlanIdx, greaterThan(reloadIdx));
      },
    );

    test(
      'Fixture 3 (restart reading stale report): cold restore after interrupted final report save reconciles stale persisted report to SyncPhase.partial and persists repair',
      () async {
        TestStorageSeeder.empty();
        var now = DateTime.utc(2026, 12, 8, 4, 0);
        DateTime clock() => now;

        final firstTrace = <String>[];
        final firstGateway = _OrderRecordingGateway(trace: firstTrace);
        final firstRepo = _OrderRecordingRepository(
          trace: firstTrace,
          backgroundReminderGateway: firstGateway,
          clock: clock,
        );
        await firstRepo.activateAccount('student-1');
        final firstSyncMeta = _OrderRecordingSyncMetadataRepository(
          repository: firstRepo,
          trace: firstTrace,
        );
        final firstStore = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          repository: firstRepo,
          syncMetadata: firstSyncMeta,
          backgroundReminderGateway: firstGateway,
          nativeReminderDeliveryEnabled: true,
          chaoxingClient: _CleanSyncWithWatermarksClient(clock: clock),
          clock: clock,
        );
        await firstStore.restoreSession();

        // Simulate crash/failure on final report persistence after durable homework & syncDataAt commit.
        firstSyncMeta.failNonRunningReportSaves = true;
        now = DateTime.utc(2026, 12, 8, 4, 10);
        await firstStore.sync.syncAssignments();
        firstStore.dispose();

        // Verify disk actually holds the stale 'running' report prior to cold restart.
        final diskBeforeRestart = await SharedPrefsSyncMetadataRepository(
          repository: LocalAssignmentRepository(clock: clock),
        ).loadSyncMetadata('student-1');
        expect(diskBeforeRestart.rawReportPhase, 'running');
        expect(diskBeforeRestart.rawSyncDataAt, isNotNull);

        // Cold restart a fresh store instance reading the same persisted SharedPreferences.
        final restartTrace = <String>[];
        final restartGateway = _OrderRecordingGateway(trace: restartTrace);
        final restartRepo = _OrderRecordingRepository(
          trace: restartTrace,
          backgroundReminderGateway: restartGateway,
          clock: clock,
        );
        final restartSyncMeta = _OrderRecordingSyncMetadataRepository(
          repository: restartRepo,
          trace: restartTrace,
        );
        final restartedStore = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          repository: restartRepo,
          syncMetadata: restartSyncMeta,
          backgroundReminderGateway: restartGateway,
          nativeReminderDeliveryEnabled: true,
          chaoxingClient: _CleanSyncWithWatermarksClient(clock: clock),
          clock: clock,
        );
        addTearDown(restartedStore.dispose);

        now = DateTime.utc(2026, 12, 8, 4, 15);
        await restartedStore.restoreSession();

        expect(restartedStore.home.assignments.map((a) => a.id), <String>[
          'cx:work:101:202:303',
        ]);
        expect(restartedStore.sync.syncReport.phase, SyncPhase.partial);
        expect(
          restartedStore.sync.syncReport.issues.any(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.message == '上次同步已写入作业数据，但在保存最终同步报告前中断；请重新同步核对',
          ),
          isTrue,
        );
        expect(restartTrace, contains('syncMeta.saveSyncReport:partial'));

        final diskAfterRestart = await restartSyncMeta.loadSyncMetadata(
          'student-1',
        );
        expect(diskAfterRestart.rawReportPhase, 'partial');
      },
    );

    test(
      'Fixture 3b (restart reading stale previous-round success report): cold restore reconciles stale success report to SyncPhase.partial when syncDataAt advanced past attemptedAt',
      () async {
        TestStorageSeeder.empty();
        final t1 = DateTime.utc(2026, 12, 8, 5, 0);
        final t2 = DateTime.utc(2026, 12, 8, 5, 10);
        var now = t1;
        DateTime clock() => now;

        final setupRepo = LocalAssignmentRepository(clock: clock);
        await setupRepo.activateAccount('student-1');
        final setupMeta = SharedPrefsSyncMetadataRepository(
          repository: setupRepo,
        );
        await setupRepo.mergeAndSave(<Assignment>[_sampleHomework()]);
        await setupMeta.saveSyncAttemptAt(t1, account: 'student-1');
        await setupMeta.saveSyncDataAt(t1, account: 'student-1');
        await setupMeta.saveSyncReport(
          SyncReport(
            phase: SyncPhase.success,
            attemptedAt: t1,
            lastDataSuccessAt: t1,
            lastCurrentSuccessAt: t1,
            lastFullSuccessAt: t1,
          ),
          account: 'student-1',
        );

        // Newer sync round commits homework + syncDataAt at t2 > t1, then crashes before updating sync_report_v1.
        now = t2;
        await setupRepo.mergeAndSave(<Assignment>[
          _sampleHomework(),
          _sampleHomework(id: 'cx:work:101:202:304', title: '高等数学作业二'),
        ]);
        await setupMeta.saveSyncDataAt(t2, account: 'student-1');

        final preRestart = await setupMeta.loadSyncMetadata('student-1');
        expect(preRestart.rawReportPhase, 'success');

        final trace = <String>[];
        final gateway = _OrderRecordingGateway(trace: trace);
        final repo = _OrderRecordingRepository(
          trace: trace,
          backgroundReminderGateway: gateway,
          clock: clock,
        );
        final syncMeta = _OrderRecordingSyncMetadataRepository(
          repository: repo,
          trace: trace,
        );
        final restartedStore = JournalTestHarness.createControllers(
          sessionStore: FakeSecureSessionStore(
            account: 'student-1',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          repository: repo,
          syncMetadata: syncMeta,
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          chaoxingClient: _CleanSyncWithWatermarksClient(clock: clock),
          clock: clock,
        );
        addTearDown(restartedStore.dispose);
        await restartedStore.restoreSession();

        expect(restartedStore.sync.syncReport.phase, SyncPhase.partial);
        expect(
          restartedStore.sync.syncReport.issues.any(
            (issue) =>
                issue.kind == SyncIssueKind.storage &&
                issue.message == '上次同步已写入作业数据，但在保存最终同步报告前中断；请重新同步核对',
          ),
          isTrue,
        );
        expect(trace, contains('syncMeta.saveSyncReport:partial'));
      },
    );
  });
}
