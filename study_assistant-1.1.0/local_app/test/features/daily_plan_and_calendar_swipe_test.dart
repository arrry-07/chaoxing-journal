import 'dart:async';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/daily_plan_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_timeline_list.dart';
import 'package:chaoxing_client/chaoxing_client.dart';
import 'package:journal_core/journal_core.dart';
import '../support/test_assembler.dart';

class _PreviewSyncClient extends ChaoxingLocalClient {
  _PreviewSyncClient({required this.onStart, required this.gate});

  final void Function(void Function(AssignmentSyncProgress) onProgress) onStart;
  final Completer<List<Assignment>> gate;

  @override
  bool get needsSessionInitialization => false;

  @override
  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async => const ChaoxingLoginResult(success: true);

  @override
  Future<List<Assignment>> fetchAssignments() async {
    onStart(onProgress!);
    return gate.future;
  }
}

class _SpySaveStore extends TestJournalScope {
  _SpySaveStore({super.chaoxingClient, super.clock})
    : super.create(
        sessionStore: FakeSecureSessionStore(
          account: 'student-1933',
          password: 'pw',
          displayName: '测试同学',
        ),
        notificationService: FakeNotificationService(
          legacyAssignmentMigrationComplete: true,
        ),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      ) {
    bindOverrides(
      home: _SpyHomeView(controllers!.home, this),
      notebook: _SpyNotebookView(controllers!.notebook, this),
      reminders: _SpyRemindersView(controllers!.reminders, this),
    );
  }

  int savePersonalCalls = 0;

  Future<bool> _recordSavePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) {
    savePersonalCalls++;
    return controllers!.personalController.savePersonal(update, expectedEpoch);
  }
}

class _SpyHomeView extends DelegatingHomeCourseworkFeed {
  _SpyHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _SpySaveStore _owner;

  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _owner._recordSavePersonal(update, expectedEpoch);
}

class _SpyNotebookView extends DelegatingManualNotebookActions {
  _SpyNotebookView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _SpySaveStore _owner;

  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _owner._recordSavePersonal(update, expectedEpoch);
}

class _SpyRemindersView extends DelegatingReminderSettingsActions {
  _SpyRemindersView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _SpySaveStore _owner;

  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) => _owner._recordSavePersonal(update, expectedEpoch);
}

Assignment _work(
  String id, {
  String title = '高等数学作业',
  String status = 'pending',
  DateTime? due,
  required DateTime syncedAt,
}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: '高等数学',
  title: title,
  deadlineAt: due,
  deadlineTrusted: due != null,
  requirementsText: '',
  status: status,
  lastSyncedAt: syncedAt,
);

Future<_SpySaveStore> _setupStore(
  List<Assignment> items, {
  List<ManualEntry> manualEntries = const [],
  ChaoxingLocalClient? chaoxingClient,
  DateTime Function()? clock,
}) async {
  TestStorageSeeder.autoSyncDisabled();
  TestStorageSeeder.seedSecureStorage();
  final store = _SpySaveStore(chaoxingClient: chaoxingClient, clock: clock);
  await store.restoreSession();
  if (items.isNotEmpty) {
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave(items);
    await store.restoreSession();
  }
  if (manualEntries.isNotEmpty) {
    await store.notebook.saveNotebook(
      (n) => n.withEntries(manualEntries),
      store.session.accountEpoch,
    );
  }
  store.savePersonalCalls = 0;
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => initializeDateFormatting('zh_CN'));

  group('M1 · Bug 1: daily plan completion consistency', () {
    testWidgets(
      'DailyPlanScreen aggregates cloud-submitted and local completion without reverse mutation or candidate leakage',
      (tester) async {
        final now = DateTime.utc(2026, 11, 20, 4);
        final today = PersonalWorkspace.dayKey(now);
        final due = now.add(const Duration(days: 1));
        final cloudDone = _work(
          'cloud',
          title: '云端已提交作业',
          status: 'submitted',
          due: due,
          syncedAt: now,
        );
        final localDone = _work(
          'local',
          title: '本机已完成作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final pending = _work(
          'pending',
          title: '待办未完成作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final extraLocalDone = _work(
          'extra-local',
          title: '未入计划本机完成',
          status: 'pending',
          due: due,
          syncedAt: now,
        );

        final store = await _setupStore([
          cloudDone,
          localDone,
          pending,
          extraLocalDone,
        ]);
        addTearDown(store.dispose);

        await store.home.setLocallyCompleted(localDone, true);
        await store.home.setLocallyCompleted(extraLocalDone, true);
        await store.notebook.savePersonal(
          (w) => w.withPlans([
            DailyPlanItem(cloudDone.id, today, 25, done: false),
            DailyPlanItem(localDone.id, today, 35, done: false),
            DailyPlanItem(pending.id, today, 40, done: false),
          ]),
          store.session.accountEpoch,
        );
        store.savePersonalCalls = 0;

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: DailyPlanScreen(clock: () => now),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2/3 项已完成 · 预计剩余 40 分钟'), findsOneWidget);

        final checkboxes = tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .toList();
        expect(checkboxes.length, 3);
        expect(checkboxes[0].value, isTrue);
        expect(checkboxes[1].value, isTrue);
        expect(checkboxes[2].value, isFalse);

        // Trying to uncheck cloud-submitted item keeps it checked & does not write.
        await tester.tap(find.text('云端已提交作业'));
        await tester.pumpAndSettle();
        expect(find.text('该作业在学习通已提交，计划已自动计入完成'), findsOneWidget);
        expect(store.savePersonalCalls, 0);
        expect(
          store.notebook.personal.plans
              .firstWhere((p) => p.assignmentId == cloudDone.id)
              .done,
          isFalse,
        );

        // Trying to uncheck locally completed item keeps it checked & does not clear local state.
        await tester.tap(find.text('本机已完成作业'));
        await tester.pumpAndSettle();
        expect(find.text('已在作业详情标记本机完成，如需取消请前往作业详情操作'), findsOneWidget);
        expect(store.savePersonalCalls, 0);
        expect(store.home.isLocallyCompleted(localDone), isTrue);

        // Checking and unchecking pending item updates plan.done without touching locallyCompleted.
        await tester.tap(find.text('待办未完成作业'));
        await tester.pumpAndSettle();
        expect(find.text('3/3 项已完成 · 预计剩余 0 分钟'), findsOneWidget);
        expect(store.home.isLocallyCompleted(pending), isFalse);
        expect(
          store.notebook.personal.plans
              .firstWhere((p) => p.assignmentId == pending.id)
              .done,
          isTrue,
        );

        await tester.tap(find.text('待办未完成作业'));
        await tester.pumpAndSettle();
        expect(find.text('2/3 项已完成 · 预计剩余 40 分钟'), findsOneWidget);
        expect(
          store.notebook.personal.plans
              .firstWhere((p) => p.assignmentId == pending.id)
              .done,
          isFalse,
        );

        // add() picker must exclude locally completed assignments.
        final addButton = find.text('添加作业到计划');
        await tester.scrollUntilVisible(
          addButton,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(addButton);
        await tester.pumpAndSettle();
        expect(find.text('没有可添加的作业，请先同步，或查看其他日期。'), findsOneWidget);
      },
    );

    testWidgets(
      'HomeTodayPlanBanner counts cloud and local completion and invalidates projection cache on toggle',
      (tester) async {
        clearHomeProjectionCacheForTesting();
        final now = DateTime.utc(2026, 11, 20, 4);
        final today = PersonalWorkspace.dayKey(now);
        final due = now.add(const Duration(days: 1));
        final cloudDone = _work(
          'h-cloud',
          title: '首页云端完成',
          status: 'submitted',
          due: due,
          syncedAt: now,
        );
        final localToggle = _work(
          'h-local',
          title: '首页本机切换',
          status: 'pending',
          due: due,
          syncedAt: now,
        );

        final store = await _setupStore([cloudDone, localToggle]);
        addTearDown(store.dispose);

        await store.notebook.savePersonal(
          (w) => w.withPlans([
            DailyPlanItem(cloudDone.id, today, 20, done: false),
            DailyPlanItem(localToggle.id, today, 30, done: false),
          ]),
          store.session.accountEpoch,
        );

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: AssignmentListScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('今日计划 · 已完成1/2'), findsOneWidget);

        await store.home.setLocallyCompleted(localToggle, true);
        await tester.pumpAndSettle();

        expect(find.text('今日计划 · 已完成2/2'), findsOneWidget);

        await store.home.setLocallyCompleted(localToggle, false);
        await tester.pumpAndSettle();

        expect(find.text('今日计划 · 已完成1/2'), findsOneWidget);
      },
    );

    testWidgets(
      'HomeTodayPlanBanner and DailyPlanScreen stay consistent during sync preview before persistence',
      (tester) async {
        clearHomeProjectionCacheForTesting();
        final now = DateTime.utc(2026, 11, 20, 4);
        final today = PersonalWorkspace.dayKey(now);
        final due = now.add(const Duration(days: 1));
        final persistedPending = _work(
          'preview-sync',
          title: '同步预览一致性作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final previewSubmitted = _work(
          'preview-sync',
          title: '同步预览一致性作业',
          status: 'submitted',
          due: due,
          syncedAt: now.add(const Duration(minutes: 1)),
        );
        final gate = Completer<List<Assignment>>();
        final previewPublished = Completer<void>();
        final client = _PreviewSyncClient(
          gate: gate,
          onStart: (onProgress) {
            onProgress(
              AssignmentSyncProgress(
                stage: AssignmentSyncStage.details,
                assignments: [previewSubmitted],
                pendingDetailIds: const {},
                resolvedCount: 1,
                attemptedCount: 1,
              ),
            );
            if (!previewPublished.isCompleted) previewPublished.complete();
          },
        );

        final store = await _setupStore(
          [persistedPending],
          chaoxingClient: client,
          clock: () => now,
        );
        addTearDown(() async {
          if (!gate.isCompleted) gate.complete([previewSubmitted]);
          store.dispose();
        });

        await store.notebook.savePersonal(
          (w) => w.withPlans([
            DailyPlanItem(persistedPending.id, today, 30, done: false),
          ]),
          store.session.accountEpoch,
        );

        final syncFuture = store.sync.syncAssignments();
        await previewPublished.future;

        expect(
          store.home.assignmentForDailyPlan(persistedPending.id)?.isCompleted,
          isTrue,
        );

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: AssignmentListScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('今日计划 · 已完成1/1'), findsOneWidget);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: DailyPlanScreen(clock: () => now),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('1/1 项已完成 · 预计剩余 0 分钟'), findsOneWidget);
        expect(find.text('同步预览一致性作业'), findsOneWidget);
        final tile = tester.widget<CheckboxListTile>(
          find.byType(CheckboxListTile),
        );
        expect(tile.value, isTrue);

        gate.complete([previewSubmitted]);
        await syncFuture;
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'HomeTodayPlanBanner and DailyPlanScreen keep completed status when assignment is hidden',
      (tester) async {
        clearHomeProjectionCacheForTesting();
        final now = DateTime.utc(2026, 11, 20, 4);
        final today = PersonalWorkspace.dayKey(now);
        final due = now.add(const Duration(days: 1));
        final cloudHidden = _work(
          'hidden-cloud',
          title: '隐藏云端完成作业',
          status: 'submitted',
          due: due,
          syncedAt: now,
        );
        final localHidden = _work(
          'hidden-local',
          title: '隐藏本机完成作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final stillPending = _work(
          'visible-pending',
          title: '未完成保留作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );

        final store = await _setupStore([
          cloudHidden,
          localHidden,
          stillPending,
        ], clock: () => now);
        addTearDown(store.dispose);

        await store.home.setLocallyCompleted(localHidden, true);
        await store.notebook.savePersonal(
          (w) => w.withPlans([
            DailyPlanItem(cloudHidden.id, today, 20, done: false),
            DailyPlanItem(localHidden.id, today, 25, done: false),
            DailyPlanItem(stillPending.id, today, 40, done: false),
          ]),
          store.session.accountEpoch,
        );
        expect(
          await store.home.setAssignmentsHidden([
            cloudHidden.id,
            localHidden.id,
          ], true),
          isTrue,
        );
        expect(store.home.findAssignment(cloudHidden.id), isNull);
        expect(store.home.findAssignment(localHidden.id), isNull);
        expect(store.home.assignmentForDailyPlan(cloudHidden.id), isNotNull);
        expect(store.home.assignmentForDailyPlan(localHidden.id), isNotNull);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: AssignmentListScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('今日计划 · 已完成2/3'), findsOneWidget);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: DailyPlanScreen(clock: () => now),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2/3 项已完成 · 预计剩余 40 分钟'), findsOneWidget);
        expect(find.text('隐藏云端完成作业'), findsOneWidget);
        expect(find.text('隐藏本机完成作业'), findsOneWidget);
        expect(find.text('本机未找到此作业，请同步核对'), findsNothing);

        final checkboxes = tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .toList();
        expect(checkboxes.length, 3);
        expect(checkboxes[0].value, isTrue);
        expect(checkboxes[1].value, isTrue);
        expect(checkboxes[2].value, isFalse);
      },
    );
  });

  group('M2 · Bug 2: CalendarScreen agenda swipe & HomeTimelineList gesture check', () {
    testWidgets(
      'CalendarScreen agenda coursework supports right-swipe today plan & left-swipe pin while completed disables right-swipe',
      (tester) async {
        tester.view.physicalSize = const Size(412, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.utc(2026, 11, 22, 2, 0);
        final due = DateTime.utc(2026, 11, 22, 10, 0);
        final pastExamDay = DateTime.utc(2026, 11, 21, 1, 0);
        final pending = _work(
          'cal-w1',
          title: '日历未完成作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final completedExam = Assignment(
          id: 'cx:exam:1:2:cal-e2',
          source: AssignmentSource.exam,
          courseName: '高等数学',
          title: '日历已完成考试',
          deadlineAt: pastExamDay.add(const Duration(hours: 2)),
          deadlineTrusted: true,
          requirementsText: '',
          status: 'submitted',
          lastSyncedAt: now,
          exam: ExamInfo(
            examId: 'cal-e2',
            courseId: '1',
            clazzId: '2',
            startAt: pastExamDay,
            endAt: pastExamDay.add(const Duration(hours: 2)),
            startTrusted: true,
            endTrusted: true,
            lifecycle: 'ended',
          ),
        );

        final store = await _setupStore([pending, completedExam]);
        addTearDown(store.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: CalendarScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pendingSwipe = find.byKey(
          ValueKey('calendar-swipe-${pending.id}'),
        );
        await tester.ensureVisible(pendingSwipe);
        await tester.pumpAndSettle();

        // Right swipe adds to today's plan.
        await tester.drag(pendingSwipe, const Offset(140, 0));
        await tester.pumpAndSettle();
        final day = PersonalWorkspace.dayKey(now);
        expect(
          store.notebook.personal.plans
              .where((p) => p.day == day && p.assignmentId == pending.id)
              .single
              .minutes,
          30,
        );
        expect(find.text('已加入今日计划（30 分钟）'), findsOneWidget);
        expect(find.text('改时长'), findsOneWidget);

        // Second right swipe removes from today's plan.
        await tester.drag(pendingSwipe, const Offset(140, 0));
        await tester.pumpAndSettle();
        expect(
          store.notebook.personal.plans.where(
            (p) => p.day == day && p.assignmentId == pending.id,
          ),
          isEmpty,
        );
        expect(find.text('已移出今日计划'), findsOneWidget);

        // Left swipe toggles pin on and off.
        await tester.drag(pendingSwipe, const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(store.home.isPinned(pending), isTrue);
        expect(find.text('已置顶'), findsOneWidget);

        await tester.drag(pendingSwipe, const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(store.home.isPinned(pending), isFalse);
        expect(find.text('已取消置顶'), findsOneWidget);

        // Switch to yesterday where completed past exam appears in agenda, and verify right swipe is disabled.
        final yesterdayCell = find.byKey(
          const ValueKey('calendar-day-2026-11-21'),
        );
        await tester.tap(yesterdayCell);
        await tester.pumpAndSettle();

        final completedSwipe = find.byKey(
          ValueKey('calendar-swipe-${completedExam.id}'),
        );
        await tester.ensureVisible(completedSwipe);
        await tester.pumpAndSettle();
        await tester.drag(completedSwipe, const Offset(140, 0));
        await tester.pumpAndSettle();
        expect(
          store.notebook.personal.plans.where(
            (p) => p.day == day && p.assignmentId == completedExam.id,
          ),
          isEmpty,
        );
      },
    );

    testWidgets(
      'CalendarScreen manual agenda supports right-swipe complete with undo, left-swipe pin with undo, and long-press delete confirmation',
      (tester) async {
        final now = DateTime.utc(2026, 11, 22, 2, 0);
        final m1 = ManualEntry(
          id: 'cal-m1',
          title: '日历手动待办',
          kind: ManualEntry.kindTodo,
          course: '计算机网络',
          at: DateTime.utc(2026, 11, 22, 8, 0),
        );
        final m2 = ManualEntry(
          id: 'cal-m2',
          title: '日历待删除考试',
          kind: ManualEntry.kindExam,
          at: DateTime.utc(2026, 11, 22, 10, 0),
        );

        final store = await _setupStore([], manualEntries: [m1, m2]);
        addTearDown(store.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: CalendarScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final m1Tile = find.byKey(ValueKey('calendar-manual-swipe-${m1.id}'));
        await tester.ensureVisible(m1Tile);
        await tester.pumpAndSettle();

        // Right swipe completes manual entry and offers undo.
        await tester.drag(m1Tile, const Offset(180, 0));
        await tester.pumpAndSettle();
        expect(
          store.notebook.notebook.entries.firstWhere((e) => e.id == m1.id).done,
          isTrue,
        );
        expect(find.text('日历手动待办'), findsNothing);
        expect(find.textContaining('已完成「日历手动待办」'), findsOneWidget);
        expect(find.text('撤销'), findsOneWidget);

        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(
          store.notebook.notebook.entries.firstWhere((e) => e.id == m1.id).done,
          isFalse,
        );
        expect(find.text('日历手动待办'), findsOneWidget);

        // Left swipe safely pins manual entry with undo.
        final m2Tile = find.byKey(ValueKey('calendar-manual-swipe-${m2.id}'));
        await tester.ensureVisible(m2Tile);
        await tester.pumpAndSettle();
        await tester.drag(m2Tile, const Offset(-180, 0));
        await tester.pumpAndSettle();
        expect(store.home.isManualPinned(m2), isTrue);
        expect(find.text('已置顶'), findsOneWidget);
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(store.home.isManualPinned(m2), isFalse);

        // Long-press menu opens delete confirmation dialog and deletes on confirm.
        await tester.longPress(find.text('日历待删除考试'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();

        expect(find.text('删除这项个人日程？'), findsOneWidget);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('删除'),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          store.notebook.notebook.entries.any((e) => e.id == m2.id),
          isFalse,
        );
        expect(find.text('已删除个人安排'), findsOneWidget);
      },
    );

    testWidgets(
      'CalendarScreen month PageView swipe and agenda diagonal swipe do not steal each other',
      (tester) async {
        tester.view.physicalSize = const Size(390, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime.utc(2026, 11, 22, 2, 0);
        final due = DateTime.utc(2026, 11, 22, 10, 0);
        final item = _work(
          'cal-coexist',
          title: '手势共存作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );

        final store = await _setupStore([item]);
        addTearDown(store.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: CalendarScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Slightly diagonal right swipe on agenda tile triggers today's plan without flipping month.
        final itemSwipe = find.byKey(ValueKey('calendar-swipe-${item.id}'));
        await tester.ensureVisible(itemSwipe);
        await tester.pumpAndSettle();
        await tester.drag(itemSwipe, const Offset(140, 14));
        await tester.pumpAndSettle();

        expect(find.text('2026年11月'), findsOneWidget);
        expect(find.text('已加入今日计划（30 分钟）'), findsOneWidget);

        // Swiping horizontally on the month grid still switches month to December.
        final pageView = find.byType(PageView);
        await tester.ensureVisible(pageView);
        await tester.pumpAndSettle();
        await tester.drag(pageView, const Offset(-300, 0));
        await tester.pumpAndSettle();

        expect(find.text('2026年12月'), findsOneWidget);
      },
    );

    testWidgets(
      'HomeTimelineList normal, pinned (non-handle) and manual cards support diagonal horizontal swipes',
      (tester) async {
        clearHomeProjectionCacheForTesting();
        final now = DateTime(2026, 11, 22, 10, 0);
        final due = now.add(const Duration(days: 1));
        final normal = _work(
          'home-norm',
          title: '首页普通作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final pinned = _work(
          'home-pin',
          title: '首页置顶作业',
          status: 'pending',
          due: due,
          syncedAt: now,
        );
        final manual = ManualEntry(
          id: 'home-man',
          title: '首页手动待办',
          kind: ManualEntry.kindTodo,
          at: now.add(const Duration(hours: 5)),
        );

        final store = await _setupStore(
          [normal, pinned],
          manualEntries: [manual],
        );
        addTearDown(store.dispose);
        await store.home.togglePin(pinned);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: AssignmentListScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Normal card diagonal right swipe adds to today's plan.
        await tester.drag(
          find.byKey(ValueKey('assignment-${normal.id}')),
          const Offset(140, 14),
        );
        await tester.pumpAndSettle();
        expect(find.text('已加入今日计划（30 分钟）'), findsOneWidget);

        // Pinned card diagonal right swipe outside handle adds to today's plan.
        await tester.drag(
          find.byKey(ValueKey('assignment-${pinned.id}')),
          const Offset(140, 14),
        );
        await tester.pumpAndSettle();
        expect(
          store.notebook.personal.plans.where(
            (p) => p.assignmentId == pinned.id,
          ),
          hasLength(1),
        );

        // Manual card diagonal right swipe completes manual entry.
        await tester.drag(
          find.byKey(ValueKey('manual-${manual.id}')),
          const Offset(140, 14),
        );
        await tester.pumpAndSettle();
        expect(
          store.notebook.notebook.entries
              .firstWhere((e) => e.id == manual.id)
              .done,
          isTrue,
        );
      },
    );
  });
}
