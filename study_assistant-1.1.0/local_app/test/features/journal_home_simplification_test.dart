import 'package:flutter/material.dart';
import '../support/test_assembler.dart';
import 'package:journal_core/journal_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_timeline_list.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

class _Store extends TestJournalScope {
  _Store({this.authenticated = false})
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: WidgetSnapshotService(),
      ) {
    bindOverrides(
      session: _SimpleSessionView(controllers!.session, this),
      home: _SimpleHomeView(controllers!.home, this),
      sync: _SimpleSyncView(controllers!.sync, this),
    );
  }
  final bool authenticated;
  int calls = 0;
  String? warning;
}

class _SimpleSessionView extends DelegatingSessionAuthActions {
  _SimpleSessionView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
  @override
  String? get error => _owner.warning ?? base.error;
}

class _SimpleHomeView extends DelegatingHomeCourseworkFeed {
  _SimpleHomeView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
  @override
  String? get error => _owner.warning ?? base.error;
}

class _SimpleSyncView extends DelegatingSyncStatusFeed {
  _SimpleSyncView(super.base, this._owner) : super(pulse: _owner.pulse);
  final _Store _owner;
  @override
  bool get isAuthenticated => _owner.authenticated;
  @override
  String? get error => _owner.warning ?? base.error;
  @override
  Future<void> syncAssignments() async {
    _owner.calls++;
  }
}

void main() {
  setUp(resetHomeOverdueGroupExpandedForTesting);

  testWidgets('manual refresh still syncs when reminders have a warning', (
    t,
  ) async {
    final s = _Store()
      ..replaceSyncReportForTest(const SyncReport(phase: SyncPhase.success))
      ..warning = '提醒权限需要处理';
    addTearDown(s.dispose);
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await t.tap(find.byTooltip('刷新作业'));
    expect(t.takeException(), isNull);
    expect(s.calls, 1);
  });
  testWidgets(
    'home sorts chronologically while recommendation remains upcoming',
    (t) async {
      final now = DateTime.now();
      final s = _Store(authenticated: true)
        ..replaceAssignmentsForTest([
          for (var i = 0; i < 5; i++)
            Assignment(
              id: 'cx:work:1:2:old$i',
              courseName: '样例课程',
              title: '过去作业$i',
              deadlineAt: now.subtract(Duration(days: i + 1)),
              requirementsText: '',
              status: 'pending',
              lastSyncedAt: now,
            ),
          Assignment(
            id: 'cx:work:1:2:soon',
            courseName: '样例课程',
            title: '下一份作业',
            deadlineAt: now.add(const Duration(days: 1)),
            requirementsText: '',
            status: 'pending',
            lastSyncedAt: now,
          ),
        ]);
      addTearDown(s.dispose);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(body: AssignmentListScreen()),
          ),
        ),
      );
      expect(find.byType(RefreshIndicator), findsOneWidget);
      expect(find.text('待办作业'), findsNothing);
      expect(find.textContaining('近期截止'), findsNothing);
      expect(find.textContaining('查看全部 5'), findsNothing);
      expect(
        t
            .widget<AssignmentCard>(find.byType(AssignmentCard).first)
            .assignment
            .title,
        '下一份作业',
      );
      expect(
        AssignmentQuery.nextActionable(
          s.home.courseAssignments,
          now: now,
        )?.title,
        '下一份作业',
      );
      final list = find.byType(Scrollable).first;
      // Past work sits in the bottom group, collapsed by default.
      final overdueHeader = find.byKey(
        const ValueKey('home-overdue-group-header'),
      );
      await t.scrollUntilVisible(overdueHeader, 200, scrollable: list);
      await t.pumpAndSettle();
      await t.tap(overdueHeader);
      await t.pumpAndSettle();
      for (var i = 0; i < 5; i++) {
        await t.scrollUntilVisible(find.text('过去作业$i'), 200, scrollable: list);
        expect(find.text('过去作业$i'), findsOneWidget);
      }
      expect(s.calls, 0);
    },
  );

  testWidgets('scrolling never syncs and explicit refresh remains available', (
    t,
  ) async {
    final s = _Store();
    addTearDown(s.dispose);
    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
      ),
    );
    await t.drag(find.byType(CustomScrollView), const Offset(0, 350));
    await t.pumpAndSettle();
    expect(s.calls, 0);
    await t.tap(find.byTooltip('刷新作业'));
    expect(s.calls, 1);
  });

  testWidgets('homework entry has a transparent paper surface', (t) async {
    final a = Assignment(
      id: 'cx:work:1:2:1',
      courseName: '大学物理',
      title: '练习',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: DateTime.now(),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: StudyAssistantTheme.light,
        home: Scaffold(
          body: AssignmentCard(
            assignment: a,
            now: DateTime.now(),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.byType(Card), findsNothing);
  });
}
