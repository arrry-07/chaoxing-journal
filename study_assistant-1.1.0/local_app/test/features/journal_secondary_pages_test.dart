import 'package:flutter/material.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_changes_screen.dart';
import 'package:study_assistant_mobile/src/features/course_list_screen.dart';
import 'package:study_assistant_mobile/src/features/daily_plan_screen.dart';
import 'package:study_assistant_mobile/src/features/display_settings_screen.dart';
import 'package:journal_core/journal_core.dart';
import '../support/core_test_fakes.dart' as f;

import '../support/test_assembler.dart';

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));

  testWidgets(
    'changes, courses, display settings and daily plan picker use Journal styling at 320w and 2x text without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      TestStorageSeeder.autoSyncDisabled();

      final now = DateTime.now();
      final store = JournalTestHarness.createControllers(
        sessionStore: f.Session(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
      addTearDown(store.dispose);
      await store.restoreSession();

      await (store.accountSessionRepository as LocalAssignmentRepository)
          .saveCourses(const [
            CourseRef(courseId: '1', clazzId: '2', name: '高等数学（一）'),
          ], account: 'A');
      await store.restoreSession();

      store.syncController.changes = [
        AssignmentChange(
          assignmentId: 'cx:work:1:2:10',
          title: '每周积分计算与讨论总结',
          courseName: '高等数学（一）',
          kind: AssignmentChangeKind.deadline,
          at: now,
          before: now.add(const Duration(days: 1)).toUtc().toIso8601String(),
          after: now.add(const Duration(days: 3)).toUtc().toIso8601String(),
        ),
        AssignmentChange(
          assignmentId: 'cx:work:1:2:11',
          title: '待确认原截止变明确',
          courseName: '高等数学（一）',
          kind: AssignmentChangeKind.deadline,
          at: now,
          before: '',
          after: now.add(const Duration(days: 2)).toUtc().toIso8601String(),
          beforeNoDeadline: false,
        ),
        AssignmentChange(
          assignmentId: 'cx:work:1:2:12',
          title: '原可信无截止变明确',
          courseName: '高等数学（一）',
          kind: AssignmentChangeKind.deadline,
          at: now,
          before: '',
          after: now.add(const Duration(days: 4)).toUtc().toIso8601String(),
          beforeNoDeadline: true,
        ),
      ];
      store.replaceAssignmentsForTest([
        Assignment(
          id: 'cx:work:1:2:10',
          courseName: '高等数学（一）',
          title: '逾期候选任务',
          deadlineAt: now.subtract(const Duration(hours: 2)),
          requirementsText: '',
          status: 'pending',
          lastSyncedAt: now,
        ),
      ]);

      Widget wrap(Widget child) => JournalScope(
        data: store,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          builder: (context, inner) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: inner!,
          ),
          home: child,
        ),
      );

      // 1. AssignmentChangesScreen
      await tester.pumpWidget(wrap(Scaffold(body: AssignmentChangesScreen())));
      await tester.pumpAndSettle();
      expect(find.text('作业变化'), findsOneWidget);
      expect(find.text('截止调整'), findsWidgets);
      expect(find.textContaining('截止：待确认 →'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('截止：未设置截止 →'), 150);
      expect(find.textContaining('截止：未设置截止 →'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. CourseListScreen displays CourseMark & SwitchListTile
      await tester.pumpWidget(wrap(CourseListScreen()));
      await tester.pumpAndSettle();
      expect(find.text('我的课程'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('高等数学（一）'), 150);
      expect(find.byType(CourseMark), findsOneWidget);
      expect(find.byIcon(Icons.functions_rounded), findsOneWidget);
      expect(find.byType(SwitchListTile), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. DisplaySettingsScreen updated responsive widget & info sheet copy
      await tester.pumpWidget(wrap(DisplaySettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('显示与小组件'), findsOneWidget);
      final widgetInfoBtn = find.byTooltip('查看说明');
      await tester.scrollUntilVisible(widgetInfoBtn, 150);
      await tester.ensureVisible(widgetInfoBtn);
      await tester.pumpAndSettle();
      await tester.tap(widgetInfoBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('2、4 或 6 条'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      // 4. DailyPlanScreen candidate picker bottom sheet renders overdue marker
      await tester.pumpWidget(wrap(DailyPlanScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('添加作业到计划'), 150);
      await tester.ensureVisible(find.text('添加作业到计划'));
      await tester.tap(find.text('添加作业到计划'));
      await tester.pumpAndSettle();
      expect(find.text('选择准备完成的作业'), findsOneWidget);
      expect(find.textContaining('已逾期'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
