import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:journal_core/journal_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/app/app_back_navigation_policy.dart';
import 'package:study_assistant_mobile/src/app/study_assistant_app.dart';
import 'package:study_assistant_mobile/src/app/unsaved_edit_guard.dart';
import 'package:study_assistant_mobile/src/features/assignment_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_agenda_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_entry_detail_screen.dart';
import 'package:study_assistant_mobile/src/navigation/app_router.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import '../support/fakes/test_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('zh_CN');
  });

  Future<AssignmentStore> buildAuthenticatedStore() async {
    final now = DateTime(2026, 12, 7, 10, 0);
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 0});
    FlutterSecureStorage.setMockInitialValues({});
    final store = AssignmentStore(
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
    await store.saveNotebook(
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
      store.accountEpoch,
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
          assignmentStore: store,
          campusStore: null,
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
        UnsavedEditGuardScope(
          guard: leaveGuard,
          child: MaterialApp.router(routerConfig: router),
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
}
