import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_changes_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_records_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_floating_nav_bar.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class _Session extends SecureSessionStore {}

JournalControllers _store() => JournalTestHarness.createControllers(
  sessionStore: _Session(),
  notificationService: FakeNotificationService(),
  widgetSnapshotService: FakeWidgetSnapshotService(),
);

GoRouter _router(JournalControllers store) => GoRouter(
  initialLocation: '/profile',
  routes: [
    ShellRoute(
      builder: (_, __, child) => AppShell(scope: store, child: child),
      routes: [
        GoRoute(path: '/profile', builder: (_, __) => ProfileScreen()),
        GoRoute(
          path: '/profile/records',
          builder: (_, __) => ProfileRecordsScreen(),
        ),
        for (final path in ['/agenda', '/plan', '/terms', '/records'])
          GoRoute(
            path: path,
            builder: (_, __) => Scaffold(
              appBar: AppBar(title: Text(path)),
              body: const SizedBox(),
            ),
          ),
        GoRoute(
          path: '/changes',
          builder: (_, __) => AssignmentChangesScreen(),
        ),
      ],
    ),
  ],
);

void main() {
  testWidgets('learning settings expose four primary entries and child pages', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    final store = _store();
    addTearDown(store.dispose);
    final router = _router(store);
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

    final profileScroll = find.descendant(
      of: find.byType(ProfileScreen),
      matching: find.byType(Scrollable),
    );
    for (final label in [
      '我的课程',
      '课程通知与章节',
      '个人待办与考试',
      '同步学习通',
      '提醒与通知',
      '学习记录',
      '加密备份与恢复',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        180,
        scrollable: profileScroll,
      );
      expect(find.text(label), findsOneWidget);
    }

    await tester.ensureVisible(find.text('个人待办与考试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('个人待办与考试'));
    await tester.pumpAndSettle();
    expect(find.text('/agenda'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('学习记录'),
      180,
      scrollable: profileScroll,
    );
    await tester.ensureVisible(find.text('学习记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('学习记录'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileRecordsScreen), findsOneWidget);
    for (final label in ['学期归档', '本地记录', '已隐藏作业', '作业变化']) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.tap(find.text('作业变化'));
    await tester.pumpAndSettle();
    expect(find.byType(AssignmentChangesScreen), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileRecordsScreen), findsOneWidget);
  });

  testWidgets('plan hides floating nav bar and returns to profile tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    TestStorageSeeder.autoSyncDisabled();
    final store = _store();
    addTearDown(store.dispose);
    final router = _router(store);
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

    expect(
      tester
          .widget<JournalFloatingNavBar>(find.byType(JournalFloatingNavBar))
          .selectedIndex,
      3,
    );
    unawaited(router.push('/plan'));
    await tester.pumpAndSettle();
    expect(find.byType(JournalFloatingNavBar), findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<JournalFloatingNavBar>(find.byType(JournalFloatingNavBar))
          .selectedIndex,
      3,
    );
  });

  for (final width in [320.0, 390.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('submenu pages fit $width at text scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final store = _store();
        addTearDown(store.dispose);

        Future<void> show(Widget page, String lastEntry) async {
          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp(
                theme: StudyAssistantTheme.light,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: page,
              ),
            ),
          );
          await tester.scrollUntilVisible(find.text(lastEntry), 180);
          expect(find.text(lastEntry), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        await show(ProfileRecordsScreen(), '作业变化');
      });
    }
  }
}
