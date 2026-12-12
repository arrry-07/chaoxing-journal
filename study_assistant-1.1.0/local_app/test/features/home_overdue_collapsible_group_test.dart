import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/campus_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_manual_sections.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_timeline_list.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/platform/campus_credential_store.dart';
import 'package:journal_core/journal_core.dart';

import '../support/core_test_fakes.dart' as f;

import '../support/test_assembler.dart';

const _groupHeaderKey = ValueKey('home-overdue-group-header');
const _collapsedIcon = Icons.expand_more_rounded;
const _expandedIcon = Icons.expand_less_rounded;

Assignment _work(String id, {required String title, required DateTime due}) =>
    Assignment(
      id: 'cx:work:1:2:$id',
      courseName: '高等数学',
      title: title,
      deadlineAt: due,
      deadlineTrusted: true,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.utc(2026, 11, 20, 4),
    );

class _SwitchSession extends f.Session {
  @override
  Future<void> clearWebSession() async {}
}

class _CampusCredentials extends CampusCredentialStore {
  _CampusCredentials(this.value);
  final CampusCredentials? value;
  @override
  Future<CampusCredentials?> read() async => value;
}

class _SwitchClient extends f.Client {
  _SwitchClient(this.assignmentsByAccount);

  final Map<String, List<Assignment>> assignmentsByAccount;

  @override
  bool get needsSessionInitialization => false;

  @override
  bool get canHydrateProfile => false;

  @override
  Future<List<Assignment>> fetchAssignments() async =>
      assignmentsByAccount[cookieOwner] ?? const [];
}

class _Store extends TestJournalScope {
  _Store({
    required super.sessionStore,
    required super.clock,
    super.repository,
    super.chaoxingClient,
  }) : super.create(
         notificationService: f.Notifications(),
         widgetSnapshotService: f.WidgetService(),
         manageBackgroundSchedule: false,
       ) {
    bindOverrides(
      sync: _OverdueNoAutoSyncView(controllers!.sync, pulse: pulse),
      home: _OverdueHomeView(controllers!.home, this),
    );
  }
}

class _OverdueNoAutoSyncView extends DelegatingSyncStatusFeed {
  _OverdueNoAutoSyncView(super.base, {super.pulse});
  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

class _OverdueHomeView extends DelegatingHomeCourseworkFeed {
  _OverdueHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    _owner.replaceHomeFiltersForTest(next);
    return true;
  }
}

void main() {
  final now = DateTime.utc(2026, 11, 20, 4); // Beijing 12:00

  group('groupHomeOverdueSections', () {
    HomeTimelineSection section(
      String heading,
      HomeDayHeadingTone tone, [
      int count = 1,
    ]) => (
      heading: heading,
      tone: tone,
      badge: null,
      items: [
        for (var index = 0; index < count; index++)
          HomeTimelineItem.assignment(
            _work('unit-$heading-$index', title: heading, due: now),
          ),
      ],
      pinned: false,
    );

    test('folds trailing overdue date groups and counts every row', () {
      final today = section('11月20日 周五', HomeDayHeadingTone.today, 2);
      final overdueA = section('11月19日 周四', HomeDayHeadingTone.overdue, 2);
      final overdueB = section('11月12日 周三', HomeDayHeadingTone.overdue, 3);

      final grouping = groupHomeOverdueSections(
        [today, overdueA, overdueB],
        groupOverdue: true,
        recovery: false,
      );

      expect(grouping.sections, [today]);
      expect(grouping.overdue!.count, 5);
      expect(grouping.overdue!.sections.length, 2);
    });

    test('keeps the list flat when an overdue group is not at the bottom', () {
      final overdue = section('11月19日 周四', HomeDayHeadingTone.overdue, 2);
      final undated = section('无日期与待确认', HomeDayHeadingTone.undated, 1);

      final grouping = groupHomeOverdueSections(
        [overdue, undated],
        groupOverdue: true,
        recovery: false,
      );

      // Folding would hide the later non-overdue row, so nothing is grouped.
      expect(grouping.overdue, isNull);
      expect(grouping.sections, [overdue, undated]);
    });

    test(
      'leaves rows flat for the overdue filter, recovery and no overdue',
      () {
        final today = section('11月20日 周五', HomeDayHeadingTone.today, 1);
        final overdue = section('11月19日 周四', HomeDayHeadingTone.overdue, 2);

        final flat = groupHomeOverdueSections(
          [today, overdue],
          groupOverdue: false,
          recovery: false,
        );
        expect(flat.overdue, isNull);
        expect(flat.sections, [today, overdue]);

        final inRecovery = groupHomeOverdueSections(
          [today, overdue],
          groupOverdue: true,
          recovery: true,
        );
        expect(inRecovery.overdue, isNull);
        expect(inRecovery.sections, [today, overdue]);

        final withoutOverdue = groupHomeOverdueSections(
          [today],
          groupOverdue: true,
          recovery: false,
        );
        expect(withoutOverdue.overdue, isNull);
      },
    );
  });

  setUp(() {
    TestStorageSeeder.empty();
    TestStorageSeeder.seedSecureStorage();
    resetHomeOverdueGroupExpandedForTesting();
  });

  Future<_Store> mountHome(
    WidgetTester tester, {
    required List<Assignment> assignments,
    List<ManualEntry> manualEntries = const [],
    HomeFilters filters = const HomeFilters(),
    CampusController? campusController,
    DateTime? clockNow,
    DateTime Function()? clock,
  }) async {
    final activeNow = clockNow ?? now;
    final clockFn = clock ?? () => activeNow;
    final session = f.Session()..account = 'overdue-group-student';
    final store = _Store(sessionStore: session, clock: clockFn);
    addTearDown(store.dispose);
    await store.restoreSession();
    if (assignments.isNotEmpty) {
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .activateAccount('overdue-group-student');
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave(assignments);
      await store.restoreSession();
    }
    if (manualEntries.isNotEmpty) {
      await store.notebook.saveNotebook(
        (_) => StudyNotebook(entries: manualEntries),
        store.session.accountEpoch,
      );
    }
    await store.home.saveHomeFilters(filters, store.session.accountEpoch);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: Scaffold(
            body: AssignmentListScreen(
              clock: clockFn,
              campusController: campusController,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('overdue group is collapsed by default with an exact count', (
    tester,
  ) async {
    await mountHome(
      tester,
      assignments: [
        _work('future', title: '明天到期作业', due: now.add(const Duration(days: 1))),
        _work(
          'over-1',
          title: '昨天逾期作业',
          due: now.subtract(const Duration(days: 1)),
        ),
        _work(
          'over-2',
          title: '上周逾期作业',
          due: now.subtract(const Duration(days: 8)),
        ),
      ],
      manualEntries: [
        ManualEntry(
          id: 'm-over',
          title: '逾期手动待办',
          kind: ManualEntry.kindTodo,
          at: now.subtract(const Duration(days: 3)),
        ),
        ManualEntry(
          id: 'm-future',
          title: '明天手动待办',
          kind: ManualEntry.kindTodo,
          at: now.add(const Duration(days: 1, hours: 2)),
        ),
      ],
    );

    final header = find.byKey(_groupHeaderKey);
    expect(header, findsOneWidget);
    expect(
      find.descendant(of: header, matching: find.text('已逾期 3 项')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: header, matching: find.byIcon(_collapsedIcon)),
      findsOneWidget,
    );
    // Collapsed: overdue cards are not built at all.
    expect(find.text('昨天逾期作业'), findsNothing);
    expect(find.text('上周逾期作业'), findsNothing);
    expect(find.byKey(const ValueKey('manual-m-over')), findsNothing);
    // Non-overdue rows stay visible.
    expect(find.text('明天到期作业'), findsOneWidget);
    expect(find.byKey(const ValueKey('manual-m-future')), findsOneWidget);
  });

  testWidgets(
    'tapping the header expands the overdue rows and collapses again',
    (tester) async {
      await mountHome(
        tester,
        assignments: [
          _work(
            'future',
            title: '明天到期作业',
            due: now.add(const Duration(days: 1)),
          ),
          _work(
            'over-1',
            title: '昨天逾期作业',
            due: now.subtract(const Duration(days: 1)),
          ),
          _work(
            'over-2',
            title: '上周逾期作业',
            due: now.subtract(const Duration(days: 8)),
          ),
        ],
      );

      final header = find.byKey(_groupHeaderKey);
      expect(tester.getSize(header).height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel('已逾期 2 项，展开'), findsOneWidget);

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('已逾期 2 项，收起'), findsOneWidget);
      expect(
        find.descendant(of: header, matching: find.byIcon(_expandedIcon)),
        findsOneWidget,
      );
      expect(find.text('昨天逾期作业'), findsOneWidget);
      expect(find.text('上周逾期作业'), findsOneWidget);
      // The group stays at the very bottom of the list.
      expect(
        tester.getTopLeft(find.text('明天到期作业')).dy,
        lessThan(tester.getTopLeft(find.text('昨天逾期作业')).dy),
      );

      await tester.tap(header);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('已逾期 2 项，展开'), findsOneWidget);
      expect(find.text('昨天逾期作业'), findsNothing);
      expect(find.text('上周逾期作业'), findsNothing);
    },
  );

  testWidgets(
    'deadline filter "overdue" lists overdue rows flat, with no group header',
    (tester) async {
      await mountHome(
        tester,
        assignments: [
          _work(
            'over-1',
            title: '昨天逾期作业',
            due: now.subtract(const Duration(days: 1)),
          ),
          _work(
            'over-2',
            title: '上周逾期作业',
            due: now.subtract(const Duration(days: 8)),
          ),
        ],
        manualEntries: [
          ManualEntry(
            id: 'm-over',
            title: '逾期手动待办',
            kind: ManualEntry.kindTodo,
            at: now.subtract(const Duration(days: 3)),
          ),
        ],
        filters: const HomeFilters(deadline: AssignmentDeadlineFilter.overdue),
      );

      expect(find.byKey(_groupHeaderKey), findsNothing);
      expect(find.byIcon(_collapsedIcon), findsNothing);
      expect(find.text('昨天逾期作业'), findsOneWidget);
      expect(find.text('上周逾期作业'), findsOneWidget);
      expect(find.byKey(const ValueKey('manual-m-over')), findsOneWidget);
      // Every overdue row is visible without tapping anything.
      expect(find.byType(AssignmentCard), findsNWidgets(2));
    },
  );

  testWidgets('deadline filter "not expired" never shows the overdue group', (
    tester,
  ) async {
    await mountHome(
      tester,
      assignments: [
        _work('future', title: '明天到期作业', due: now.add(const Duration(days: 1))),
        _work(
          'over-1',
          title: '昨天逾期作业',
          due: now.subtract(const Duration(days: 1)),
        ),
      ],
      manualEntries: [
        ManualEntry(
          id: 'm-over',
          title: '逾期手动待办',
          kind: ManualEntry.kindTodo,
          at: now.subtract(const Duration(days: 3)),
        ),
      ],
      filters: const HomeFilters(deadline: AssignmentDeadlineFilter.notExpired),
    );

    expect(find.byKey(_groupHeaderKey), findsNothing);
    expect(find.text('明天到期作业'), findsOneWidget);
    expect(find.text('昨天逾期作业'), findsNothing);
    expect(find.byKey(const ValueKey('manual-m-over')), findsNothing);
  });

  testWidgets('group header uses the existing overdue tokens only', (
    tester,
  ) async {
    await mountHome(
      tester,
      assignments: [
        _work(
          'over-1',
          title: '昨天逾期作业',
          due: now.subtract(const Duration(days: 1)),
        ),
      ],
    );

    final header = find.byKey(_groupHeaderKey);
    final palette = JournalPalette.light;
    expect(
      tester
          .widget<Text>(
            find.descendant(of: header, matching: find.text('已逾期 1 项')),
          )
          .style
          ?.color,
      palette.overdueSky,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: header, matching: find.byIcon(_collapsedIcon)),
          )
          .color,
      palette.overdueSky,
    );
    // The clickable row carries the overdue background token, as the old
    // "已逾期置底" badge did.
    final surface = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('home-overdue-group-surface')),
    );
    expect((surface.decoration as BoxDecoration).color, palette.overdueSkyBg);
    expect(tester.getRect(header).height, greaterThanOrEqualTo(48));
  });

  testWidgets(
    'expanded state survives sort and filter changes in this process',
    (tester) async {
      final store = await mountHome(
        tester,
        assignments: [
          _work('far', title: '远期作业', due: now.add(const Duration(days: 10))),
          _work('soon', title: '近期作业', due: now.add(const Duration(days: 1))),
          _work(
            'over-1',
            title: '昨天逾期作业',
            due: now.subtract(const Duration(days: 1)),
          ),
        ],
      );

      await tester.tap(find.byKey(_groupHeaderKey));
      await tester.pumpAndSettle();
      expect(find.text('昨天逾期作业'), findsOneWidget);

      // Change the sort: the list rebuilds, the group stays expanded.
      await store.home.saveHomeFilters(
        const HomeFilters(sortOrder: HomeSortOrder.deadlineDesc),
        store.session.accountEpoch,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('已逾期 1 项，收起'), findsOneWidget);
      expect(find.text('昨天逾期作业'), findsOneWidget);

      // Switch to a filter without overdue rows, then back: still expanded.
      await store.home.saveHomeFilters(
        const HomeFilters(deadline: AssignmentDeadlineFilter.notExpired),
        store.session.accountEpoch,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_groupHeaderKey), findsNothing);
      expect(find.text('昨天逾期作业'), findsNothing);
      await store.home.saveHomeFilters(
        const HomeFilters(),
        store.session.accountEpoch,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('已逾期 1 项，收起'), findsOneWidget);
      expect(find.text('昨天逾期作业'), findsOneWidget);
    },
  );

  for (final order in const [
    HomeSortOrder.deadlineAsc,
    HomeSortOrder.deadlineDesc,
  ]) {
    testWidgets(
      'FB-005 collapsed overdue group stays at the bottom with $order',
      (tester) async {
        await mountHome(
          tester,
          assignments: [
            _work('far', title: '远期作业', due: now.add(const Duration(days: 10))),
            _work('soon', title: '近期作业', due: now.add(const Duration(days: 1))),
            _work(
              'over-1',
              title: '昨天逾期作业',
              due: now.subtract(const Duration(days: 1)),
            ),
            _work(
              'over-2',
              title: '上周逾期作业',
              due: now.subtract(const Duration(days: 8)),
            ),
          ],
          manualEntries: [
            ManualEntry(
              id: 'm-over',
              title: '逾期手动待办',
              kind: ManualEntry.kindTodo,
              at: now.subtract(const Duration(days: 3)),
            ),
            ManualEntry(
              id: 'm-soon',
              title: '近期手动待办',
              kind: ManualEntry.kindTodo,
              at: now.add(const Duration(days: 2)),
            ),
          ],
          filters: HomeFilters(sortOrder: order),
        );

        final header = find.byKey(_groupHeaderKey);
        expect(header, findsOneWidget);
        expect(
          find.descendant(of: header, matching: find.text('已逾期 3 项')),
          findsOneWidget,
        );
        // Collapsed: the group header is the last row, under every visible row.
        final headerBottom = tester.getBottomLeft(header).dy;
        for (final title in const ['远期作业', '近期作业', '近期手动待办']) {
          expect(
            tester.getBottomLeft(find.text(title)).dy,
            lessThan(headerBottom),
            reason: '$order: $title must sit above the overdue group',
          );
        }

        // Expanded: every overdue row still sits under every non-overdue row.
        await tester.tap(header);
        await tester.pumpAndSettle();
        final latestRegular = ['远期作业', '近期作业', '近期手动待办']
            .map((title) => tester.getBottomLeft(find.text(title)).dy)
            .reduce((tallest, bottom) => tallest > bottom ? tallest : bottom);
        for (final title in const ['昨天逾期作业', '上周逾期作业', '逾期手动待办']) {
          expect(
            tester.getTopLeft(find.text(title)).dy,
            greaterThan(latestRegular),
            reason: '$order: $title must stay at the bottom',
          );
        }
      },
    );
  }

  testWidgets(
    'expanded state resets to collapsed when switching to another account',
    (tester) async {
      final aFuture = _work(
        'a-future',
        title: 'A未来作业',
        due: now.add(const Duration(days: 1)),
      );
      final aOverdue = _work(
        'a-over',
        title: 'A逾期作业',
        due: now.subtract(const Duration(days: 1)),
      );
      final bOverdue = _work(
        'b-over',
        title: 'B逾期作业',
        due: now.subtract(const Duration(days: 2)),
      );

      final repo = LocalAssignmentRepository();
      await repo.activateAccount('account-b');
      await repo.mergeAndSave([bOverdue]);
      await repo.activateAccount('account-a');
      await repo.mergeAndSave([aFuture, aOverdue]);

      final session = _SwitchSession()..account = 'account-a';
      final client = _SwitchClient({
        'account-a': [aFuture, aOverdue],
        'account-b': [bOverdue],
      })..cookieOwner = 'account-a';
      final store = _Store(
        sessionStore: session,
        repository: repo,
        chaoxingClient: client,
        clock: () => now,
      );
      addTearDown(store.dispose);

      await store.restoreSession();
      final epochA = store.session.accountEpoch;

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1400);
      addTearDown(tester.view.reset);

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

      expect(find.text('A逾期作业'), findsNothing);
      await tester.tap(find.byKey(_groupHeaderKey));
      await tester.pumpAndSettle();
      expect(find.text('A逾期作业'), findsOneWidget);
      expect(find.bySemanticsLabel('已逾期 1 项，收起'), findsOneWidget);

      await store.session.loginChaoxing(
        account: 'account-b',
        password: 'pw',
        agreementAccepted: true,
      );
      await tester.pumpAndSettle();

      expect(store.session.accountEpoch, greaterThan(epochA));
      expect(find.byKey(_groupHeaderKey), findsOneWidget);
      expect(find.bySemanticsLabel('已逾期 1 项，展开'), findsOneWidget);
      expect(find.text('B逾期作业'), findsNothing);
    },
  );

  testWidgets(
    'expanded state survives scrolling off-screen and switching tabs within same account',
    (tester) async {
      final session = f.Session()..account = 'account-same';
      final store = _Store(sessionStore: session, clock: () => now);
      addTearDown(store.dispose);

      final futureItems = [
        for (var i = 0; i < 12; i++)
          _work(
            'future-$i',
            title: '未来作业 $i',
            due: now.add(Duration(days: i + 1, hours: 1)),
          ),
      ];
      final overdueItem = _work(
        'same-over',
        title: '同账号逾期作业',
        due: now.subtract(const Duration(days: 1)),
      );

      await store.restoreSession();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .activateAccount('account-same');
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([...futureItems, overdueItem]);
      await store.restoreSession();

      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          ShellRoute(
            builder: (_, __, child) =>
                AppShell(scope: store, clock: () => now, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (_, __) => AssignmentListScreen(clock: () => now),
              ),
              GoRoute(path: '/calendar', builder: (_, __) => const SizedBox()),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 560);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Off-screen at first, then scroll down to reveal and expand.
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(_groupHeaderKey),
        260,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_groupHeaderKey));
      await tester.pumpAndSettle();
      expect(find.text('同账号逾期作业'), findsOneWidget);

      // Scroll back to the very top so the lazy overdue item is disposed.
      await tester.scrollUntilVisible(
        find.text('未来作业 0'),
        -300,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(_groupHeaderKey), findsNothing);

      // Scroll back down: still expanded.
      await tester.scrollUntilVisible(
        find.text('同账号逾期作业'),
        260,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('已逾期 1 项，收起'), findsOneWidget);
      expect(find.text('同账号逾期作业'), findsOneWidget);

      // Switch to calendar tab (unmounts home) and back: still expanded.
      await tester.tap(find.text('日历'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('首页'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('同账号逾期作业'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('已逾期 1 项，收起'), findsOneWidget);
      expect(find.text('同账号逾期作业'), findsOneWidget);
    },
  );

  testWidgets('expanded state is not persisted across a fresh store instance', (
    tester,
  ) async {
    final overdueItem = _work(
      'restart-over',
      title: '重启后逾期作业',
      due: now.subtract(const Duration(days: 1)),
    );
    await mountHome(tester, assignments: [overdueItem]);

    await tester.tap(find.byKey(_groupHeaderKey));
    await tester.pumpAndSettle();
    expect(find.text('重启后逾期作业'), findsOneWidget);

    // Mount a fresh store without calling resetHomeOverdueGroupExpandedForTesting.
    await mountHome(tester, assignments: [overdueItem]);
    expect(find.bySemanticsLabel('已逾期 1 项，展开'), findsOneWidget);
    expect(find.text('重启后逾期作业'), findsNothing);
  });

  testWidgets(
    'FB-005 ordinary home excludes ended campus exams and past-term MOOC homework while campus store keeps them',
    (tester) async {
      final fixedNow = DateTime.utc(2026, 12, 12, 4); // 2026-12-12 12:00 CST
      const studentId = 'campus-fb005';
      final endedExam = CampusEntry(
        id: '11111111111111111111111111111111',
        title: '教务已结束考试',
        subtitle: '一教101',
        startAt: fixedNow.subtract(const Duration(hours: 2)),
        endAt: fixedNow.subtract(const Duration(hours: 1)),
        eventKind: CampusEventKind.exam,
      );
      final endedQuiz = CampusEntry(
        id: '22222222222222222222222222222222',
        title: '慕课已结束测验',
        subtitle: '大学物理',
        details: const {'类别': '测验'},
        startAt: fixedNow.subtract(const Duration(hours: 2)),
        endAt: fixedNow.subtract(const Duration(hours: 1)),
        eventKind: CampusEventKind.mooc,
      );
      final pastMoocHw = CampusEntry(
        id: '33333333333333333333333333333333',
        title: '往期慕课作业',
        subtitle: '操作系统',
        details: const {'类别': '作业'},
        endAt: DateTime.utc(2026, 8, 31, 15, 59, 59, 999),
        eventKind: CampusEventKind.mooc,
      );
      final currentMoocOverdue = CampusEntry(
        id: '44444444444444444444444444444444',
        title: '本学期逾期慕课作业',
        subtitle: '操作系统',
        details: const {'类别': '作业'},
        endAt: fixedNow.subtract(const Duration(days: 1)),
        eventKind: CampusEventKind.mooc,
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 1,
          owner: AccountIdentity.hash(studentId),
          unbindingPending: false,
          showSchedule: false,
          datasets: {
            CampusSource.exams: (
              at: fixedNow,
              data: CampusDataset(entries: [endedExam]),
            ),
            CampusSource.mooc: (
              at: fixedNow,
              data: CampusDataset(
                entries: [endedQuiz, pastMoocHw, currentMoocOverdue],
              ),
            ),
          },
        ),
      );
      final campus = createLocalCampusController(
        credentials: _CampusCredentials(
          const CampusCredentials(studentId: studentId, password: 'pw'),
        ),
        clock: () => fixedNow,
      );
      addTearDown(campus.dispose);
      await campus.restore();
      expect(
        campus.events.map((e) => e.title),
        unorderedEquals(['教务已结束考试', '慕课已结束测验', '往期慕课作业', '本学期逾期慕课作业']),
      );

      final cxFuture = _work(
        'cx-future',
        title: '学习通明天作业',
        due: fixedNow.add(const Duration(days: 1)),
      );
      final cxCurrentOver = _work(
        'cx-cur-over',
        title: '学习通本学期逾期',
        due: fixedNow.subtract(const Duration(days: 1)),
      );
      final manualOldTodo = ManualEntry(
        id: 'm-old-todo',
        title: '手动旧待办',
        kind: ManualEntry.kindTodo,
        at: DateTime.utc(2026, 8, 15, 4),
      );

      final store = await mountHome(
        tester,
        assignments: [cxFuture, cxCurrentOver],
        manualEntries: [manualOldTodo],
        campusController: campus,
        clockNow: fixedNow,
      );
      // Local records only track Chaoxing coursework, not campus or manual.
      expect(
        store.home.localRecordGroups.map((g) => g.primary.title),
        unorderedEquals(['学习通明天作业', '学习通本学期逾期']),
      );

      // Expected fixed home overdue count: cxCurrentOver + currentMoocOverdue + manualOldTodo = 3.
      expect(find.bySemanticsLabel('已逾期 3 项，展开'), findsOneWidget);
      await tester.tap(find.byKey(_groupHeaderKey));
      await tester.pumpAndSettle();
      expect(find.text('学习通本学期逾期'), findsOneWidget);
      expect(find.text('本学期逾期慕课作业'), findsOneWidget);
      expect(find.text('手动旧待办'), findsOneWidget);
      expect(find.text('教务已结束考试'), findsNothing);
      expect(find.text('慕课已结束测验'), findsNothing);
      expect(find.text('往期慕课作业'), findsNothing);

      // Source pages /campus/exams and /campus/mooc still render all 3 with completed=false.
      expect(
        campus.data(CampusSource.exams)!.entries.single.completed,
        isFalse,
      );
      expect(
        campus.data(CampusSource.mooc)!.entries.every((e) => !e.completed),
        isTrue,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(controller: campus, source: CampusSource.exams),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('教务已结束考试'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          home: CampusScreen(controller: campus, source: CampusSource.mooc),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('慕课已结束测验'), findsOneWidget);
      expect(find.text('往期慕课作业'), findsOneWidget);
      expect(find.text('本学期逾期慕课作业'), findsOneWidget);
    },
  );

  testWidgets(
    'FB-005 shows no empty overdue header when only excluded campus entries exist and drops ended exam on minute tick',
    (tester) async {
      var currentNow = DateTime.utc(2026, 12, 12, 3, 59); // 11:59 CST
      const studentId = 'campus-fb005-tick';
      final endingExam = CampusEntry(
        id: '55555555555555555555555555555555',
        title: '12点整结束考试',
        subtitle: '二教202',
        startAt: currentNow.subtract(const Duration(hours: 1)),
        endAt: DateTime.utc(2026, 12, 12, 4, 0), // 12:00 CST
        eventKind: CampusEventKind.exam,
      );
      final pastMoocHw = CampusEntry(
        id: '66666666666666666666666666666666',
        title: '往期仅存在慕课作业',
        subtitle: '编译原理',
        details: const {'类别': '作业'},
        endAt: DateTime.utc(2026, 8, 31, 15, 59, 59, 999),
        eventKind: CampusEventKind.mooc,
      );
      await TestStorageSeeder.seedThroughRepositories(
        campusSnapshot: CampusLocalSnapshot(
          epoch: 1,
          owner: AccountIdentity.hash(studentId),
          unbindingPending: false,
          showSchedule: false,
          datasets: {
            CampusSource.exams: (
              at: currentNow,
              data: CampusDataset(entries: [endingExam]),
            ),
            CampusSource.mooc: (
              at: currentNow,
              data: CampusDataset(entries: [pastMoocHw]),
            ),
          },
        ),
      );
      final campus = createLocalCampusController(
        credentials: _CampusCredentials(
          const CampusCredentials(studentId: studentId, password: 'pw'),
        ),
        clock: () => currentNow,
      );
      addTearDown(campus.dispose);
      await campus.restore();

      await mountHome(
        tester,
        assignments: [
          _work(
            'cx-future',
            title: '学习通未逾期作业',
            due: currentNow.add(const Duration(days: 1)),
          ),
        ],
        campusController: campus,
        clockNow: currentNow,
        clock: () => currentNow,
      );
      expect(find.byKey(_groupHeaderKey), findsNothing);
      expect(find.text('12点整结束考试'), findsOneWidget);
      expect(find.text('往期仅存在慕课作业'), findsNothing);

      // Advance clock across 12:00 CST and pump 1 minute so minute-boundary tick rebuilds.
      currentNow = DateTime.utc(2026, 12, 12, 4, 0);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('12点整结束考试'), findsNothing);
      expect(find.byKey(_groupHeaderKey), findsNothing);
    },
  );
}
