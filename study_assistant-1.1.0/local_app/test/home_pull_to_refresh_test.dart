import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/sync_report.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

class _PullStore extends AssignmentStore {
  _PullStore({this.authenticated = true})
      : super(
          sessionStore: SecureSessionStore(),
          notificationService: LocalNotificationService(),
          widgetSnapshotService: WidgetSnapshotService(),
        );

  final gate = Completer<void>();
  final bool authenticated;
  int calls = 0;

  @override
  bool get isAuthenticated => authenticated;

  @override
  Future<void> syncAssignments() async {
    calls++;
    await gate.future;
    syncReport = const SyncReport(phase: SyncPhase.success);
    notifyListeners();
  }
}

void main() {
  Future<void> show(WidgetTester t, _PullStore s) async {
    final router = GoRouter(initialLocation: '/assignments', routes: [
      GoRoute(
          path: '/assignments',
          builder: (_, __) => Scaffold(body: AssignmentListScreen(store: s))),
      GoRoute(
          path: '/sync',
          builder: (_, __) => const Scaffold(body: Text('同步详情页面'))),
    ]);
    addTearDown(s.dispose);
    addTearDown(router.dispose);
    await t.pumpWidget(MaterialApp.router(
        theme: StudyAssistantTheme.light, routerConfig: router));
  }

  Future<void> pullDown(WidgetTester t) async {
    await t.fling(
      find.byKey(const PageStorageKey('home-list')),
      const Offset(0, 320),
      1000,
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('pulling the home list runs the same refresh entry once',
      (t) async {
    final s = _PullStore()
      ..replaceAssignmentsForTest([
        Assignment(
            id: 'cx:work:1:2:1',
            title: '上次的作业记录',
            courseName: '样例课程',
            deadlineAt: null,
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: DateTime(2026))
      ]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 1);
    s.gate.complete();
    await t.pumpAndSettle();
  });

  testWidgets('pulling again while a refresh is running does not re-request',
      (t) async {
    final s = _PullStore()
      ..replaceAssignmentsForTest([
        Assignment(
            id: 'cx:work:1:2:1',
            title: '上次的作业记录',
            courseName: '样例课程',
            deadlineAt: null,
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: DateTime(2026))
      ]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 1);
    await pullDown(t);
    expect(s.calls, 1);
    s.gate.complete();
    await t.pumpAndSettle();
  });

  testWidgets('empty home list still supports pull to refresh', (t) async {
    final s = _PullStore()..replaceAssignmentsForTest([]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 1);
    s.gate.complete();
    await t.pumpAndSettle();
  });

  testWidgets('signed-out home ends the pull without requesting a sync',
      (t) async {
    final s = _PullStore(authenticated: false)..replaceAssignmentsForTest([]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 0);
    await t.pumpAndSettle();
  });
}
