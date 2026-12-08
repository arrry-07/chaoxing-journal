import 'package:flutter/material.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_theme.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_timeline_list.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

class _Store extends TestJournalScope {
  _Store({
    super.clock,
    SecureSessionStore? sessionStore,
    LocalNotificationService? notificationService,
    WidgetSnapshotService? widgetSnapshotService,
  }) : super.create(
         sessionStore: sessionStore ?? SecureSessionStore(),
         notificationService: notificationService ?? FakeNotificationService(),
         widgetSnapshotService:
             widgetSnapshotService ?? FakeWidgetSnapshotService(),
       ) {
    bindOverrides(
      home: _RedesignHomeView(controllers!.home, this),
      sync: _RedesignSyncView(controllers!.sync, this),
      session: _RedesignSessionView(controllers!.session, this),
    );
  }

  int syncCalls = 0;
  int testEpoch = 0;
  List<Assignment> previewAssignments = [];
  AssignmentSyncProgress? previewProgress;
  Set<String> previewOnlyIds = {};
  Set<String> pendingIds = {};

  void changed() => publishForTest();
}

class _RedesignSessionView extends DelegatingSessionAuthActions {
  _RedesignSessionView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;
  @override
  int get accountEpoch => _owner.testEpoch;
}

class _RedesignSyncView extends DelegatingSyncStatusFeed {
  _RedesignSyncView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;
  @override
  int get accountEpoch => _owner.testEpoch;
  @override
  Future<void> syncAssignments() async {
    _owner.syncCalls++;
  }
}

class _RedesignHomeView extends DelegatingHomeCourseworkFeed {
  _RedesignHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  int get accountEpoch => _owner.testEpoch;
  @override
  List<Assignment> get homeDisplayAssignments =>
      _owner.previewAssignments.isEmpty
      ? base.homeDisplayAssignments
      : _owner.previewAssignments;
  @override
  List<Assignment> get homeCatalogAssignments =>
      _owner.previewAssignments.isEmpty
      ? base.homeCatalogAssignments
      : List<Assignment>.unmodifiable(<Assignment>[
          ...base.homeCatalogAssignments.where(
            (b) => !_owner.previewAssignments.any((p) => p.id == b.id),
          ),
          ..._owner.previewAssignments,
        ]);
  @override
  AssignmentSyncProgress? get homeSyncProgress => _owner.previewProgress;
  @override
  bool isHomeAssignmentPreviewOnly(String assignmentId) =>
      _owner.previewOnlyIds.contains(assignmentId);
  @override
  bool isHomeDeadlinePending(String assignmentId) =>
      _owner.pendingIds.contains(assignmentId);
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    _owner.replaceHomeFiltersForTest(next);
    return true;
  }
}

Assignment work(
  int i, {
  String status = 'pending',
  DateTime? due,
  String? title,
}) => Assignment(
  id: 'cx:work:1:${i.isEven ? '8888' : '9999'}:$i',
  courseName: '高等数学2（下）',
  title: title ?? '作业$i',
  deadlineAt: due,
  requirementsText: '',
  status: status,
  lastSyncedAt: DateTime.now(),
);

Future<void> tapSheetOption(
  WidgetTester tester,
  String label, {
  Key? key,
}) async {
  final target = key == null ? find.text(label) : find.byKey(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

// Keep these filter interactions outside Clawd's scheduled greeting windows.
DateTime _filterTestClock() => DateTime(2030, 1, 15, 14);

void main() {
  setUp(resetHomeOverdueGroupExpandedForTesting);

  testWidgets(
    'expanded cards share exact list bounds and keep numeric course titles',
    (t) async {
      final s = _Store()
        ..replaceAssignmentsForTest([
          work(0, title: '短题'),
          work(1, title: '这是一份明显更长的实验报告标题与阅读任务'),
        ]);
      addTearDown(s.dispose);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.pump();
      final cards = find.byType(AssignmentCard);
      expect(cards, findsNWidgets(2));
      final first = t.getRect(cards.first), last = t.getRect(cards.last);
      expect((first.left - last.left).abs(), lessThanOrEqualTo(1));
      expect((first.right - last.right).abs(), lessThanOrEqualTo(1));
      expect(first.width, greaterThan(700));
      expect(find.text('高等数学2（下）'), findsNWidgets(2));
      expect(find.textContaining('班级'), findsNothing);
      expect(s.home.assignments.first.courseKey, '1:8888');
      expect(find.textContaining('未来30天暂无'), findsNothing);
      s.changed();
      await t.pumpAndSettle();
      expect(find.text('短题'), findsOneWidget);
    },
  );
  testWidgets('retry performs sync and running state disables refresh', (
    t,
  ) async {
    final s = _Store()
      ..replaceSyncReportForTest(
        const SyncReport(
          phase: SyncPhase.failed,
          issues: [SyncIssue(SyncIssueKind.network, 'fixture')],
        ),
      );
    addTearDown(s.dispose);
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await t.tap(find.byTooltip('刷新作业'));
    expect(s.syncCalls, 1);
    s.replaceSyncReportForTest(const SyncReport(phase: SyncPhase.running));
    s.changed();
    await t.pump();
    expect(find.text('重试'), findsNothing);
    expect(
      t
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == '刷新作业',
            ),
          )
          .onPressed,
      isNull,
    );
  });
  testWidgets('home supports search deadline filters and visible freshness', (
    t,
  ) async {
    final now = _filterTestClock();
    final s = _Store(clock: _filterTestClock)
      ..replaceAssignmentsForTest([
        work(1, title: '高等数学练习', due: now.add(const Duration(days: 2))),
        work(2, title: 'English Essay', due: now.add(const Duration(days: 20))),
        work(3, title: '逾期的实验报告', due: now.subtract(const Duration(days: 1))),
        work(4, title: '待确认作业', status: 'unknown'),
      ])
      ..replaceSyncReportForTest(
        SyncReport(
          phase: SyncPhase.success,
          lastDataSuccessAt: now.subtract(const Duration(hours: 25)),
        ),
      );
    addTearDown(s.dispose);
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(
          home: Scaffold(body: AssignmentListScreen(clock: _filterTestClock)),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('1天前更新'), findsOneWidget);

    await t.tap(find.text('搜索与筛选'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'English');
    await tapSheetOption(t, '应用');
    expect(find.text('English Essay'), findsOneWidget);
    expect(find.text('高等数学练习'), findsNothing);

    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    await tapSheetOption(t, '已逾期', key: const ValueKey('deadline-overdue'));
    await tapSheetOption(t, '应用');
    expect(find.text('没有符合搜索、类型或期限条件的记录'), findsOneWidget);
    expect(find.text('English Essay'), findsNothing);

    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '');
    await tapSheetOption(t, '应用');
    expect(find.text('高等数学练习'), findsNothing);
    expect(find.text('逾期的实验报告'), findsOneWidget);

    // Search field submits directly on TextInputAction.search / done (UI-027).
    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'English');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(s.home.homeFilters.query, 'English');
    expect(find.text('待确认作业'), findsNothing);

    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('清空搜索'));
    await t.pumpAndSettle();
    await tapSheetOption(t, '未逾期', key: const ValueKey('deadline-notExpired'));
    await tapSheetOption(t, '应用');
    expect(find.text('高等数学练习'), findsOneWidget);
    expect(find.text('English Essay'), findsOneWidget);
    expect(find.text('逾期的实验报告'), findsNothing);
    expect(find.text('待确认作业'), findsNothing);

    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    await tapSheetOption(t, '全部', key: const ValueKey('deadline-all'));
    await tapSheetOption(t, '应用');
    expect(find.text('高等数学练习'), findsOneWidget);
    expect(find.text('English Essay'), findsOneWidget);
    // Back on "全部" the overdue row is folded into the bottom group.
    final overdueHeader = find.byKey(
      const ValueKey('home-overdue-group-header'),
    );
    expect(
      find.descendant(of: overdueHeader, matching: find.text('已逾期 1 项')),
      findsOneWidget,
    );
    await t.scrollUntilVisible(find.text('待确认作业'), 180);
    expect(find.text('待确认作业'), findsOneWidget);
    expect(find.text('提交状态未知'), findsWidgets);
    expect(find.text('需要确认'), findsNothing);
    await t.scrollUntilVisible(find.byTooltip('个人待办与考试'), -180);

    s.testEpoch++;
    s.replaceHomeFiltersForTest(const HomeFilters());
    s.changed();
    await t.pump();
    expect(find.text('搜索与筛选'), findsOneWidget);
    expect(find.text('高等数学练习'), findsOneWidget);
    expect(find.text('English Essay'), findsOneWidget);
  });

  testWidgets(
    'time sort uses one chronological list and survives clearing filters',
    (t) async {
      final now = _filterTestClock();
      final alpha = work(
        1,
        title: 'Alpha 作业',
        due: now.add(const Duration(days: 2)),
      );
      final mike = work(
        2,
        title: 'Mike 作业',
        due: now.add(const Duration(days: 1)),
      );
      final zulu = work(
        3,
        title: 'Zulu 作业',
        due: now.add(const Duration(days: 10)),
      );
      final s = _Store(clock: _filterTestClock)
        ..replaceAssignmentsForTest([zulu, mike, alpha]);
      addTearDown(s.dispose);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1000, 2000);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            home: Scaffold(body: AssignmentListScreen(clock: _filterTestClock)),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.text('搜索与筛选'));
      await t.pumpAndSettle();
      expect(find.text('搜索、筛选与排序'), findsOneWidget);
      for (final label in ['时间：近到远（考试按开考）', '时间：远到近（考试按开考）', '按课程']) {
        expect(find.text(label), findsOneWidget);
      }
      await tapSheetOption(t, '时间：远到近（考试按开考）');
      await tapSheetOption(t, '应用');

      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      expect(find.byKey(const ValueKey('current-home-sort')), findsOneWidget);
      expect(find.text('时间远到近'), findsOneWidget);
      expect(find.text('已筛选'), findsNothing);
      expect(find.text('搜索与筛选'), findsOneWidget);
      expect(
        t
            .widgetList<AssignmentCard>(find.byType(AssignmentCard))
            .every((card) => !card.showFullDeadline),
        isTrue,
      );

      final alphaTop = t
          .getTopLeft(find.byKey(ValueKey('assignment-${alpha.id}')))
          .dy;
      final mikeTop = t
          .getTopLeft(find.byKey(ValueKey('assignment-${mike.id}')))
          .dy;
      final zuluTop = t
          .getTopLeft(find.byKey(ValueKey('assignment-${zulu.id}')))
          .dy;
      expect(zuluTop, lessThan(alphaTop));
      expect(alphaTop, lessThan(mikeTop));
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              RegExp(
                r'^(?:\d{4}年)?\d+月\d+日 周[一二三四五六日]$',
              ).hasMatch(widget.data ?? widget.textSpan?.toPlainText() ?? ''),
        ),
        findsNWidgets(3),
      );

      await t.tap(find.text('搜索与筛选'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '不存在');
      await tapSheetOption(t, '应用');
      // A single active condition is shown inside the filter pill itself.
      expect(find.text('关键词：不存在'), findsOneWidget);
      expect(find.text('没有符合搜索、类型或期限条件的记录'), findsOneWidget);
      // No separate condition row for a single condition; the pill carries a
      // 48dp clear button instead.
      expect(find.text('重置条件'), findsNothing);
      final clear = find.byKey(const ValueKey('home-filter-pill-clear'));
      expect(t.getSize(clear).height, greaterThanOrEqualTo(48));
      await t.tap(clear);
      await t.pumpAndSettle();
      expect(s.home.homeFilters.query, '');
      expect(find.text('搜索与筛选'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '不存在');
      await tapSheetOption(t, '应用');

      await t.tap(find.text('清除搜索与筛选条件'));
      await t.pumpAndSettle();
      expect(s.home.homeFilters.query, '');
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      expect(find.text('Alpha 作业'), findsOneWidget);
      expect(find.text('Mike 作业'), findsOneWidget);
      expect(find.text('Zulu 作业'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('home preview distinguishes pending, saving and openable rows', (
    t,
  ) async {
    final pending = work(7, title: '新同步作业');
    final s = _Store()
      ..replaceSyncReportForTest(const SyncReport(phase: SyncPhase.running))
      ..previewAssignments = [pending]
      ..previewOnlyIds = {pending.id}
      ..pendingIds = {pending.id}
      ..previewProgress = AssignmentSyncProgress(
        stage: AssignmentSyncStage.details,
        assignments: [pending],
        pendingDetailIds: {pending.id},
        resolvedCount: 1,
        attemptedCount: 2,
      );
    addTearDown(s.dispose);
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await t.pump();

    expect(find.text('正在确认截止时间，已处理 1 项详情'), findsOneWidget);
    expect(find.text('正在确认截止时间'), findsOneWidget);
    final card = t.widget<AssignmentCard>(find.byType(AssignmentCard));
    expect(card.deadlinePending, isTrue);
    expect(card.previewOnly, isTrue);
    expect(card.previewSaving, isFalse);
    await t.tap(find.text('待保存预览'));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.byType(AssignmentListScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('assignment-detail-pin')), findsNothing);
    expect(find.text('置顶'), findsNothing);

    final saved = pending.copyWith(
      deadlineAt: DateTime.now().add(const Duration(days: 1)),
      deadlineTrusted: true,
    );
    s
      ..previewAssignments = [saved]
      ..previewOnlyIds = {saved.id}
      ..pendingIds = {}
      ..previewProgress = AssignmentSyncProgress(
        stage: AssignmentSyncStage.saving,
        assignments: [saved],
        pendingDetailIds: const {},
        resolvedCount: 2,
        attemptedCount: 2,
      )
      ..changed();
    await t.pump();
    expect(find.text('正在保存作业'), findsOneWidget);
    expect(find.text('正在保存到本机'), findsOneWidget);
    expect(find.text('正在确认截止时间'), findsNothing);
    expect(
      t.widget<AssignmentCard>(find.byType(AssignmentCard)).previewSaving,
      isTrue,
    );
  });

  testWidgets(
    'statistics keep same-name classes separate and no fake empty percentage',
    (t) async {
      final s = _Store();
      addTearDown(s.dispose);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: StatsScreen())),
        ),
      );
      expect(find.text('暂无可统计的作业'), findsOneWidget);
      expect(find.byKey(const ValueKey('stats-overview-card')), findsNothing);
      s.replaceAssignmentsForTest([work(0), work(1, status: 'unknown')]);
      s.changed();
      await t.pumpAndSettle();
      expect(find.text('高等数学2（下） · 分组1'), findsOneWidget);
      expect(find.text('高等数学2（下） · 分组2'), findsOneWidget);
      expect(find.byKey(const ValueKey('stats-overview-card')), findsOneWidget);
      s.replaceAssignmentsForTest([work(0, status: 'unknown')]);
      s.changed();
      await t.pumpAndSettle();
      expect(find.text('状态待确认'), findsNWidgets(2));
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.data == '0%' && (w.style?.fontSize ?? 0) >= 24,
        ),
        findsNothing,
      );
    },
  );

  testWidgets('Home local completion and undo use the long-press menu', (
    t,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    TestStorageSeeder.seedSecureStorage();
    final now = _filterTestClock();
    final yesterday = now.subtract(const Duration(hours: 20));
    final store = _Store(
      clock: _filterTestClock,
      sessionStore: FakeSecureSessionStore(
        account: 'student-batch2',
        password: 'secret',
        displayName: '手记同学',
      ),
    );
    addTearDown(store.dispose);
    await store.restoreSession();
    final item = work(
      1,
      title: '今天待办作业',
      due: now.add(const Duration(hours: 4)),
    );
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([item]);
    await store.restoreSession();
    store
      ..replaceAssignmentsForTest([item])
      ..replaceSyncReportForTest(
        SyncReport(phase: SyncPhase.success, lastDataSuccessAt: yesterday),
      );

    await t.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: Scaffold(body: AssignmentListScreen(clock: _filterTestClock)),
        ),
      ),
    );
    await t.pumpAndSettle();

    // UI-060: cross-day <24h timestamp displays yesterday prefix.
    expect(find.textContaining('昨天 '), findsOneWidget);

    final localBtn = find.byKey(
      const ValueKey('local-complete-assignment-cx:work:1:9999:1'),
    );
    await t.longPress(find.text('今天待办作业'));
    await t.pumpAndSettle();
    final markComplete = find.text('标记为本机已完成');
    expect(markComplete, findsOneWidget);
    await t.tap(markComplete);
    await t.pumpAndSettle();
    expect(find.text('标记为本机已完成？'), findsOneWidget);
    expect(localBtn, findsNothing);
    await t.tap(find.byKey(const ValueKey('local-complete-confirm-button')));
    await t.pumpAndSettle();
    expect(
      store.home.courseworkState.entries['cx:work:1:9999:1']?.locallyCompleted,
      isTrue,
    );
    expect(find.text('撤销'), findsOneWidget);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(
      store.home.courseworkState.entries['cx:work:1:9999:1']?.locallyCompleted,
      isNot(true),
    );

    // UI-059: upcoming exam prefix places countdown before title.
    final exam = Assignment(
      id: 'cx:exam:1:8888:e1',
      source: AssignmentSource.exam,
      courseName: '计算机网络',
      title: '期末集中机试',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: now,
      exam: ExamInfo(
        examId: 'e1',
        courseId: '1',
        clazzId: '8888',
        startAt: now.add(const Duration(days: 3)),
        startTrusted: true,
        lifecycle: 'scheduled',
      ),
    );
    expect(
      HomeUpcomingExam.select([exam], now: now)?.label,
      '3 天后考试 · 《期末集中机试》',
    );

    // UI-060: unsynced/empty home exposes immediate refresh CTA that triggers sync.
    store
      ..replaceAssignmentsForTest([])
      ..replaceSyncReportForTest(const SyncReport(phase: SyncPhase.idle))
      ..changed();
    await t.pumpAndSettle();
    final emptyRefresh = find.text('立即刷新');
    expect(emptyRefresh, findsOneWidget);
    final beforeSyncCalls = store.syncCalls;
    await t.tap(emptyRefresh);
    await t.pumpAndSettle();
    expect(store.syncCalls, greaterThan(beforeSyncCalls));
  });
}
