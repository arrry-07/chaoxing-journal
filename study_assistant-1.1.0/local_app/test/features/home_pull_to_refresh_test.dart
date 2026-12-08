import 'dart:async';
import '../support/test_assembler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

class _PullStore extends TestJournalScope {
  _PullStore({this.authenticated = true})
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: WidgetSnapshotService(),
      ) {
    bindOverrides(
      session: _PullSessionView(controllers!.session, this),
      home: _PullHomeView(controllers!.home, this),
      sync: _PullSyncView(controllers!.sync, this),
    );
  }

  final gate = Completer<void>();
  final bool authenticated;
  int calls = 0;
}

class _PullSessionView extends DelegatingSessionAuthActions {
  _PullSessionView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _PullStore _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
}

class _PullHomeView extends DelegatingHomeCourseworkFeed {
  _PullHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _PullStore _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
}

class _PullSyncView extends DelegatingSyncStatusFeed {
  _PullSyncView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _PullStore _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
  @override
  Future<void> syncAssignments() async {
    _owner.calls++;
    await _owner.gate.future;
    _owner.replaceSyncReportForTest(const SyncReport(phase: SyncPhase.success));
  }
}

void main() {
  Future<void> show(WidgetTester t, _PullStore s) async {
    final router = GoRouter(
      initialLocation: '/assignments',
      routes: [
        GoRoute(
          path: '/assignments',
          builder: (_, __) => Scaffold(body: AssignmentListScreen()),
        ),
        GoRoute(
          path: '/sync',
          builder: (_, __) => const Scaffold(body: Text('同步详情页面')),
        ),
      ],
    );
    addTearDown(s.dispose);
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

  testWidgets('pulling the home list runs the same refresh entry once', (
    t,
  ) async {
    final s = _PullStore()
      ..replaceAssignmentsForTest([
        Assignment(
          id: 'cx:work:1:2:1',
          title: '上次的作业记录',
          courseName: '样例课程',
          deadlineAt: null,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: DateTime(2026),
        ),
      ]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 1);
    s.gate.complete();
    await t.pumpAndSettle();
  });

  testWidgets('pulling again while a refresh is running does not re-request', (
    t,
  ) async {
    final s = _PullStore()
      ..replaceAssignmentsForTest([
        Assignment(
          id: 'cx:work:1:2:1',
          title: '上次的作业记录',
          courseName: '样例课程',
          deadlineAt: null,
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: DateTime(2026),
        ),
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

  testWidgets('signed-out home ends the pull without requesting a sync', (
    t,
  ) async {
    final s = _PullStore(authenticated: false)..replaceAssignmentsForTest([]);
    await show(t, s);
    await pullDown(t);
    expect(s.calls, 0);
    await t.pumpAndSettle();
  });
}
