import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_back_navigation_policy.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_floating_nav_bar.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_picker_sheet.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/core_test_fakes.dart' as f;

import '../support/test_assembler.dart';

void main() {
  testWidgets(
    'floating bottom navigation uses 4 primary tabs and hides on secondary routes',
    (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          ShellRoute(
            builder: (context, state, child) =>
                AppShell(scope: store, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (context, state) => const Text('首页内容'),
              ),
              GoRoute(
                path: '/calendar',
                builder: (context, state) => const Text('日历页'),
              ),
              GoRoute(
                path: '/stats',
                builder: (context, state) => const Text('统计页'),
              ),
              GoRoute(
                path: '/profile',
                builder: (context, state) => const Text('我的页'),
              ),
              GoRoute(
                path: '/courses',
                builder: (context, state) => const Text('我的课程二级页'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.light,
            routerConfig: router,
          ),
        ),
      );

      expect(find.byType(JournalFloatingNavBar), findsOneWidget);
      expect(find.byType(JournalNavIcon), findsNWidgets(4));
      expect(find.text('首页'), findsOneWidget);
      expect(find.text('日历'), findsOneWidget);
      expect(find.text('统计'), findsOneWidget);
      expect(find.text('我的'), findsOneWidget);
      expect(find.text('同步'), findsNothing);
      expect(find.text('提醒'), findsNothing);

      const labels = ['首页', '日历', '统计', '我的'];
      const pages = ['首页内容', '日历页', '统计页', '我的页'];
      for (final selected in [0, 1, 2, 3, 2, 0]) {
        await tester.tap(find.text(labels[selected]));
        await tester.pumpAndSettle();
        expect(find.text(pages[selected]), findsOneWidget);
        expect(
          tester
              .widget<JournalFloatingNavBar>(find.byType(JournalFloatingNavBar))
              .selectedIndex,
          selected,
        );
        for (var i = 0; i < labels.length; i++) {
          final color = i == selected ? Journal.ink : Journal.muted;
          final label = tester.widget<RichText>(
            find.descendant(
              of: find.text(labels[i]),
              matching: find.byType(RichText),
            ),
          );
          expect(label.text.style?.color, color, reason: '${labels[i]} label');
          final icon = tester.widget<JournalNavIcon>(
            find.byType(JournalNavIcon).at(i),
          );
          expect(icon.selected, i == selected);
          expect(icon.color, color, reason: '${labels[i]} icon');
        }
      }

      unawaited(router.push('/courses'));
      await tester.pumpAndSettle();
      expect(find.text('我的课程二级页'), findsOneWidget);
      expect(find.byType(JournalFloatingNavBar), findsNothing);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(JournalFloatingNavBar), findsOneWidget);
    },
  );

  testWidgets(
    'floating bottom navigation stays hidden on pushed route after refreshListenable fires',
    (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation: '/profile',
        refreshListenable: Listenable.merge([
          store.session.authListenable,
          store.display.displayListenable,
        ]),
        routes: [
          ShellRoute(
            builder: (context, state, child) =>
                AppShell(scope: store, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (context, state) => const Text('首页内容'),
              ),
              GoRoute(
                path: '/calendar',
                builder: (context, state) => const Text('日历页'),
              ),
              GoRoute(
                path: '/stats',
                builder: (context, state) => const Text('统计页'),
              ),
              GoRoute(
                path: '/profile',
                builder: (context, state) => const Text('我的页'),
              ),
              GoRoute(
                path: '/courses',
                builder: (context, state) => const Text('我的课程二级页'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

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
      expect(find.byType(JournalFloatingNavBar), findsOneWidget);

      unawaited(router.push('/courses'));
      await tester.pumpAndSettle();
      expect(find.text('我的课程二级页'), findsOneWidget);
      expect(find.byType(JournalFloatingNavBar), findsNothing);

      await store.display.saveDisplay(
        store.display.display.copyWith(compact: !store.display.display.compact),
      );
      await tester.pumpAndSettle();
      expect(find.text('我的课程二级页'), findsOneWidget);
      expect(
        find.byType(JournalFloatingNavBar),
        findsNothing,
        reason: 'Pushed secondary page must keep hiding nav bar after refresh',
      );

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('我的页'), findsOneWidget);
      expect(
        tester
            .widget<JournalFloatingNavBar>(find.byType(JournalFloatingNavBar))
            .selectedIndex,
        3,
      );
    },
  );

  testWidgets('JournalPickerSheet supports search filtering and selection', (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: StudyAssistantTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await showJournalPickerSheet<String>(
                    context,
                    title: '选择课程',
                    selectedValue: 'a',
                    searchable: true,
                    options: const [
                      JournalPickerOption(value: 'a', label: '高等数学'),
                      JournalPickerOption(value: 'b', label: '大学物理'),
                      JournalPickerOption(value: 'c', label: '计算机网络'),
                    ],
                  );
                },
                child: const Text('打开抽屉'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开抽屉'));
    await tester.pumpAndSettle();
    expect(find.text('选择课程'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.enterText(find.byType(TextField), '物理');
    await tester.pumpAndSettle();
    expect(find.text('高等数学'), findsNothing);
    expect(find.text('大学物理'), findsOneWidget);

    await tester.tap(find.text('大学物理'));
    await tester.pumpAndSettle();
    expect(picked, 'b');
  });

  group('Phase 1B Android system back priority', () {
    test('AppBackNavigationPolicy enforces priority and 2-second window', () {
      var now = DateTime.utc(2026, 11, 23, 2, 0, 0);
      final policy = AppBackNavigationPolicy(clock: () => now);

      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: true,
        ),
        AppBackAction.popNavigator,
      );
      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments?scope=noDeadline'),
          canPopNavigator: false,
        ),
        AppBackAction.goHome,
      );
      expect(
        policy.decide(
          currentUri: Uri.parse('/calendar'),
          canPopNavigator: false,
        ),
        AppBackAction.goHome,
      );

      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: false,
        ),
        AppBackAction.armHomeExit,
      );
      now = now.add(const Duration(milliseconds: 2000));
      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: false,
        ),
        AppBackAction.exitApp,
      );

      // Expired window (> 2s) arms again instead of exiting.
      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: false,
        ),
        AppBackAction.armHomeExit,
      );
      now = now.add(const Duration(milliseconds: 2001));
      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: false,
        ),
        AppBackAction.armHomeExit,
      );

      // Clock moving backwards resets cleanly rather than exiting.
      now = now.subtract(const Duration(milliseconds: 500));
      expect(
        policy.decide(
          currentUri: Uri.parse('/assignments'),
          canPopNavigator: false,
        ),
        AppBackAction.armHomeExit,
      );
    });

    testWidgets(
      'back dismisses modal first, preserves pushed tab/scroll, recovers stackless links, and exits on 2s double-back',
      (tester) async {
        tester.view.physicalSize = const Size(412, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        TestStorageSeeder.autoSyncDisabled();
        var now = DateTime.utc(2026, 11, 23, 2, 0, 0);
        var exitCalls = 0;
        final session = f.Session();
        final store = _makeShellTestScope(sessionStore: session);
        await store.restoreSession();
        addTearDown(store.dispose);

        final overlaySignal = OverlayResetNotifier();
        addTearDown(overlaySignal.dispose);
        final rootObserver = AppNavigationObserver(overlaySignal.markChanged);
        final shellObserver = AppNavigationObserver(overlaySignal.markChanged);
        final calScroll = ScrollController();
        addTearDown(calScroll.dispose);

        late GoRouter router;
        router = GoRouter(
          initialLocation: '/assignments',
          observers: [rootObserver],
          routes: [
            ShellRoute(
              observers: [shellObserver],
              builder: (context, state, child) => AppShell(
                scope: store.scope,
                clock: () => now,
                onExitApp: () async => exitCalls++,
                overlayResetListenable: overlaySignal,
                child: child,
              ),
              routes: [
                GoRoute(
                  path: '/assignments',
                  builder: (context, state) => Builder(
                    builder: (homeContext) => Column(
                      children: [
                        Text(
                          state.uri.queryParameters['scope'] == null
                              ? '普通首页'
                              : '恢复页:${state.uri.queryParameters['scope']}',
                        ),
                        TextButton(
                          onPressed: () {
                            unawaited(
                              showModalBottomSheet<void>(
                                context: homeContext,
                                useRootNavigator: true,
                                builder: (_) => const SizedBox(
                                  height: 180,
                                  child: Center(child: Text('过滤抽屉')),
                                ),
                              ),
                            );
                          },
                          child: const Text('打开弹层'),
                        ),
                      ],
                    ),
                  ),
                ),
                GoRoute(
                  path: '/assignments/:id',
                  builder: (_, s) => Text('详情:${s.pathParameters['id']}'),
                ),
                GoRoute(
                  path: '/calendar',
                  builder: (_, __) => ListView.builder(
                    key: const PageStorageKey('calendar-scroll'),
                    controller: calScroll,
                    itemCount: 40,
                    itemExtent: 60,
                    itemBuilder: (_, i) => Text('日历条目 $i'),
                  ),
                ),
                GoRoute(path: '/stats', builder: (_, __) => const Text('统计页')),
                GoRoute(
                  path: '/profile',
                  builder: (_, __) => const Text('我的页'),
                ),
                GoRoute(
                  path: '/courses',
                  builder: (_, __) => const Text('二级页面'),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store.scope,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Clean home first back -> shows exit prompt, second within 2s exits.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('再滑一次退出课业手记'), findsOneWidget);
        expect(exitCalls, 0);

        // Opening modal overlay resets the 2s exit timer and pops modal first.
        await tester.tap(find.text('打开弹层'));
        await tester.pumpAndSettle();
        expect(find.text('过滤抽屉'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('过滤抽屉'), findsNothing);
        expect(exitCalls, 0);

        // Next back within 1s arms again instead of exiting because modal reset it.
        now = now.add(const Duration(milliseconds: 500));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('再滑一次退出课业手记'), findsOneWidget);
        expect(exitCalls, 0);

        // Lifecycle resume resets timer.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        now = now.add(const Duration(milliseconds: 400));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 0);

        // Account epoch/identity change resets timer.
        session.account = 'student-b';
        await store.restoreSession();
        await tester.pump();
        now = now.add(const Duration(milliseconds: 400));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 0);

        // Second back within 2s exits cleanly.
        now = now.add(const Duration(milliseconds: 1500));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 1);

        // 2. Pushed secondary page & pushed recovery route keep source tab & scroll.
        await tester.tap(find.text('日历'));
        await tester.pumpAndSettle();
        calScroll.jumpTo(300);
        await tester.pumpAndSettle();
        unawaited(router.push('/assignments?scope=noDeadline'));
        await tester.pumpAndSettle();
        expect(find.text('恢复页:noDeadline'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ListView), findsOneWidget);
        expect(calScroll.offset, 300);
        expect(
          tester
              .widget<JournalFloatingNavBar>(find.byType(JournalFloatingNavBar))
              .selectedIndex,
          1,
        );

        unawaited(router.push('/courses'));
        await tester.pumpAndSettle();
        expect(find.text('二级页面'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ListView), findsOneWidget);
        expect(calScroll.offset, 300);

        // 3. Stackless recovery & stackless secondary deep link return to clean home.
        router.go('/assignments?scope=deadlinePending');
        await tester.pumpAndSettle();
        expect(find.text('恢复页:deadlinePending'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('普通首页'), findsOneWidget);
        expect(exitCalls, 1);

        router.go('/assignments/cx%3Awork%3A1');
        await tester.pumpAndSettle();
        expect(find.text('详情:cx:work:1'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('普通首页'), findsOneWidget);
        expect(exitCalls, 1);

        // 4. All three non-home tabs return to home without exiting.
        for (final tab in ['日历', '统计', '我的']) {
          await tester.tap(find.text(tab));
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('普通首页'), findsOneWidget, reason: 'from $tab');
          expect(exitCalls, 1);
        }

        // 5. Timeout > 2s re-arms instead of exiting.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 1);
        now = now.add(const Duration(milliseconds: 2100));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 1);
        now = now.add(const Duration(milliseconds: 800));
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(exitCalls, 2);

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'clean home arms PopScope.canPop=true during 2s window for predictive back and resets on expiry or route change (UI-039)',
      (tester) async {
        tester.view.physicalSize = const Size(412, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        TestStorageSeeder.autoSyncDisabled();
        final session = f.Session();
        final store = _makeShellTestScope(sessionStore: session);
        await store.restoreSession();
        addTearDown(store.dispose);

        final router = GoRouter(
          initialLocation: '/assignments',
          routes: [
            ShellRoute(
              builder: (context, state, child) =>
                  AppShell(scope: store.scope, child: child),
              routes: [
                GoRoute(
                  path: '/assignments',
                  builder: (_, __) => const Text('首页内容'),
                ),
                GoRoute(
                  path: '/calendar',
                  builder: (_, __) => const Text('日历页'),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store.scope,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        PopScope<dynamic> rootPopScope() => tester.widget<PopScope<dynamic>>(
          find.byWidgetPredicate((w) => w is PopScope).first,
        );

        // Initially false on clean home so first back is intercepted and arms exit.
        expect(rootPopScope().canPop, isFalse);

        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('再滑一次退出课业手记'), findsOneWidget);
        // Now armed -> canPop flips true so Android 14+ renders predictive-back home preview.
        expect(rootPopScope().canPop, isTrue);

        // Switching tabs immediately disarms predictive exit.
        await tester.tap(find.text('日历'));
        await tester.pumpAndSettle();
        expect(rootPopScope().canPop, isFalse);

        // Return to home, arm again, and verify 2s expiry disarms automatically.
        await tester.tap(find.text('首页'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(rootPopScope().canPop, isTrue);

        await tester.pump(const Duration(milliseconds: 2100));
        expect(rootPopScope().canPop, isFalse);
      },
    );
  });

  testWidgets(
    'AppShell switches to NavigationRail at >=600dp and drops bottom floatingNavClearance (UI-049)',
    (tester) async {
      tester.view.physicalSize = const Size(720, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      TestStorageSeeder.empty();
      final store = JournalTestHarness.createControllers(
        sessionStore: _MemorySessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);

      double? observedClearance;
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          ShellRoute(
            builder: (context, state, child) =>
                AppShell(scope: store, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (context, state) {
                  observedClearance = JournalLayout.floatingNavClearance(
                    context,
                  );
                  return const Text('宽屏首页');
                },
              ),
              GoRoute(
                path: '/calendar',
                builder: (_, __) => const Text('宽屏日历'),
              ),
              GoRoute(path: '/stats', builder: (_, __) => const Text('宽屏统计')),
              GoRoute(path: '/profile', builder: (_, __) => const Text('宽屏我的')),
              GoRoute(
                path: '/courses',
                builder: (_, __) => const Text('宽屏二级页'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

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

      expect(find.byKey(const ValueKey('journal-nav-rail')), findsOneWidget);
      expect(find.byType(JournalFloatingNavBar), findsNothing);
      expect(observedClearance, lessThan(40.0));

      await tester.tap(find.text('统计'));
      await tester.pumpAndSettle();
      expect(find.text('宽屏统计'), findsOneWidget);
      expect(
        tester
            .widget<NavigationRail>(
              find.byKey(const ValueKey('journal-nav-rail')),
            )
            .selectedIndex,
        2,
      );

      unawaited(router.push('/courses'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('journal-nav-rail')), findsNothing);
      expect(find.byType(JournalFloatingNavBar), findsNothing);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('journal-nav-rail')), findsOneWidget);
    },
  );

  testWidgets(
    'NavigationRail enables scrolling on wide short viewports so the last tab stays reachable',
    (tester) async {
      TestStorageSeeder.autoSyncDisabled();
      tester.view.physicalSize = const Size(720, 220);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final store = _makeShellTestScope(sessionStore: _MemorySessionStore());
      addTearDown(store.dispose);
      final router = GoRouter(
        initialLocation: '/assignments',
        routes: [
          ShellRoute(
            builder: (_, __, child) =>
                AppShell(scope: store.scope, child: child),
            routes: [
              GoRoute(
                path: '/assignments',
                builder: (_, __) => const Text('矮屏首页'),
              ),
              GoRoute(
                path: '/calendar',
                builder: (_, __) => const Text('矮屏日历'),
              ),
              GoRoute(path: '/stats', builder: (_, __) => const Text('矮屏统计')),
              GoRoute(path: '/profile', builder: (_, __) => const Text('矮屏我的')),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: store.scope,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final railFinder = find.byKey(const ValueKey('journal-nav-rail'));
      expect(tester.widget<NavigationRail>(railFinder).scrollable, isTrue);

      final profileTab = find.text('我的');
      await tester.scrollUntilVisible(
        profileTab,
        80,
        scrollable: find.descendant(
          of: railFinder,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(profileTab);
      await tester.pumpAndSettle();
      expect(find.text('矮屏我的'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _NoAutoSyncFeed extends DelegatingSyncStatusFeed {
  _NoAutoSyncFeed(super.base);

  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

class _ShellTestHandle {
  _ShellTestHandle(this.controllers)
    : scope = TestJournalScope.fromControllers(
        controllers,
        sync: _NoAutoSyncFeed.new,
      );

  final JournalControllers controllers;
  final TestJournalScope scope;

  Future<void> restoreSession() => controllers.restoreSession();
  void dispose() => controllers.dispose();
}

_ShellTestHandle _makeShellTestScope({
  required SecureSessionStore sessionStore,
}) => _ShellTestHandle(
  JournalTestHarness.createControllers(
    sessionStore: sessionStore,
    notificationService: f.Notifications(),
    widgetSnapshotService: f.WidgetService(),
    chaoxingClient: f.Client(),
  ),
);

class _MemorySessionStore extends SecureSessionStore {}
