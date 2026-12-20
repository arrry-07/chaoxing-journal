import 'dart:async';

import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shared_prefs_sync_metadata_repository.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';

import '../../support/test_assembler.dart';

Assignment _baselineAssignment() => Assignment(
  id: 'cx:work:101:202:303',
  courseName: '高等数学',
  title: '同步基线作业',
  deadlineAt: DateTime.utc(2026, 12, 25, 12),
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: DateTime.utc(2026, 12, 8, 2),
);

class _BehaviorTrace {
  final events = <String>[];

  void add(String event) => events.add(event);

  int indexOf(String event, [int start = 0]) => events.indexOf(event, start);

  int requireIndex(String event, [int start = 0]) {
    final index = indexOf(event, start);
    expect(index, isNonNegative, reason: 'Missing event: $event\n$events');
    return index;
  }

  void requireAfter(String earlier, String later) {
    expect(requireIndex(later), greaterThan(requireIndex(earlier)));
  }
}

class _BehaviorClient extends ChaoxingLocalClient {
  _BehaviorClient({required this.trace});

  final _BehaviorTrace trace;
  Completer<void>? requestStarted;
  Completer<List<Assignment>>? releaseRequest;
  List<Assignment> result = <Assignment>[_baselineAssignment()];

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
    trace.add('request.start');
    requestStarted?.complete();
    final release = releaseRequest;
    final rows = release == null ? result : await release.future;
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
    trace.add('request.finish');
    return rows;
  }
}

class _BehaviorRepository extends LocalAssignmentRepository {
  _BehaviorRepository({required this.trace, super.backgroundReminderGateway})
    : super(clock: () => DateTime.utc(2026, 12, 8, 10));

  final _BehaviorTrace trace;

  @override
  Future<List<Assignment>> mergeAndSave(
    List<Assignment> incoming, {
    bool completeSync = true,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('storage.mergeAndSave');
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
    trace.add('storage.saveSyncWatermarks');
    await super.saveSyncWatermarks(state, account, canCommit: canCommit);
  }

  @override
  Future<List<Assignment>> loadJournal() async {
    trace.add('storage.loadJournal');
    return super.loadJournal();
  }
}

class _BehaviorMetadata extends SharedPrefsSyncMetadataRepository {
  _BehaviorMetadata({required super.repository, required this.trace});

  final _BehaviorTrace trace;

  @override
  Future<void> saveSyncReport(
    SyncReport report, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('storage.report:${report.phase.name}');
    await super.saveSyncReport(report, account: account, canCommit: canCommit);
  }

  @override
  Future<bool> saveSyncAttemptAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('storage.attempt');
    return super.saveSyncAttemptAt(at, account: account, canCommit: canCommit);
  }

  @override
  Future<bool> saveSyncDataAt(
    DateTime at, {
    String? account,
    Future<bool> Function()? canCommit,
  }) async {
    trace.add('storage.data');
    return super.saveSyncDataAt(at, account: account, canCommit: canCommit);
  }
}

class _BehaviorGateway extends FakeBackgroundReminderGateway {
  _BehaviorGateway({required this.trace}) : super(available: true);

  final _BehaviorTrace trace;

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    trace.add('reminder.markPending');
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
    trace.add('reminder.applyPlan');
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

class _BehaviorFixture {
  _BehaviorFixture({
    required this.trace,
    required this.store,
    required this.client,
    required this.removeStateListener,
  });

  final _BehaviorTrace trace;
  final JournalControllers store;
  final _BehaviorClient client;
  final void Function() removeStateListener;
}

Future<_BehaviorFixture> _createBehaviorFixture() async {
  TestStorageSeeder.empty();
  final trace = _BehaviorTrace();
  final gateway = _BehaviorGateway(trace: trace);
  final repository = _BehaviorRepository(
    trace: trace,
    backgroundReminderGateway: gateway,
  );
  await repository.activateAccount('student-1');
  final metadata = _BehaviorMetadata(repository: repository, trace: trace);
  final client = _BehaviorClient(trace: trace);
  final store = JournalTestHarness.createControllers(
    sessionStore: FakeSecureSessionStore(account: 'student-1', password: 'pw'),
    notificationService: FakeNotificationService(
      legacyAssignmentMigrationComplete: true,
    ),
    repository: repository,
    syncMetadata: metadata,
    backgroundReminderGateway: gateway,
    nativeReminderDeliveryEnabled: true,
    chaoxingClient: client,
    clock: () => DateTime.utc(2026, 12, 8, 10),
  );
  await store.restoreSession();
  trace.events.clear();

  String? lastState;
  void stateListener() {
    final snapshot = store.syncController.stateListenable.value;
    final marker =
        'state:${snapshot.syncReport.phase.name}:busy=${snapshot.isSyncing}';
    if (marker != lastState) {
      lastState = marker;
      trace.add(marker);
    }
  }

  store.syncController.stateListenable.addListener(stateListener);
  return _BehaviorFixture(
    trace: trace,
    store: store,
    client: client,
    removeStateListener: () =>
        store.syncController.stateListenable.removeListener(stateListener),
  );
}

void main() {
  group('SyncController deterministic behavior matrix', () {
    test(
      'successful sync orders request, state, storage and reminder seams',
      () async {
        final fixture = await _createBehaviorFixture();
        addTearDown(() {
          fixture.removeStateListener();
          fixture.store.dispose();
        });

        await fixture.store.sync.syncAssignments();
        final trace = fixture.trace;

        trace.requireAfter('state:running:busy=true', 'request.start');
        trace.requireAfter('request.start', 'request.finish');
        trace.requireAfter('request.finish', 'storage.mergeAndSave');
        trace.requireAfter('reminder.markPending', 'storage.mergeAndSave');
        trace.requireAfter('storage.mergeAndSave', 'storage.data');
        trace.requireAfter('storage.data', 'storage.report:success');
        trace.requireAfter('storage.report:success', 'storage.loadJournal');
        trace.requireAfter('storage.loadJournal', 'reminder.applyPlan');
        trace.requireAfter('reminder.applyPlan', 'state:success:busy=false');
        expect(
          fixture.store.syncController.syncReport.phase,
          SyncPhase.success,
        );
        expect(fixture.store.syncController.assignments, hasLength(1));
      },
    );

    test(
      'same-account cancellation rejects a late response before durable writes',
      () async {
        final fixture = await _createBehaviorFixture();
        addTearDown(() {
          fixture.removeStateListener();
          fixture.store.dispose();
        });
        fixture.client.requestStarted = Completer<void>();
        fixture.client.releaseRequest = Completer<List<Assignment>>();

        final syncFuture = fixture.store.sync.syncAssignments();
        await fixture.client.requestStarted!.future;
        fixture.trace.add('test.cancel');
        fixture.store.sync.cancelSynchronization();
        fixture.client.releaseRequest!.complete(<Assignment>[
          _baselineAssignment(),
        ]);
        await syncFuture;
        final trace = fixture.trace;

        trace.requireAfter('request.start', 'test.cancel');
        trace.requireAfter('test.cancel', 'request.finish');
        expect(trace.events, isNot(contains('storage.mergeAndSave')));
        expect(trace.events, isNot(contains('reminder.applyPlan')));
        expect(trace.events, contains('storage.report:cancelled'));
        expect(
          fixture.store.syncController.syncReport.phase,
          SyncPhase.cancelled,
        );
        expect(fixture.store.syncController.assignments, isEmpty);
      },
    );
  });
}
