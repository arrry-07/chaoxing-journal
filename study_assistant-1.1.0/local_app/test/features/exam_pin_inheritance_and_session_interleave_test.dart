import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/background_reminder_gateway.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

Assignment _examNotice({
  String id = '801',
  String? relatedExamId = '3',
  String courseId = '1',
  String clazzId = '2',
  String title = '期末考试',
  DateTime? now,
}) => Assignment(
  id: 'cx:examNotice:inbox:$id',
  source: AssignmentSource.exam,
  courseName: '计算机网络',
  title: title,
  deadlineAt: null,
  requirementsText: '',
  status: 'unknown',
  submitUrl: 'https://notice.chaoxing.com/pc/notice/myNotice',
  lastSyncedAt: now ?? DateTime.utc(2026, 11, 21),
  exam: ExamInfo(
    examId: id,
    relatedExamId: relatedExamId,
    courseId: courseId,
    clazzId: clazzId,
    lifecycle: 'unknown',
    noticeOnly: true,
  ),
);

Assignment _formalExam({
  String examId = '3',
  String courseId = '1',
  String clazzId = '2',
  String title = '期末考试',
  String lifecycle = 'scheduled',
  DateTime? startAt,
  DateTime? endAt,
  DateTime? now,
}) {
  final start = startAt ?? DateTime.utc(2026, 12, 10, 1);
  final end = endAt ?? start.add(const Duration(hours: 2));
  return Assignment(
    id: 'cx:exam:$courseId:$clazzId:$examId',
    source: AssignmentSource.exam,
    courseName: '计算机网络',
    title: title,
    deadlineAt: null,
    requirementsText: '',
    status: 'pending',
    submitUrl: Uri.https(
      'mooc1-api.chaoxing.com',
      '/phone/moocAnalysis/examList',
      {'courseId': courseId, 'classId': clazzId},
    ).toString(),
    lastSyncedAt: now ?? DateTime.utc(2026, 11, 21),
    exam: ExamInfo(
      examId: examId,
      courseId: courseId,
      clazzId: clazzId,
      startAt: start,
      endAt: end,
      startTrusted: true,
      endTrusted: true,
      durationMinutes: 120,
      location: 'A-101',
      lifecycle: lifecycle,
      noticeOnly: false,
    ),
  );
}

Assignment _work(
  String id, {
  String title = '日常作业',
  String status = 'pending',
  DateTime? deadlineAt,
  DateTime? syncedAt,
}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: '高等数学',
  title: title,
  deadlineAt: deadlineAt,
  requirementsText: '',
  status: status,
  lastSyncedAt: syncedAt ?? DateTime.utc(2026, 11, 21),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('zh_CN'));
  setUp(() {
    TestStorageSeeder.empty();
  });

  testWidgets(
    'pinned exam notice inherits to replacing formal exam and unpins cleanly',
    (tester) async {
      const account = 'student-a';
      final now = DateTime.now();
      final notice = _examNotice(now: now);
      final formal = _formalExam(
        startAt: now.add(const Duration(days: 5)),
        now: now,
      );
      final earlierWork = _work(
        '91',
        title: '较早截止作业',
        deadlineAt: now.add(const Duration(days: 1)),
        syncedAt: now,
      );
      final client = _QueuedClient([
        [notice, earlierWork],
        [formal, notice, earlierWork],
      ]);
      final repository = LocalAssignmentRepository();
      final store = JournalTestHarness.createStore(
        sessionStore: _MemorySessionStore(account: account, password: 'pw'),
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: _RecordingWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);
      await store.restoreSession();
      await store.syncAssignments();
      expect(await store.togglePin(notice), isTrue);
      expect(store.isPinned(notice), isTrue);
      expect(await repository.loadPinnedIds(account), {'exam:1:2:3'});

      await store.syncAssignments();

      expect(
        store.visibleAssignments.where((a) => a.isExam).single.id,
        formal.id,
      );
      expect(store.isPinned(formal), isTrue);
      expect(store.canTogglePin(formal), isTrue);
      expect(await repository.loadPinnedIds(account), {'exam:1:2:3'});

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: Scaffold(body: AssignmentListScreen(store: store)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final cards = tester
          .widgetList<AssignmentCard>(find.byType(AssignmentCard))
          .toList();
      expect(find.text('置顶'), findsOneWidget);
      expect(cards.first.assignment.id, formal.id);

      expect(await store.togglePin(formal), isTrue);
      expect(store.isPinned(formal), isFalse);
      expect(store.isPinned(notice), isFalse);
      expect(await repository.loadPinnedIds(account), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'legacy notice id pin migrates on restore and unpins without residue',
    () async {
      const account = 'student-legacy';
      final now = DateTime.now();
      final notice = _examNotice(now: now);
      final formal = _formalExam(
        startAt: now.add(const Duration(days: 3)),
        now: now,
      );
      final repository = LocalAssignmentRepository();
      await repository.activateAccount(account);
      await repository.mergeAndSave([notice, formal], completeSync: true);
      await repository.savePinnedIds({notice.id}, account);

      final store = JournalTestHarness.createStore(
        sessionStore: _MemorySessionStore(account: account, password: 'pw'),
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: _RecordingWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: _QueuedClient([
          [notice, formal],
        ]),
        clock: () => now,
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      expect(store.isPinned(formal), isTrue);
      expect(store.isPinned(notice), isTrue);
      expect(await repository.loadPinnedIds(account), {'exam:1:2:3'});

      expect(await store.togglePin(formal), isTrue);
      expect(store.isPinned(formal), isFalse);
      expect(store.isPinned(notice), isFalse);
      expect(await repository.loadPinnedIds(account), isEmpty);
    },
  );

  test(
    'unlinked exam notice never inherits and ended formal exam prunes pin',
    () async {
      const account = 'student-edge';
      final now = DateTime.now();
      final unlinkedNotice = _examNotice(
        id: '899',
        relatedExamId: null,
        now: now,
      );
      final linkedNotice = _examNotice(id: '801', relatedExamId: '3', now: now);
      final formal = _formalExam(
        startAt: now.add(const Duration(days: 4)),
        now: now,
      );
      final endedFormal = _formalExam(
        lifecycle: 'ended',
        startAt: now.subtract(const Duration(hours: 3)),
        endAt: now.subtract(const Duration(hours: 1)),
        now: now,
      );
      final client = _QueuedClient([
        [unlinkedNotice, linkedNotice],
        [unlinkedNotice, linkedNotice, formal],
        [endedFormal, linkedNotice],
      ]);
      final repository = LocalAssignmentRepository();
      final store = JournalTestHarness.createStore(
        sessionStore: _MemorySessionStore(account: account, password: 'pw'),
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: _RecordingWidgetSnapshotService(),
        repository: repository,
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      await store.syncAssignments();
      expect(await store.togglePin(unlinkedNotice), isTrue);
      expect(await store.togglePin(linkedNotice), isTrue);

      await store.syncAssignments();
      expect(store.isPinned(formal), isTrue);
      expect(store.isPinned(unlinkedNotice), isTrue);

      // Clear linked pin first, verify unlinked notice pin does NOT pin formal exam.
      expect(await store.togglePin(formal), isTrue);
      expect(store.isPinned(formal), isFalse);
      expect(store.isPinned(unlinkedNotice), isTrue);

      // Re-pin linked formal exam, then let formal exam end -> pin auto-pruned.
      expect(await store.togglePin(formal), isTrue);
      expect(store.isPinned(formal), isTrue);
      await store.syncAssignments();
      expect(store.isPinned(formal), isFalse);
      expect(store.isPinned(linkedNotice), isFalse);
      expect(await repository.loadPinnedIds(account), {unlinkedNotice.id});
    },
  );

  test(
    'queued pin and hide are safely dropped across logout and account switch',
    () async {
      Future<void> verifyInterleave({required bool switchAccount}) async {
        TestStorageSeeder.empty();
        final now = DateTime.now();
        final work = _work(
          '11',
          title: '账号A作业',
          deadlineAt: now.add(const Duration(days: 2)),
          syncedAt: now,
        );
        final syncGate = Completer<List<Assignment>>();
        final syncStarted = Completer<void>();
        final client = _GatedClient(
          syncGate: syncGate,
          syncStarted: syncStarted,
          afterGateQueue: [
            if (switchAccount) [_work('22', title: '账号B作业', syncedAt: now)],
          ],
        );
        final gateway = _TestGateway();
        final repository = LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        );
        final store = JournalTestHarness.createStore(
          sessionStore: _MemorySessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: _RecordingWidgetSnapshotService(),
          repository: repository,
          chaoxingClient: client,
          backgroundReminderGateway: gateway,
          nativeReminderDeliveryEnabled: true,
          clock: () => now,
        );
        addTearDown(store.dispose);

        await repository.activateAccount('student-a');
        await repository.mergeAndSave([work], completeSync: true);
        await store.restoreSession();

        final syncFuture = store.syncAssignments();
        await syncStarted.future;

        final pinFuture = store.togglePin(work);
        final hideFuture = store.hideAssignment(work.id);

        final terminalFuture = switchAccount
            ? store.loginChaoxing(
                account: 'student-b',
                password: 'pw-b',
                agreementAccepted: true,
              )
            : store.logout();

        syncGate.complete([work]);
        final pinSaved = await pinFuture;
        final hideSaved = await hideFuture;
        await syncFuture;
        await terminalFuture;

        expect(pinSaved, isFalse);
        expect(hideSaved, isFalse);
        expect(store.error, isNull);

        if (switchAccount) {
          expect(store.isAuthenticated, isTrue);
          expect(store.account, 'student-b');
          expect(await repository.loadPinnedIds('student-b'), isEmpty);
          expect(await repository.loadHiddenAssignments(), isEmpty);

          await repository.activateAccount('student-a');
          expect(await repository.loadPinnedIds('student-a'), isEmpty);
          expect(await repository.loadHiddenAssignments(), isEmpty);
        } else {
          expect(store.isAuthenticated, isFalse);
          expect(store.isPinned(work), isFalse);
          final prefs = await SharedPreferences.getInstance();
          await prefs.reload();
          expect(prefs.getStringList('pinned_assignment_ids_v1'), isNull);
          expect(prefs.getString('journal_account_owner'), isNull);
        }
      }

      await verifyInterleave(switchAccount: false);
      await verifyInterleave(switchAccount: true);
    },
  );

  test(
    'throttled home progress preview timer discards stale callbacks across logout and switch',
    () async {
      Future<void> verifyProgress({required bool switchAccount}) async {
        TestStorageSeeder.empty();
        final now = DateTime.now();
        final previewA1 = _work(
          '101',
          title: '账号A流式条目1',
          deadlineAt: now.add(const Duration(days: 1)),
          syncedAt: now,
        );
        final previewA2 = _work(
          '102',
          title: '账号A流式条目2',
          deadlineAt: now.add(const Duration(days: 2)),
          syncedAt: now,
        );
        final workB = _work(
          '201',
          title: '账号B正式条目',
          deadlineAt: now.add(const Duration(days: 3)),
          syncedAt: now,
        );
        final gate = Completer<List<Assignment>>();
        final timerArmed = Completer<void>();
        late final void Function(AssignmentSyncProgress) capturedOnProgress;
        final client = _StreamingProgressClient(
          onStart: (progressCallback) {
            capturedOnProgress = progressCallback;
            progressCallback(
              AssignmentSyncProgress(
                stage: AssignmentSyncStage.workLists,
                assignments: [previewA1],
                pendingDetailIds: const {'cx:work:1:2:101'},
                resolvedCount: 0,
                attemptedCount: 1,
              ),
            );
            progressCallback(
              AssignmentSyncProgress(
                stage: AssignmentSyncStage.details,
                assignments: [previewA1],
                pendingDetailIds: const {'cx:work:1:2:101'},
                resolvedCount: 0,
                attemptedCount: 1,
              ),
            );
            // Second details update hits the 100ms throttle timer branch.
            progressCallback(
              AssignmentSyncProgress(
                stage: AssignmentSyncStage.details,
                assignments: [previewA1, previewA2],
                pendingDetailIds: const {'cx:work:1:2:102'},
                resolvedCount: 1,
                attemptedCount: 2,
              ),
            );
            timerArmed.complete();
          },
          gate: gate,
          afterGateQueue: [
            if (switchAccount) [workB],
          ],
        );
        final widgets = _RecordingWidgetSnapshotService();
        final store = JournalTestHarness.createStore(
          sessionStore: _MemorySessionStore(
            account: 'student-a',
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: widgets,
          chaoxingClient: client,
          clock: () => now,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        final syncFuture = store.syncAssignments();
        await timerArmed.future;
        expect(store.homeDisplayAssignments.map((a) => a.title), ['账号A流式条目1']);

        final actionFuture = switchAccount
            ? store.loginChaoxing(
                account: 'student-b',
                password: 'pw-b',
                agreementAccepted: true,
              )
            : store.logout();

        // Immediately after synchronous entry of logout/login, preview must be gone.
        expect(client.cancelledCount, greaterThan(0));
        expect(store.homeSyncProgress, isNull);
        expect(store.homeDisplayAssignments, isEmpty);

        // Fire a late stale progress callback & wait past the 100ms throttle timer.
        capturedOnProgress(
          AssignmentSyncProgress(
            stage: AssignmentSyncStage.saving,
            assignments: [previewA1, previewA2],
            pendingDetailIds: const {},
            resolvedCount: 2,
            attemptedCount: 2,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 130));
        expect(
          store.homeDisplayAssignments.any((a) => a.title.startsWith('账号A')),
          isFalse,
        );

        gate.complete([previewA1, previewA2]);
        await syncFuture;
        await actionFuture;

        if (switchAccount) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          expect(store.account, 'student-b');
          expect(store.homeDisplayAssignments.map((a) => a.id), [workB.id]);
          expect(store.assignments.map((a) => a.id), [workB.id]);
        } else {
          expect(store.isAuthenticated, isFalse);
          expect(store.homeDisplayAssignments, isEmpty);
          expect(store.assignments, isEmpty);
          expect(widgets.lastAuthenticated, isFalse);
        }
      }

      await verifyProgress(switchAccount: false);
      await verifyProgress(switchAccount: true);
    },
  );

  test(
    'foreground resumes and reconciles headless background sync with write lease and pin pruning',
    () async {
      const account = 'student-reconcile';
      var clockNow = DateTime(2026, 11, 21, 10, 0);
      final pendingWork = _work(
        '301',
        title: '仍待交作业',
        deadlineAt: DateTime(2026, 11, 25, 20),
        syncedAt: clockNow,
      );
      final completedLater = _work(
        '302',
        title: '后台已提交作业',
        deadlineAt: DateTime(2026, 11, 26, 20),
        syncedAt: clockNow,
      );
      final gateway = _TestGateway();
      final session = _MemorySessionStore(account: account, password: 'pw');
      final fgClient = _QueuedClient([
        [pendingWork, completedLater],
      ]);
      final fgRepo = LocalAssignmentRepository(
        backgroundReminderGateway: gateway,
        writeLeaseOwner: 'fg-owner',
      );
      final fgStore = JournalTestHarness.createStore(
        sessionStore: session,
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: _RecordingWidgetSnapshotService(),
        repository: fgRepo,
        chaoxingClient: fgClient,
        backgroundReminderGateway: gateway,
        nativeReminderDeliveryEnabled: true,
        clock: () => clockNow,
      );
      addTearDown(fgStore.dispose);

      await fgStore.restoreSession();
      await fgStore.syncAssignments();
      expect(fgClient.calls, 1);

      // First pin encounters an unconfirmed write-lease release: pin still persists
      // and surfaces a recovery warning cleanly.
      gateway.failNextWriteRelease = true;
      expect(await fgStore.togglePin(pendingWork), isTrue);
      expect(gateway.failNextWriteRelease, isFalse);
      expect(fgStore.error, contains('置顶状态已保存'));
      expect(await fgStore.togglePin(completedLater), isTrue);
      expect(await fgRepo.loadPinnedIds(account), {
        pendingWork.courseTaskKey,
        completedLater.courseTaskKey,
      });

      // Advance to the next daytime slot (10:00 tomorrow) so DaytimeCheckPolicy
      // considers background check due relative to fgStore's real sync timestamp.
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final fgBase = fgStore.lastSyncAt!;
      clockNow = DateTime(fgBase.year, fgBase.month, fgBase.day + 1, 10, 0);
      final bgClient = _QueuedClient([
        [pendingWork, completedLater.copyWith(status: 'submitted')],
      ]);
      final bgRepo = LocalAssignmentRepository(
        backgroundReminderGateway: gateway,
        writeLeaseOwner: 'bg-owner',
      );
      final bgStore = JournalTestHarness.createStore(
        sessionStore: session,
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: _RecordingWidgetSnapshotService(),
        repository: bgRepo,
        chaoxingClient: bgClient,
        backgroundReminderGateway: gateway,
        manageBackgroundSchedule: false,
        nativeReminderDeliveryEnabled: true,
        clock: () => clockNow,
      );
      addTearDown(bgStore.dispose);

      await bgStore.restoreSession();
      final bgResult = await bgStore.runBackgroundAutomaticCheck(
        BackgroundSyncTrigger.daytime,
      );
      expect(bgResult.success, isTrue);
      expect(bgClient.calls, 1);

      // Foreground resumes 1 minute after background's sync timestamp: must
      // reconcile background sync from durable storage, prune the completed pin,
      // and avoid duplicate fetch.
      final ranNetworkSync = await fgStore.runDueAutoSync(
        now: clockNow.add(const Duration(minutes: 1)),
      );
      expect(ranNetworkSync, isFalse);
      expect(fgClient.calls, 1);
      expect(fgStore.findAssignment(completedLater.id)?.status, 'submitted');
      expect(fgStore.isPinned(pendingWork), isTrue);
      expect(fgStore.isPinned(completedLater), isFalse);
      expect(await fgRepo.loadPinnedIds(account), {pendingWork.courseTaskKey});
    },
  );

  group('Phase 2A pin-loss diagnosis, ordered pins, and reorder', () {
    test(
      'partial sync, streaming preview, and temporary unfollow preserve durable pins while exam replacement keeps slot',
      () async {
        const account = 'pin-loss-repro-student';
        final gateway = _TestGateway();
        final session = _MemorySessionStore(account: account, password: 'pw');
        final now = DateTime.utc(2026, 11, 20, 4);
        final workA = Assignment(
          id: 'cx:work:10:20:a',
          courseName: '高等数学',
          title: '高数练习 A',
          deadlineAt: now.add(const Duration(days: 3)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final noticeB = _examNotice(
          id: '801',
          relatedExamId: '3',
          courseId: '1',
          clazzId: '2',
          now: now,
        );
        final workC = Assignment(
          id: 'cx:work:30:40:c',
          courseName: '大学物理',
          title: '大物实验 C',
          deadlineAt: now.add(const Duration(days: 1)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        );
        final formalB = _formalExam(
          examId: '3',
          courseId: '1',
          clazzId: '2',
          now: now,
        );

        final client = _QueuedClient([
          // Streaming partial sync omitting workA must NOT drop workA's pin.
          [noticeB, workC],
          // Formal exam replacing noticeB while workA & workC return.
          [workA, formalB, workC],
        ]);
        final repo = LocalAssignmentRepository(
          backgroundReminderGateway: gateway,
        );
        await repo.activateAccount(account);
        await repo.mergeAndSave([workA, noticeB, workC], completeSync: true);

        final store = JournalTestHarness.createStore(
          sessionStore: session,
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: _RecordingWidgetSnapshotService(),
          repository: repo,
          chaoxingClient: client,
          backgroundReminderGateway: gateway,
          clock: () => now,
        );
        addTearDown(store.dispose);
        await store.restoreSession();

        // Pin order intentionally: workA (slot 0), noticeB (slot 1), workC (slot 2).
        // Linked noticeB shares canonical exam key with formalB.
        final examKeyB = AssignmentStore.pinKeyOf(noticeB);
        expect(examKeyB, 'exam:1:2:3');
        expect(await store.togglePin(workA), isTrue);
        expect(await store.togglePin(noticeB), isTrue);
        expect(await store.togglePin(workC), isTrue);
        expect(store.pinnedKeys, [
          workA.courseTaskKey,
          examKeyB,
          workC.courseTaskKey,
        ]);

        // Reorder manually: examKeyB first, workC second, workA third.
        expect(
          await store.reorderPinned([
            examKeyB,
            workC.courseTaskKey!,
            workA.courseTaskKey!,
          ]),
          isTrue,
        );
        expect(store.hasManualPinOrder, isTrue);

        // Temporarily unfollowing workA's course must NOT purge workA's pin from disk.
        await store.followCourse('10:20', false);
        expect(store.isPinned(workA), isTrue);
        expect((await repo.loadPinnedAssignments(account)).keys, [
          examKeyB,
          workC.courseTaskKey,
          workA.courseTaskKey,
        ]);

        // Partial sync missing workA also leaves disk pin intact.
        await store.syncAssignments();
        expect((await repo.loadPinnedAssignments(account)).keys, [
          examKeyB,
          workC.courseTaskKey,
          workA.courseTaskKey,
        ]);

        // Refollow & next sync where formalB replaces noticeB: formalB inherits slot 0!
        await store.followCourse('10:20', true);
        await store.syncAssignments();
        expect(store.pinnedKeys, [
          examKeyB,
          workC.courseTaskKey,
          workA.courseTaskKey,
        ]);

        // Reopen cold store: manual order and all 3 pins survive restart.
        final coldStore = JournalTestHarness.createStore(
          sessionStore: session,
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: _RecordingWidgetSnapshotService(),
          repository: LocalAssignmentRepository(
            backgroundReminderGateway: gateway,
          ),
          chaoxingClient: client,
          backgroundReminderGateway: gateway,
          clock: () => now,
        );
        addTearDown(coldStore.dispose);
        await coldStore.restoreSession();
        expect(coldStore.hasManualPinOrder, isTrue);
        expect(coldStore.pinnedKeys, [
          examKeyB,
          workC.courseTaskKey,
          workA.courseTaskKey,
        ]);

        // Hidden/filtered pins keep their hidden slot when reordering visible subset.
        await coldStore.followCourse('10:20', false);
        expect(
          await coldStore.reorderPinned([workC.courseTaskKey!, examKeyB]),
          isTrue,
        );
        expect(coldStore.pinnedKeys, [
          workC.courseTaskKey,
          examKeyB,
          workA.courseTaskKey,
        ]);
        await coldStore.followCourse('10:20', true);

        // Legacy notice raw ID pre-seeded in slot 1 migrates in-place to examKeyB.
        final legacyRepo = LocalAssignmentRepository(
          backgroundReminderGateway: _TestGateway(),
        );
        const legacyAccount = 'pin-legacy-slot-student';
        await legacyRepo.activateAccount(legacyAccount);
        await legacyRepo.mergeAndSave([
          workA,
          noticeB,
          workC,
        ], completeSync: true);
        await legacyRepo.savePinnedAssignments(
          PinnedAssignments(
            keys: [workA.courseTaskKey!, noticeB.id, workC.courseTaskKey!],
            manuallyOrdered: true,
          ),
          legacyAccount,
        );
        final legacyStore = JournalTestHarness.createStore(
          sessionStore: _MemorySessionStore(
            account: legacyAccount,
            password: 'pw',
          ),
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: _RecordingWidgetSnapshotService(),
          repository: legacyRepo,
          chaoxingClient: _QueuedClient([
            [workA, formalB, workC],
          ]),
          clock: () => now,
        );
        addTearDown(legacyStore.dispose);
        await legacyStore.restoreSession();
        expect(legacyStore.pinnedKeys, [
          workA.courseTaskKey,
          examKeyB,
          workC.courseTaskKey,
        ]);
        expect(legacyStore.hasManualPinOrder, isTrue);

        // Stale epoch reorder or mismatched visible keys must be rejected cleanly.
        final staleSession = _MemorySessionStore(
          account: 'other',
          password: 'pw',
        );
        final otherStore = JournalTestHarness.createStore(
          sessionStore: staleSession,
          notificationService: FakeNotificationService(
            legacyAssignmentMigrationComplete: true,
          ),
          widgetSnapshotService: _RecordingWidgetSnapshotService(),
          repository: LocalAssignmentRepository(
            backgroundReminderGateway: gateway,
          ),
          chaoxingClient: client,
          backgroundReminderGateway: gateway,
          clock: () => now,
        );
        addTearDown(otherStore.dispose);
        await otherStore.restoreSession();
        expect(await otherStore.reorderPinned([workA.courseTaskKey!]), isFalse);
      },
    );
  });
}

class _MemorySessionStore extends SecureSessionStore {
  _MemorySessionStore({this.account, this.password});

  String? account;
  String? password;
  String? displayName;
  String? avatarUrl;

  @override
  Future<void> saveChaoxingAccount({
    required String account,
    required String password,
    String? displayName,
    String? avatarUrl,
  }) async {
    this.account = account;
    this.password = password;
    this.displayName = displayName;
    this.avatarUrl = avatarUrl;
  }

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async => password;

  @override
  Future<String?> readChaoxingDisplayName() async => displayName;

  @override
  Future<String?> readChaoxingAvatarUrl() async => avatarUrl;

  @override
  Future<void> clear() async {
    account = null;
    password = null;
    displayName = null;
    avatarUrl = null;
  }

  @override
  Future<void> clearWebSession() async {}
}

class _RecordingWidgetSnapshotService extends WidgetSnapshotService {
  bool? lastAuthenticated;

  @override
  Future<void> saveAssignmentsForContext(
    List<Assignment> assignments, {
    bool authenticated = true,
    WidgetRange range = WidgetRange.all,
  }) async {
    lastAuthenticated = authenticated;
    await saveAssignments(assignments);
  }

  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

class _QueuedClient extends ChaoxingLocalClient {
  _QueuedClient(this.queue) : super(enableExams: true);

  final List<List<Assignment>> queue;
  int calls = 0;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    calls++;
    return queue.removeAt(0);
  }
}

class _GatedClient extends ChaoxingLocalClient {
  _GatedClient({
    required this.syncGate,
    required this.syncStarted,
    required this.afterGateQueue,
  });

  final Completer<List<Assignment>> syncGate;
  final Completer<void> syncStarted;
  final List<List<Assignment>> afterGateQueue;
  var _first = true;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    if (_first) {
      _first = false;
      syncStarted.complete();
      return syncGate.future;
    }
    return afterGateQueue.isEmpty ? const [] : afterGateQueue.removeAt(0);
  }
}

class _StreamingProgressClient extends ChaoxingLocalClient {
  _StreamingProgressClient({
    required this.onStart,
    required this.gate,
    required this.afterGateQueue,
  });

  final void Function(void Function(AssignmentSyncProgress) onProgress) onStart;
  final Completer<List<Assignment>> gate;
  final List<List<Assignment>> afterGateQueue;
  int cancelledCount = 0;
  var _first = true;

  @override
  bool get needsSessionInitialization => false;

  @override
  void cancelActiveRequests({bool reportCancelled = true}) {
    cancelledCount++;
    super.cancelActiveRequests(reportCancelled: reportCancelled);
  }

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    if (_first) {
      _first = false;
      onStart(onProgress!);
      return gate.future;
    }
    return afterGateQueue.isEmpty ? const [] : afterGateQueue.removeAt(0);
  }
}

class _TestGateway extends BackgroundReminderGateway {
  String? activeAccountHash;
  int currentEpoch = 1;
  int mutationVersion = 0;
  bool baseline = false;
  Set<String> baselinedSources = {};
  Set<String> known = {};
  Set<String> sentNew = {};
  DateTime? lastAttempt;
  DateTime? lastFull;
  bool failNextWriteRelease = false;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<int> ensureActiveAccount(String accountHash) async {
    activeAccountHash = accountHash;
    return currentEpoch;
  }

  @override
  Future<bool> isSessionCurrent(String accountHash, int sessionEpoch) async =>
      activeAccountHash == accountHash && currentEpoch == sessionEpoch;

  @override
  Future<int> switchAccount({
    required String? previousAccountHash,
    required String accountHash,
  }) async {
    activeAccountHash = accountHash;
    currentEpoch++;
    return currentEpoch;
  }

  @override
  Future<int> rotateSessionEpoch(String accountHash) async {
    activeAccountHash = accountHash;
    currentEpoch++;
    return currentEpoch;
  }

  @override
  Future<int> clearActiveAccount(String accountHash) async {
    if (activeAccountHash == accountHash) {
      activeAccountHash = null;
      currentEpoch++;
    }
    return 1;
  }

  @override
  Future<void> cancelAssignmentDeliveryKeepEvents(String accountHash) async {}

  @override
  Future<void> cancelAssignmentReminders(String accountHash) async {}

  @override
  Future<bool> acquireWriteLease(String owner) async => true;

  @override
  Future<void> releaseWriteLease(String owner) async {
    if (failNextWriteRelease) {
      failNextWriteRelease = false;
      throw StateError('simulated write lease timeout');
    }
  }

  @override
  Future<SyncLeaseResult> acquireSyncLease({
    required String accountHash,
    required String requestId,
    required DateTime requestedAt,
  }) async => const SyncLeaseResult(
    acquired: true,
    waited: false,
    lastAttemptAt: null,
    lastFullSuccessAt: null,
  );

  @override
  Future<void> releaseSyncLease({
    required String accountHash,
    required String requestId,
  }) async {}

  @override
  Future<void> markPendingUpdate({
    required String accountHash,
    required int sessionEpoch,
  }) async {
    mutationVersion++;
  }

  @override
  Future<void> updateSettings(
    String accountHash,
    int sessionEpoch,
    BackgroundCheckSettings settings, {
    required bool showDetails,
    bool reconcileSchedules = true,
    bool allowUrgentNightBreakthrough = false,
    String? deadlineChannelId,
  }) async {
    mutationVersion++;
  }

  @override
  Future<void> reconcileDaytimeSchedule({
    required DateTime? targetAt,
    required bool enabled,
    required int intervalMinutes,
  }) async {}

  @override
  Future<ReminderPlanState> loadPlanState({
    required String accountHash,
    required int sessionEpoch,
  }) async => ReminderPlanState(
    accountHash: accountHash,
    sessionEpoch: sessionEpoch,
    baselineCompleted: baseline,
    baselinedSources: {...baselinedSources},
    knownAssignmentIds: {...known},
    sentNewAssignmentIds: {...sentNew},
    lastAttemptAt: lastAttempt,
    lastFullSuccessAt: lastFull,
    pendingUpdate: true,
    mutationVersion: mutationVersion,
  );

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
    baseline = plan.baselineCompleted;
    baselinedSources = {...plan.baselinedSources};
    known = {...plan.knownAssignmentIds};
    sentNew.addAll(plan.newEvents.map((e) => e.assignmentId));
    if (syncCompleted) {
      lastAttempt = completedAt;
      if (failure == null) lastFull = completedAt;
    }
    return ReminderPlanApplyResult(
      scheduledDeadlineCount: plan.deadlineEvents.length,
      pendingNewCount: plan.newEvents.length,
      warning: null,
    );
  }

  @override
  Future<void> recordAttempt({
    required String accountHash,
    required int sessionEpoch,
    required DateTime attemptedAt,
    required bool dataSucceeded,
    required bool fullSucceeded,
    required String? failure,
  }) async {}

  @override
  Future<BackgroundReminderHealth> inspectHealth({
    required String accountHash,
    required int sessionEpoch,
  }) async => const BackgroundReminderHealth(
    backgroundEnabled: true,
    intervalMinutes: 240,
    newAssignmentReminderEnabled: true,
    notificationListenerEnabled: false,
    notificationListenerGranted: false,
    nextCheckAt: null,
    pendingNewCount: 0,
    pendingDeadlineCount: 0,
    baselineCompleted: true,
    pendingSignalCount: 0,
    migrationPending: false,
    lastFailure: null,
  );
}
