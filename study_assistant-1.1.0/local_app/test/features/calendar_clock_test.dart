import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class _Session extends SecureSessionStore {}

void main() {
  testWidgets('calendar refreshes the overdue boundary without leaving', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 13, 4);
    final store = JournalTestHarness.createControllers(
      sessionStore: _Session(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    store.replaceAssignmentsForTest([
      Assignment(
        id: 'cx:work:1:2:soon',
        courseName: '课程',
        title: '一分钟后到期',
        deadlineAt: now.add(const Duration(minutes: 1)),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      ),
    ]);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: CalendarScreen(clock: () => now)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已逾期'), findsNothing);

    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();

    expect(find.textContaining('已逾期'), findsOneWidget);
  });

  testWidgets('statistics refresh the overdue boundary without leaving', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 13, 4);
    final store = JournalTestHarness.createControllers(
      sessionStore: _Session(),
      notificationService: FakeNotificationService(),
      widgetSnapshotService: FakeWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    store.replaceAssignmentsForTest([
      Assignment(
        id: 'cx:work:1:2:soon',
        courseName: '课程',
        title: '一分钟后到期',
        deadlineAt: now.add(const Duration(minutes: 1)),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      ),
    ]);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: StatsScreen(clock: () => now)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('待完成 1'), findsOneWidget);
    expect(find.text('已逾期 0'), findsNothing);

    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();

    expect(find.text('待完成 1'), findsNothing);
    expect(find.text('已逾期 1'), findsOneWidget);
  });
}
