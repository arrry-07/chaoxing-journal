import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Inject failures at the same preference boundary as the existing repository tests.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class Session extends SecureSessionStore {
  String? account = 'A';
  @override
  Future<String?> readChaoxingAccount() async => account;
  @override
  Future<String?> readChaoxingDisplayName() async => '合成测试';
  @override
  Future<String?> readChaoxingAvatarUrl() async => null;
  @override
  Future<void> clear() async {
    account = null;
  }
}

class FailingPreferences extends InMemorySharedPreferencesStore {
  FailingPreferences(super.data) : super.withData();
  @override
  Future<bool> setValue(String type, String key, Object value) =>
      key == 'flutter.home_filters_v1'
      ? Future.value(false)
      : super.setValue(type, key, value);
}

JournalControllers makeStore(Session session) =>
    JournalTestHarness.createControllers(
      sessionStore: session,
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
Assignment work(DateTime due) => Assignment(
  id: 'cx:work:c:k:1',
  courseName: '数学',
  title: '数学练习',
  deadlineAt: due,
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: DateTime.now(),
);

Future<void> tapSheetOption(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.autoSyncDisabled());

  test(
    'sort and filters survive restart A B A and same-account restore',
    () async {
      final session = Session();
      final a = makeStore(session);
      addTearDown(a.dispose);
      await a.restoreSession();
      expect(
        await a.home.saveHomeFilters(
          const HomeFilters(
            query: '数学',
            courseKey: 'c:k',
            deadline: AssignmentDeadlineFilter.notExpired,
            sortOrder: HomeSortOrder.deadlineDesc,
          ),
          a.session.accountEpoch,
        ),
        true,
      );
      final restored = makeStore(session);
      addTearDown(restored.dispose);
      await restored.restoreSession();
      expect(restored.home.homeFilters.query, '数学');
      expect(
        restored.home.homeFilters.deadline,
        AssignmentDeadlineFilter.notExpired,
      );
      expect(restored.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      final repo = LocalAssignmentRepository();
      expect(
        (await repo.loadHomeFilters()).sortOrder,
        HomeSortOrder.deadlineDesc,
      );
      await repo.activateAccount('A');
      expect(
        (await repo.loadHomeFilters()).sortOrder,
        HomeSortOrder.deadlineDesc,
      );
      await repo.activateAccount('B');
      session.account = 'B';
      await restored.restoreSession();
      expect(restored.home.homeFilters.query, '');
      await restored.home.saveHomeFilters(
        const HomeFilters(query: '英语', sortOrder: HomeSortOrder.courseName),
        restored.session.accountEpoch,
      );
      await repo.activateAccount('A');
      session.account = 'A';
      await restored.restoreSession();
      expect(restored.home.homeFilters.query, '数学');
      expect(
        restored.home.homeFilters.deadline,
        AssignmentDeadlineFilter.notExpired,
      );
      expect(restored.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      await restored.session.logout();
      expect(restored.home.homeFilters.query, '');
      expect(restored.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);
      await repo.activateAccount('B');
      expect((await repo.loadHomeFilters()).query, '');
      expect(
        (await repo.loadHomeFilters()).sortOrder,
        HomeSortOrder.deadlineAsc,
      );
    },
  );

  test('legacy noDeadline preference migrates to notExpired', () {
    final legacy = HomeFilters.decode('{"query":"","deadline":"noDeadline"}');
    final newer = HomeFilters.decode(
      const HomeFilters(deadline: AssignmentDeadlineFilter.notExpired).encode(),
    );
    expect(legacy.deadline, AssignmentDeadlineFilter.notExpired);
    expect(newer.deadline, AssignmentDeadlineFilter.notExpired);
  });
  test('todo type round-trips and unknown types fall back to all', () {
    final todo = HomeFilters.decode(
      const HomeFilters(
        type: AssignmentTypeFilter.todo,
        courseKey: 'c:k',
      ).encode(),
    );
    expect(todo.type, AssignmentTypeFilter.todo);
    expect(todo.courseKey, 'c:k');

    final unknown = HomeFilters.decode(
      '{"query":"","courseKey":"c:k","deadline":"all","type":"futureKind"}',
    );
    expect(unknown.type, AssignmentTypeFilter.all);
    expect(unknown.courseKey, 'c:k');
  });
  test('malformed preferences safely use defaults', () async {
    for (final raw in [
      null,
      '{bad',
      '[]',
      '{"query":4}',
      '{"query":"x","deadline":"removed"}',
      '{"query":"x","courseKey":2,"deadline":"all"}',
    ]) {
      expect(HomeFilters.decode(raw).query, '');
      expect(HomeFilters.decode(raw).deadline, AssignmentDeadlineFilter.all);
      expect(HomeFilters.decode(raw).sortOrder, HomeSortOrder.deadlineAsc);
    }
    TestStorageSeeder.seedRaw({'home_filters_v1': 42});
    expect((await LocalAssignmentRepository().loadHomeFilters()).query, '');
  });

  test('legacy deadline values migrate without discarding other fields', () {
    final next7Days = HomeFilters.decode(
      '{"query":" 数学 ","courseKey":"c:k","deadline":"next7Days"}',
    );
    expect(next7Days.query, '数学');
    expect(next7Days.courseKey, 'c:k');
    expect(next7Days.deadline, AssignmentDeadlineFilter.next7Days);
    expect(next7Days.sortOrder, HomeSortOrder.deadlineAsc);

    final unknown = HomeFilters.decode(
      '{"query":"英语","courseKey":"b:k","deadline":"next30Days","sortOrder":"removed"}',
    );
    expect(unknown.query, '英语');
    expect(unknown.courseKey, 'b:k');
    expect(unknown.deadline, AssignmentDeadlineFilter.all);
    expect(unknown.sortOrder, HomeSortOrder.deadlineAsc);

    final uncertain = HomeFilters.decode(
      '{"query":"语文","courseKey":"a:k","deadline":"uncertain","sortOrder":"title"}',
    );
    expect(uncertain.query, '语文');
    expect(uncertain.courseKey, 'a:k');
    expect(uncertain.deadline, AssignmentDeadlineFilter.all);
    expect(uncertain.sortOrder, HomeSortOrder.deadlineAsc);

    final encoded = const HomeFilters(
      query: '语文',
      courseKey: 'a:k',
      deadline: AssignmentDeadlineFilter.overdue,
      sortOrder: HomeSortOrder.title,
    ).encode();
    final decoded = HomeFilters.decode(encoded);
    expect(decoded.query, '语文');
    expect(decoded.courseKey, 'a:k');
    expect(decoded.deadline, AssignmentDeadlineFilter.overdue);
    expect(decoded.sortOrder, HomeSortOrder.deadlineAsc);
  });

  test('next7Days summary filter persists across save and reload', () async {
    final session = Session();
    final store = makeStore(session);
    addTearDown(store.dispose);
    await store.restoreSession();
    expect(
      await store.home.saveHomeFilters(
        const HomeFilters(deadline: AssignmentDeadlineFilter.next7Days),
        store.session.accountEpoch,
      ),
      isTrue,
    );
    expect(store.home.homeFilters.deadline, AssignmentDeadlineFilter.next7Days);
    final reopened = makeStore(session);
    addTearDown(reopened.dispose);
    await reopened.restoreSession();
    expect(
      reopened.home.homeFilters.deadline,
      AssignmentDeadlineFilter.next7Days,
    );
    expect(
      await reopened.home.saveHomeFilters(
        const HomeFilters(deadline: AssignmentDeadlineFilter.all),
        reopened.session.accountEpoch,
      ),
      isTrue,
    );
    expect(reopened.home.homeFilters.deadline, AssignmentDeadlineFilter.all);
  });

  test(
    'failed saving preserves last applied filters and reports failure',
    () async {
      final s = makeStore(Session());
      addTearDown(s.dispose);
      await s.restoreSession();
      await s.home.saveHomeFilters(
        const HomeFilters(query: '原条件', sortOrder: HomeSortOrder.courseName),
        s.session.accountEpoch,
      );
      final prefs = await SharedPreferences.getInstance();
      SharedPreferencesStorePlatform.instance = FailingPreferences({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      });
      expect(
        await s.home.saveHomeFilters(
          const HomeFilters(query: '新条件', sortOrder: HomeSortOrder.title),
          s.session.accountEpoch,
        ),
        false,
      );
      expect(s.home.homeFilters.query, '原条件');
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.courseName);
      expect(s.session.error, isNotNull);
      expect(
        (await LocalAssignmentRepository().loadHomeFilters()).query,
        '原条件',
      );
      expect(
        (await LocalAssignmentRepository().loadHomeFilters()).sortOrder,
        HomeSortOrder.courseName,
      );
    },
  );

  test(
    'relative deadline is reevaluated and stale account epoch cannot write',
    () async {
      final s = makeStore(Session());
      addTearDown(s.dispose);
      await s.restoreSession();
      final epoch = s.session.accountEpoch;
      await s.session.logout();
      expect(
        await s.home.saveHomeFilters(const HomeFilters(query: 'stale'), epoch),
        false,
      );
      final now = DateTime(2026, 11, 10, 12);
      final a = work(now.add(const Duration(days: 8)));
      expect(
        AssignmentQuery.filterHome(
          [a],
          deadline: AssignmentDeadlineFilter.next7Days,
          now: now,
        ),
        isEmpty,
      );
      expect(
        AssignmentQuery.filterHome(
          [a],
          deadline: AssignmentDeadlineFilter.next7Days,
          now: now.add(const Duration(days: 2)),
        ),
        hasLength(1),
      );
    },
  );

  testWidgets('missing course stays selected and write failure is visible', (
    t,
  ) async {
    final s = makeStore(Session());
    addTearDown(s.dispose);
    await s.restoreSession();
    await s.home.saveHomeFilters(
      const HomeFilters(query: '原条件', courseKey: 'private:class'),
      s.session.accountEpoch,
    );
    final prefs = await SharedPreferences.getInstance();
    SharedPreferencesStorePlatform.instance = FailingPreferences({
      for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
    });
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
    await t.pumpAndSettle();
    expect(find.text('已选课程（当前无可显示作业）'), findsOneWidget);
    expect(find.text('private:class'), findsNothing);
    await t.enterText(find.byType(TextField), '新条件');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('搜索、筛选与排序未能保存，请重试；原偏好已保留'), findsOneWidget);
    expect(s.home.homeFilters.query, '原条件');
    expect(s.home.homeFilters.courseKey, 'private:class');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sort panel actions remain usable at 320dp and 2x text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = makeStore(Session());
    addTearDown(store.dispose);
    await store.restoreSession();
    store.replaceAssignmentsForTest([
      work(DateTime.now().add(const Duration(days: 1))),
    ]);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(body: AssignmentListScreen()),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('搜索与筛选'));
    await tester.pumpAndSettle();
    expect(find.text('搜索、筛选与排序'), findsOneWidget);
    await tester.ensureVisible(find.text('清空筛选'));
    await tester.pump();
    await tester.ensureVisible(find.text('取消'));
    await tester.pump();
    await tester.ensureVisible(find.text('应用'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('home deadline picker includes 7-day window after all', (
    tester,
  ) async {
    final store = makeStore(Session());
    addTearDown(store.dispose);
    await store.restoreSession();
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await tester.tap(find.text('搜索与筛选'));
    await tester.pumpAndSettle();

    final chips = tester
        .widgetList<ChoiceChip>(
          find.byWidgetPredicate(
            (widget) =>
                widget is ChoiceChip &&
                widget.key is ValueKey<String> &&
                (widget.key as ValueKey<String>).value.startsWith('deadline-'),
          ),
        )
        .map((chip) => (chip.label as Text).data)
        .toList();
    expect(chips, ['全部', '7天内', '未逾期', '已逾期']);
    expect(find.text('未截止'), findsNothing);
    expect(find.text('30天内'), findsNothing);
    expect(find.text('期限待确认'), findsNothing);
    expect(find.text('无截止日期'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'applied sort survives navigation refresh and account cache clearing',
    (t) async {
      final s = makeStore(Session());
      addTearDown(s.dispose);
      await s.restoreSession();
      s.replaceAssignmentsForTest([
        work(DateTime.now().add(const Duration(days: 2))),
      ]);
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          ShellRoute(
            builder: (_, __, child) => AppShell(scope: s, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (_, __) => AssignmentListScreen(),
              ),
              for (final path in ['/calendar', '/stats', '/profile'])
                GoRoute(path: path, builder: (_, __) => const SizedBox()),
              GoRoute(
                path: '/assignments/:id',
                builder: (context, _) => Scaffold(
                  body: TextButton(
                    onPressed: () => context.pop(),
                    child: const Text('返回列表'),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('搜索与筛选'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '数学');
      await tapSheetOption(t, '未逾期');
      await tapSheetOption(t, '时间：远到近（考试按开考）');
      await tapSheetOption(t, '应用');
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      expect(find.byKey(const ValueKey('current-home-sort')), findsOneWidget);
      expect(find.text('时间远到近'), findsOneWidget);
      for (final tab in ['日历', '统计', '我的']) {
        await t.tap(find.text(tab));
        await t.pumpAndSettle();
        await t.tap(find.text('首页'));
        await t.pumpAndSettle();
        expect(find.text('已筛选 (2)'), findsOneWidget);
        expect(s.home.homeFilters.query, '数学');
        expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      }
      unawaited(router.push('/assignments/test'));
      await t.pumpAndSettle();
      await t.tap(find.text('返回列表'));
      await t.pumpAndSettle();
      await s.refreshAssignments();
      await t.pumpAndSettle();
      expect(s.home.homeFilters.deadline, AssignmentDeadlineFilter.notExpired);
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      s.replaceAssignmentsForTest([]);
      await t.pump();
      expect(s.home.homeFilters.query, '数学');
      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '不保存');
      await tapSheetOption(t, '按课程');
      await tapSheetOption(t, '清空筛选');
      await tapSheetOption(t, '取消');
      expect(s.home.homeFilters.query, '数学');
      expect(s.home.homeFilters.deadline, AssignmentDeadlineFilter.notExpired);
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();
      await tapSheetOption(t, '清空筛选');
      await tapSheetOption(t, '应用');
      expect(s.home.homeFilters.query, '');
      expect(s.home.homeFilters.deadline, AssignmentDeadlineFilter.all);
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineDesc);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'account change while sort panel is open cannot write old choice',
    (t) async {
      final session = Session();
      final s = makeStore(session);
      addTearDown(s.dispose);
      await s.restoreSession();
      await s.home.saveHomeFilters(
        const HomeFilters(sortOrder: HomeSortOrder.courseName),
        s.session.accountEpoch,
      );
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.text('搜索与筛选'));
      await t.pumpAndSettle();
      expect(find.text('搜索、筛选与排序'), findsOneWidget);
      await tapSheetOption(t, '时间：远到近（考试按开考）');

      session.account = 'B';
      await s.restoreSession();
      await t.pumpAndSettle();
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);

      await tapSheetOption(t, '应用');
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);

      final repo = LocalAssignmentRepository();
      await repo.activateAccount('A');
      expect(
        (await repo.loadHomeFilters()).sortOrder,
        HomeSortOrder.courseName,
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'filter sheet drops blocked course key and reads live course counts while open',
    (t) async {
      var now = DateTime.utc(2026, 11, 16, 2);
      final session = Session();
      final s = JournalTestHarness.createControllers(
        sessionStore: session,
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
        clock: () => now,
      );
      addTearDown(s.dispose);
      await s.restoreSession();

      final math = Assignment(
        id: 'cx:work:1:1:w1',
        courseName: '高等数学',
        title: '微积分作业',
        deadlineAt: now.add(const Duration(days: 2)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final englishSoon = Assignment(
        id: 'cx:work:2:2:w1',
        courseName: '大学英语',
        title: '英语短时作业',
        deadlineAt: now.add(const Duration(minutes: 30)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final englishLater = Assignment(
        id: 'cx:work:2:2:w2',
        courseName: '大学英语',
        title: '英语长时作业',
        deadlineAt: now.add(const Duration(days: 3)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      s.replaceAssignmentsForTest([math, englishSoon, englishLater]);
      await s.home.saveHomeFilters(
        const HomeFilters(
          courseKey: '1:1',
          deadline: AssignmentDeadlineFilter.notExpired,
        ),
        s.session.accountEpoch,
      );

      final prefs = await SharedPreferences.getInstance();
      SharedPreferencesStorePlatform.instance = FailingPreferences({
        for (final key in prefs.getKeys()) 'flutter.$key': prefs.get(key)!,
      });
      expect(
        await s.courses.setCourseBlockMode('1:1', CourseBlockMode.blocked),
        isTrue,
      );
      expect(s.home.termCatalog.isBlocked('1:1'), isTrue);
      expect(s.home.homeFilters.courseKey, '1:1');

      final updatedPrefs = await SharedPreferences.getInstance();
      SharedPreferencesStorePlatform.instance =
          InMemorySharedPreferencesStore.withData({
            for (final key in updatedPrefs.getKeys())
              'flutter.$key': updatedPrefs.get(key)!,
          });

      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            home: Scaffold(body: AssignmentListScreen(clock: () => now)),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();
      expect(find.text('全部课程'), findsOneWidget);
      await tapSheetOption(t, '应用');
      expect(s.home.homeFilters.courseKey, isNull);

      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();

      now = now.add(const Duration(hours: 1));
      final physics = Assignment(
        id: 'cx:work:3:3:w1',
        courseName: '大学物理',
        title: '物理实验',
        deadlineAt: now.add(const Duration(days: 2)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      s.replaceAssignmentsForTest([math, englishSoon, englishLater, physics]);
      await t.pumpAndSettle();

      final courseRow = find.byKey(const ValueKey('home-course-filter'));
      await t.ensureVisible(courseRow);
      await t.pumpAndSettle();
      await t.tap(courseRow);
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey('course-option-1:1')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-2:2')),
          matching: find.text('1 项'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-3:3')),
          matching: find.text('1 项'),
        ),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'sort menu blocks stale open before rebuild and stale selection across account switch',
    (t) async {
      final session = Session();
      final s = makeStore(session);
      addTearDown(s.dispose);
      await s.restoreSession();
      await s.home.saveHomeFilters(
        const HomeFilters(sortOrder: HomeSortOrder.courseName),
        s.session.accountEpoch,
      );
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.pumpAndSettle();

      // Account changes before the stale button rebuilds: tapping sort must not open the menu.
      session.account = 'B';
      await s.restoreSession();
      await t.tap(find.byKey(const ValueKey('current-home-sort')));
      await t.pumpAndSettle();
      expect(find.text('时间：远到近'), findsNothing);
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);

      // Menu opens on account A, then account switches to B before selection: neither A nor B is polluted.
      session.account = 'A';
      await s.restoreSession();
      await t.pumpAndSettle();
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.courseName);

      await t.tap(find.byKey(const ValueKey('current-home-sort')));
      await t.pumpAndSettle();
      expect(find.text('时间：远到近'), findsOneWidget);

      session.account = 'B';
      await s.restoreSession();
      await t.pumpAndSettle();
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);

      await t.tap(find.text('时间：远到近'));
      await t.pumpAndSettle();
      expect(s.home.homeFilters.sortOrder, HomeSortOrder.deadlineAsc);

      final repo = LocalAssignmentRepository();
      await repo.activateAccount('A');
      expect(
        (await repo.loadHomeFilters()).sortOrder,
        HomeSortOrder.courseName,
      );
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'open course picker sub-sheet updates counts live when store notifies',
    (t) async {
      var now = DateTime.utc(2026, 11, 16, 2);
      final session = Session();
      final s = _LiveCourseStore(sessionStore: session, clock: () => now);
      addTearDown(s.dispose);
      await s.restoreSession();

      final math1 = Assignment(
        id: 'cx:work:1:1:w1',
        courseName: '高等数学',
        title: '微积分一',
        deadlineAt: now.add(const Duration(days: 2)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final math2 = Assignment(
        id: 'cx:work:1:1:w2',
        courseName: '高等数学',
        title: '微积分二',
        deadlineAt: now.add(const Duration(days: 3)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final englishSoon = Assignment(
        id: 'cx:work:2:2:w1',
        courseName: '大学英语',
        title: '英语短时作业',
        deadlineAt: now.add(const Duration(minutes: 30)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final englishLater = Assignment(
        id: 'cx:work:2:2:w2',
        courseName: '大学英语',
        title: '英语长时作业',
        deadlineAt: now.add(const Duration(days: 3)),
        deadlineTrusted: true,
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      s.replaceAssignmentsForTest([math1, englishSoon, englishLater]);
      await s.home.saveHomeFilters(
        const HomeFilters(deadline: AssignmentDeadlineFilter.notExpired),
        s.session.accountEpoch,
      );

      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            home: Scaffold(body: AssignmentListScreen(clock: () => now)),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();

      final courseRow = find.byKey(const ValueKey('home-course-filter'));
      await t.ensureVisible(courseRow);
      await t.pumpAndSettle();
      await t.tap(courseRow);
      await t.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-1:1')),
          matching: find.text('1 项'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-2:2')),
          matching: find.text('2 项'),
        ),
        findsOneWidget,
      );

      // Switch filter chip inside the open sub-sheet, then mutate clock + store
      // and notify without closing the sheet.
      await t.tap(find.byKey(const ValueKey('picker-filter-allTerms')));
      await t.pumpAndSettle();

      now = now.add(const Duration(hours: 1));
      s.replaceAssignmentsForTest([math1, math2, englishSoon, englishLater]);
      s.emitChange();
      await t.pumpAndSettle();

      final allTermsChip = t.widget<ChoiceChip>(
        find.byKey(const ValueKey('picker-filter-allTerms')),
      );
      expect(allTermsChip.selected, isTrue);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-1:1')),
          matching: find.text('2 项'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-option-2:2')),
          matching: find.text('1 项'),
        ),
        findsOneWidget,
      );

      await t.tap(find.byKey(const ValueKey('course-option-1:1')));
      await t.pumpAndSettle();
      await tapSheetOption(t, '应用');
      expect(s.home.homeFilters.courseKey, '1:1');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'next7Days deadline filter shows selected chip inside filter sheet (UI-015)',
    (t) async {
      final s = makeStore(Session());
      addTearDown(s.dispose);
      await s.restoreSession();
      await s.home.saveHomeFilters(
        const HomeFilters(deadline: AssignmentDeadlineFilter.next7Days),
        s.session.accountEpoch,
      );
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();
      final next7Chip = t.widget<ChoiceChip>(
        find.byKey(const ValueKey('deadline-next7Days')),
      );
      expect(next7Chip.selected, isTrue);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'filter sheet falls back to full-sheet scroll without overflow on 360dp height with 240dp keyboard',
    (t) async {
      t.view.physicalSize = const Size(390, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      final s = makeStore(Session());
      addTearDown(s.dispose);
      await s.restoreSession();
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('home-filter-pill-label')));
      await t.pumpAndSettle();

      // Simulate tight split-screen / landscape window with soft keyboard open.
      t.view.physicalSize = const Size(390, 360);
      t.view.viewInsets = const FakeViewPadding(bottom: 240);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('搜索、筛选与排序'), findsOneWidget);
      expect(find.text('应用'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _LiveCourseStore extends TestJournalScope {
  _LiveCourseStore({required super.sessionStore, required super.clock})
    : super.create(
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );

  void emitChange() => publishForTest();
}
