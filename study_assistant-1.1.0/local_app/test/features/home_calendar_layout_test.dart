import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:journal_core/journal_core.dart';

import '../support/test_assembler.dart';

final _fixedNow = DateTime.utc(2026, 11, 20, 4);

class _Store extends TestJournalScope {
  _Store(this.records, {DateTime Function()? clock})
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(
          clock: clock ?? (() => _fixedNow),
        ),
        widgetSnapshotService: WidgetSnapshotService(
          clock: clock ?? (() => _fixedNow),
        ),
        clock: clock ?? (() => _fixedNow),
      ) {
    bindOverrides(
      home: _LayoutHomeView(controllers!.home, this),
      courses: _LayoutCoursesView(controllers!.courses, this),
    );
  }
  final List<Assignment> records;
  int saves = 0;
}

class _LayoutHomeView extends DelegatingHomeCourseworkFeed {
  _LayoutHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  List<Assignment> get homeDisplayAssignments => _owner.records;
  @override
  List<Assignment> get courseAssignments => _owner.records;
  @override
  List<Assignment> get homeCatalogAssignments => _owner.records;
  @override
  Future<bool> saveHomeFilters(HomeFilters next, int expectedEpoch) async {
    _owner.saves++;
    _owner.replaceHomeFiltersForTest(next);
    return true;
  }
}

class _LayoutCoursesView extends DelegatingCourseCatalogActions {
  _LayoutCoursesView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;

  @override
  List<Assignment> get courseAssignments => _owner.records;
}

Assignment _exam(String id, {DateTime? start, String course = 'A'}) =>
    Assignment(
      id: 'cx:exam:c:k:$id',
      source: AssignmentSource.exam,
      courseName: course,
      title: id,
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: _fixedNow,
      exam: ExamInfo(
        examId: id,
        courseId: 'c',
        clazzId: 'k',
        startAt: start,
        startTrusted: start != null,
      ),
    );

Assignment _work(String id, {DateTime? deadline}) => Assignment(
  id: 'cx:work:c:k:$id',
  courseName: 'A',
  title: id,
  deadlineAt: deadline,
  requirementsText: '',
  status: 'pending',
  deadlineReadFailed: deadline == null,
  lastSyncedAt: _fixedNow,
);

Future<void> _home(
  WidgetTester tester,
  _Store store, {
  double scale = 1,
  DateTime Function()? clock,
}) async {
  await tester.pumpWidget(
    JournalScope(
      data: store,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: AssignmentListScreen(clock: clock ?? (() => _fixedNow)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));
  setUp(() => TestStorageSeeder.empty());

  testWidgets('notice-only wall date participates in chronological sorting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.utc(2026, 11, 16);
    final notice = Assignment(
      id: 'cx:examNotice:inbox:n',
      source: AssignmentSource.exam,
      title: '通知合成考试',
      courseName: '合成课程',
      deadlineAt: null,
      requirementsText: '考试时间：11-16 07:06:00 至 11-30 07:06:31',
      status: 'unknown',
      lastSyncedAt: now,
      exam: ExamInfo(examId: 'n', noticeOnly: true),
    );
    final store = _Store([
      _work('work', deadline: DateTime.utc(2026, 12, 2)),
      notice,
    ]);
    addTearDown(store.dispose);
    await _home(tester, store, clock: () => now);
    expect(find.text('11月16日–11月30日'), findsOneWidget);
    expect(find.text('07:06'), findsOneWidget);
    expect(find.textContaining('考试时间：'), findsNothing);
    final cards = tester
        .widgetList<AssignmentCard>(find.byType(AssignmentCard))
        .toList();
    expect(cards.map((c) => c.assignment.title), ['通知合成考试', 'work']);
    expect(notice.timelineAt, isNull);
    expect(notice.timelineTrusted, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final sort in [HomeSortOrder.deadlineAsc, HomeSortOrder.deadlineDesc]) {
    testWidgets('mixed exams keep unknown dates last for ${sort.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final later = _fixedNow.add(const Duration(days: 2));
      final store = _Store([
        _exam('unknown'),
        _work('work', deadline: later),
        _exam('dated', start: later.subtract(const Duration(days: 1))),
      ])..replaceHomeFiltersForTest(HomeFilters(sortOrder: sort));
      addTearDown(store.dispose);
      await _home(tester, store);
      expect(find.textContaining('考试时间未知'), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      expect(find.text('unknown'), findsOneWidget);
      final expected = sort == HomeSortOrder.deadlineAsc
          ? ['dated', 'work', 'unknown']
          : ['work', 'dated', 'unknown'];
      final cards = tester
          .widgetList<AssignmentCard>(find.byType(AssignmentCard))
          .toList();
      expect(cards.map((c) => c.assignment.title), expected);
      for (final card in cards) {
        expect(card.examSources, same(store.records));
      }
      expect(find.text('归档'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('course order precedes date certainty', (tester) async {
    final store =
        _Store([
          _exam(
            'dated-B',
            course: 'B',
            start: _fixedNow.add(const Duration(days: 1)),
          ),
          _exam('unknown-A'),
        ])..replaceHomeFiltersForTest(
          const HomeFilters(sortOrder: HomeSortOrder.courseName),
        );
    addTearDown(store.dispose);
    await _home(tester, store);
    expect(
      tester
          .widgetList<AssignmentCard>(find.byType(AssignmentCard))
          .map((c) => c.assignment.title),
      ['unknown-A', 'dated-B'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'legacy exam scope includes dated exams and never saves preferences',
    (tester) async {
      final store =
          _Store([
            _exam('unknown'),
            _exam('dated', start: _fixedNow.add(const Duration(days: 1))),
            _work('work'),
          ])..replaceHomeFiltersForTest(
            const HomeFilters(
              query: 'saved-search',
              type: AssignmentTypeFilter.homework,
            ),
          );
      addTearDown(store.dispose);
      final saved = store.home.homeFilters.encode();
      final router = GoRouter(
        initialLocation: '/assignments?scope=examUnknown',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (_, __) =>
                Scaffold(body: AssignmentListScreen(clock: () => _fixedNow)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('assignment-recovery-scope'));
      expect(
        find.descendant(of: header, matching: find.text('考试')),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: header, matching: find.byType(Card)),
        findsNothing,
      );
      expect(
        find.descendant(of: header, matching: find.byType(Card)),
        findsNothing,
      );
      expect(find.text('unknown'), findsOneWidget);
      expect(find.text('dated'), findsOneWidget);
      expect(find.text('work'), findsNothing);
      await tester.tap(find.text('返回全部'));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(store.home.homeFilters.encode(), saved);
      expect(store.saves, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'recovery scope header stays compact without overflow at 320dp and 2x text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _Store([_work('uncertain')]);
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation:
            '/assignments?${AssignmentRecoveryScope.queryParameter}=${AssignmentRecoveryScope.deadlinePending.queryValue}',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (_, __) =>
                Scaffold(body: AssignmentListScreen(clock: () => _fixedNow)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: JournalScope(
            data: store,
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final header = find.byKey(const ValueKey('assignment-recovery-scope'));
      expect(header, findsOneWidget);
      expect(
        find.descendant(of: header, matching: find.text('截止时间未知')),
        findsOneWidget,
      );
      expect(find.textContaining('共 1 项'), findsOneWidget);
      expect(find.text('返回全部').hitTestable(), findsOneWidget);
      expect(
        find.ancestor(of: header, matching: find.byType(Card)),
        findsNothing,
      );
      expect(
        find.descendant(of: header, matching: find.byType(Card)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'calendar removes unknown exam entry but retains homework recovery',
    (tester) async {
      final store = _Store([_exam('unknown'), _work('uncertain')]);
      addTearDown(store.dispose);
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            home: Scaffold(body: CalendarScreen(clock: () => _fixedNow)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('calendar-deadline-pending-scope')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const ValueKey('calendar-deadline-pending-scope')),
        findsOneWidget,
      );
      expect(find.textContaining('考试时间未知'), findsNothing);
      expect(find.text('查看考试'), findsNothing);
      expect(find.byType(ExpansionTile), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final completed in [0, 1, 2]) {
    testWidgets(
      'plan summary counts all today plans at narrow large text ($completed)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final today = PersonalWorkspace.dayKey(_fixedNow);
        final store = _Store([])
          ..replacePersonalForTest(
            PersonalWorkspace(
              plans: [
                DailyPlanItem('a', today, 20, done: completed >= 1),
                DailyPlanItem('b', today, 30, done: completed >= 2),
                const DailyPlanItem('past', '2000-01-01', 15),
              ],
            ),
          )
          ..replaceHomeFiltersForTest(const HomeFilters(query: 'unmatched'));
        addTearDown(store.dispose);
        await _home(tester, store, scale: 2);
        expect(find.text('今日计划 · 已完成$completed/2'), findsOneWidget);
        expect(find.byKey(const ValueKey('home-agenda-entry')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-plan-entry')), findsNothing);
        expect(find.textContaining('预计'), findsNothing);
        expect(find.textContaining('选两三份'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'empty plan has a 48dp toolbar agenda entry and more menu opens plan',
    (tester) async {
      final store = _Store([]);
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (_, __) =>
                Scaffold(body: AssignmentListScreen(clock: () => _fixedNow)),
          ),
          GoRoute(
            path: '/agenda',
            builder: (_, __) => Scaffold(
              appBar: AppBar(title: const Text('agenda-page')),
              body: const SizedBox(),
            ),
          ),
          GoRoute(
            path: '/plan',
            builder: (_, __) => const Scaffold(body: Text('plan-page')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final entry = find.byKey(const ValueKey('home-agenda-entry'));
      expect(tester.getSize(entry).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(entry).height, greaterThanOrEqualTo(48));
      expect(find.byKey(const ValueKey('home-plan-summary')), findsNothing);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.text('agenda-page'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('每日计划'));
      await tester.pumpAndSettle();
      expect(find.text('plan-page'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'scrolled home sliver header opens agenda and hides in recovery scope',
    (tester) async {
      final now = _fixedNow;
      final store = _Store([
        for (var i = 0; i < 12; i++)
          _work('item-$i', deadline: now.add(Duration(days: i + 1))),
      ]);
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (_, __) =>
                Scaffold(body: AssignmentListScreen(clock: () => _fixedNow)),
          ),
          GoRoute(
            path: '/agenda',
            builder: (_, __) => Scaffold(
              appBar: AppBar(title: const Text('agenda-sliver-page')),
              body: const SizedBox(),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
      await tester.pumpAndSettle();

      final sliverAgenda = find.byKey(
        const ValueKey('home-sliver-agenda-entry'),
      );
      expect(sliverAgenda, findsOneWidget);
      await tester.tap(sliverAgenda);
      await tester.pumpAndSettle();
      expect(find.text('agenda-sliver-page'), findsOneWidget);

      final recoveryStore = _Store([
        for (var i = 0; i < 12; i++) _exam('unknown-$i'),
      ]);
      addTearDown(recoveryStore.dispose);
      final recoveryRouter = GoRouter(
        initialLocation:
            '/assignments?${AssignmentRecoveryScope.queryParameter}=${AssignmentRecoveryScope.examUnknown.queryValue}',
        routes: [
          GoRoute(
            path: '/assignments',
            builder: (_, __) =>
                Scaffold(body: AssignmentListScreen(clock: () => _fixedNow)),
          ),
        ],
      );
      addTearDown(recoveryRouter.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: recoveryStore,
          child: MaterialApp.router(routerConfig: recoveryRouter),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home-sliver-agenda-entry')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'home header 4 action buttons keep 48dp width and never collide icon with label at 2.0x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = _Store([]);
      addTearDown(store.dispose);

      for (final scale in [1.0, 2.0]) {
        await _home(tester, store, scale: scale);
        expect(tester.takeException(), isNull, reason: 'scale=$scale');

        final actionSpecs = <(String, Finder, IconData)>[
          (
            '待办',
            find.byKey(const ValueKey('home-agenda-entry')),
            Icons.checklist_rounded,
          ),
          (
            '刷新',
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == '刷新作业',
            ),
            Icons.sync_rounded,
          ),
          (
            '音效',
            find.byKey(const ValueKey('home-sound-toggle')),
            Icons.volume_up_rounded,
          ),
          (
            '更多',
            find.byKey(const ValueKey('home-more-menu')),
            Icons.more_horiz_rounded,
          ),
        ];

        for (final (label, finder, iconData) in actionSpecs) {
          expect(finder, findsOneWidget, reason: '$label @ $scale');
          final size = tester.getSize(finder);
          expect(
            size.width,
            greaterThanOrEqualTo(48.0),
            reason: '$label width @ $scale',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(48.0),
            reason: '$label height @ $scale',
          );

          final iconRect = tester.getRect(find.byIcon(iconData));
          final labelRect = tester.getRect(find.text(label));
          expect(
            labelRect.top,
            greaterThanOrEqualTo(iconRect.bottom + 2.0),
            reason: '$label icon/label gap @ $scale',
          );
        }
      }

      await tester.tap(find.byKey(const ValueKey('home-more-menu')));
      await tester.pumpAndSettle();
      expect(find.text('每日计划'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
