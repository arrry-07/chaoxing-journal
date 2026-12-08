import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/app/app_back_navigation_policy.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_app.dart';
import 'package:study_assistant_mobile/src/app/unsaved_edit_guard.dart';
import 'package:study_assistant_mobile/src/features/assignment_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_agenda_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_entry_detail_screen.dart';
import 'package:study_assistant_mobile/src/navigation/app_router.dart';
import '../support/test_assembler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('zh_CN');
  });

  Future<JournalControllers> buildAuthenticatedStore() async {
    final now = DateTime(2026, 12, 7, 10, 0);
    TestStorageSeeder.autoSyncDisabled();
    TestStorageSeeder.seedSecureStorage();
    final store = JournalTestHarness.createControllers(
      sessionStore: FakeSecureSessionStore(
        account: 'student-1',
        password: 'secret',
        displayName: '同学',
      ),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
      manageBackgroundSchedule: false,
      clock: () => now,
    );
    await store.restoreSession();
    await store.notebook.saveNotebook(
      (_) => StudyNotebook(
        entries: [
          ManualEntry(
            id: 'm-1',
            title: '实验报告预习',
            kind: 'todo',
            at: now.add(const Duration(hours: 4)),
          ),
        ],
      ),
      store.session.accountEpoch,
    );
    return store;
  }

  testWidgets(
    'createAppRouter resolves /assignments/new and /assignments/manual/:id before /assignments/:id',
    (tester) async {
      final store = await buildAuthenticatedStore();
      addTearDown(store.dispose);
      final leaveGuard = UnsavedEditGuard();
      final overlayReset = OverlayResetNotifier();
      addTearDown(overlayReset.dispose);
      final router = createAppRouter(
        StudyAssistantRouterBindings(
          navigatorKey: GlobalKey<NavigatorState>(),
          rootNavObserver: AppNavigationObserver(overlayReset.markChanged),
          shellNavObserver: AppNavigationObserver(overlayReset.markChanged),
          scope: store,
          campusController: null,
          leaveGuard: leaveGuard,
          overlayResetSignal: overlayReset,
          clock: () => DateTime(2026, 12, 7, 10, 0),
          onExitApp: null,
          fontChoice: () => FontChoice.wenkai,
          notificationTarget: (payload) => '/assignments',
        ),
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: UnsavedEditGuardScope(
            guard: leaveGuard,
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pumpAndSettle();

      router.go('/assignments/new');
      await tester.pumpAndSettle();
      expect(find.byType(ManualEntryEditor), findsOneWidget);
      expect(find.byType(AssignmentDetailScreen), findsNothing);

      router.go('/assignments/manual/m-1');
      await tester.pumpAndSettle();
      expect(find.byType(ManualEntryDetailScreen), findsOneWidget);
      expect(find.byType(AssignmentDetailScreen), findsNothing);

      router.go('/assignments/a-missing');
      await tester.pumpAndSettle();
      expect(find.byType(AssignmentDetailScreen), findsOneWidget);
      expect(find.byType(ManualEntryDetailScreen), findsNothing);
    },
  );

  test('parseDayQuery validates strict YYYY-MM-DD calendar dates', () {
    expect(parseDayQuery('2026-12-08'), DateTime(2026, 12, 8));
    expect(parseDayQuery('2026-02-30'), isNull);
    expect(parseDayQuery('not-a-date'), isNull);
    expect(parseDayQuery(null), isNull);
  });

  testWidgets(
    'StudyAssistantApp rebinds GoRouter redirect and route scope when root JournalScopeData is replaced',
    (tester) async {
      final unauthScope = StubJournalScope(
        isAuthenticated: false,
        account: null,
        accountHash: null,
      );
      addTearDown(unauthScope.dispose);

      final authScope = StubJournalScope(
        isAuthenticated: true,
        account: 'student-swapped',
        accountHash: 'hash-swapped',
        initialAssignments: <Assignment>[
          Assignment(
            id: 'cx:work:1:2:swap1',
            courseName: '软件体系结构',
            title: '替换根作用域后的课业项',
            deadlineAt: DateTime(2026, 12, 12, 18, 0),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: DateTime(2026, 12, 7, 10, 0),
          ),
        ],
      );
      addTearDown(authScope.dispose);

      final notifications = FakeNotificationService();
      final updates = AppUpdateController(
        ignoredVersionStore: InMemoryIgnoredUpdateVersionStore(),
      );
      addTearDown(updates.dispose);

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: unauthScope,
          notificationService: notifications,
          updateController: updates,
          clock: () => DateTime(2026, 12, 7, 10, 0),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('学习通登录'), findsOneWidget);

      // Replace the root scope on the mounted StudyAssistantAppShell; GoRouter
      // must pick up the new scope's authenticated state and redirect to
      // /assignments bound to authScope!
      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScope,
          notificationService: notifications,
          updateController: updates,
          clock: () => DateTime(2026, 12, 7, 10, 0),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('学习通登录'), findsNothing);
      expect(find.text('替换根作用域后的课业项'), findsOneWidget);
    },
  );

  testWidgets(
    'StudyAssistantApp rebinds mounted /assignments screen on same-route, same-theme authenticated scope replacement and ignores old scope notifications',
    (tester) async {
      final now = DateTime(2026, 12, 7, 10, 0);
      final authScopeA = StubJournalScope(
        clock: () => now,
        isAuthenticated: true,
        accountEpoch: 1,
        account: 'student-a',
        accountHash: 'hash-a',
        initialAssignments: <Assignment>[
          Assignment(
            id: 'cx:work:1:2:a1',
            courseName: '计算机网络',
            title: '账号A当前课业',
            deadlineAt: DateTime(2026, 12, 12, 18, 0),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ],
      );
      addTearDown(authScopeA.dispose);

      final authScopeB = StubJournalScope(
        clock: () => now,
        isAuthenticated: true,
        accountEpoch: 1,
        account: 'student-b',
        accountHash: 'hash-b',
        initialAssignments: <Assignment>[
          Assignment(
            id: 'cx:work:3:4:b1',
            courseName: '编译原理',
            title: '账号B当前课业',
            deadlineAt: DateTime(2026, 12, 13, 18, 0),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ],
      );
      addTearDown(authScopeB.dispose);

      final notifications = FakeNotificationService();
      final updates = AppUpdateController(
        ignoredVersionStore: InMemoryIgnoredUpdateVersionStore(),
      );
      addTearDown(updates.dispose);

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeA,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号A当前课业'), findsOneWidget);
      expect(find.text('账号B当前课业'), findsNothing);

      // Replace authenticated scopeA with authenticated scopeB in-place on the
      // same `/assignments` route and identical theme/font (zero GoRouter
      // redirect). Mounted AssignmentListScreen must rebind to scopeB!
      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeB,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号A当前课业'), findsNothing);
      expect(find.text('账号B当前课业'), findsOneWidget);

      // Subsequent notifications from retired scopeA must NOT update the page,
      // whereas notifications from active scopeB must render immediately.
      authScopeA.setAssignments(<Assignment>[
        Assignment(
          id: 'cx:work:1:2:a2',
          courseName: '计算机网络',
          title: '账号A过期后续推送课业',
          deadlineAt: DateTime(2026, 12, 14, 18, 0),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('账号A过期后续推送课业'), findsNothing);
      expect(find.text('账号B当前课业'), findsOneWidget);

      authScopeB.setAssignments(<Assignment>[
        Assignment(
          id: 'cx:work:3:4:b2',
          courseName: '编译原理',
          title: '账号B后续实时更新课业',
          deadlineAt: DateTime(2026, 12, 15, 18, 0),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('账号B后续实时更新课业'), findsOneWidget);
    },
  );

  testWidgets(
    'StudyAssistantApp blocks stale coursework context menu and local-complete '
    'confirmation dialog writes across in-place JournalScope swap',
    (tester) async {
      final now = DateTime(2026, 12, 8, 15, 0);
      final scopeACompletions = <String>[];
      final scopeBCompletions = <String>[];

      final authScopeA = StubJournalScope(
        clock: () => now,
        isAuthenticated: true,
        accountEpoch: 1,
        account: 'student-a',
        accountHash: 'hash-a',
        initialAssignments: <Assignment>[
          Assignment(
            id: 'cx:work:1:2:a1',
            courseName: '数据结构',
            title: '账号A待办正式作业',
            deadlineAt: DateTime(2026, 12, 12, 18, 0),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ],
        onSetLocallyCompleted: (assignment, completed) async {
          scopeACompletions.add('${assignment.id}:$completed');
          return true;
        },
      );
      addTearDown(authScopeA.dispose);

      final authScopeB = StubJournalScope(
        clock: () => now,
        isAuthenticated: true,
        accountEpoch: 1,
        account: 'student-b',
        accountHash: 'hash-b',
        initialAssignments: <Assignment>[
          Assignment(
            id: 'cx:work:3:4:b1',
            courseName: '操作系统',
            title: '账号B待办正式作业',
            deadlineAt: DateTime(2026, 12, 13, 18, 0),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ],
        onSetLocallyCompleted: (assignment, completed) async {
          scopeBCompletions.add('${assignment.id}:$completed');
          return true;
        },
      );
      addTearDown(authScopeB.dispose);

      final notifications = FakeNotificationService();
      final updates = AppUpdateController(
        ignoredVersionStore: InMemoryIgnoredUpdateVersionStore(),
      );
      addTearDown(updates.dispose);

      // Case 1: Context menu opened under authScopeA, then authScopeB swaps in
      // while the context menu route is still open on rootNavigator.
      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeA,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号A待办正式作业'), findsOneWidget);

      await tester.longPress(find.text('账号A待办正式作业'));
      await tester.pumpAndSettle();
      expect(find.text('标记为本机已完成'), findsOneWidget);

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeB,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('标记为本机已完成'));
      await tester.pumpAndSettle();
      expect(find.text('标记为本机已完成？'), findsNothing);
      expect(scopeACompletions, isEmpty);
      expect(scopeBCompletions, isEmpty);

      // Case 2: Confirmation AlertDialog already opened under authScopeA, then
      // authScopeB swaps in before the user taps confirm.
      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeA,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号A待办正式作业'), findsOneWidget);

      await tester.longPress(find.text('账号A待办正式作业'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标记为本机已完成'));
      await tester.pumpAndSettle();
      expect(find.text('标记为本机已完成？'), findsOneWidget);

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: authScopeB,
          notificationService: notifications,
          updateController: updates,
          clock: () => now,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('local-complete-confirm-button')),
      );
      await tester.pumpAndSettle();
      expect(scopeACompletions, isEmpty);
      expect(scopeBCompletions, isEmpty);
    },
  );
}
