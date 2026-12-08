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
}
