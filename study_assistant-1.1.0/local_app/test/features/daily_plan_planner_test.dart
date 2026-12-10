import 'dart:async';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:study_assistant_mobile/src/features/daily_plan_screen.dart';
import 'package:journal_core/journal_core.dart';

import '../support/core_test_fakes.dart' as f;

import '../support/test_assembler.dart';

final _fixedNow = DateTime.utc(2026, 11, 20, 4);

Assignment _exam(DateTime start, DateTime end, {bool startTrusted = true}) => f
    .sample('exam')
    .copyWith(
      id: 'cx:exam:1:2:exam',
      source: AssignmentSource.exam,
      title: '模拟考试',
      deadlineAt: end,
      exam: ExamInfo(
        examId: 'exam',
        courseId: '1',
        clazzId: '2',
        startAt: start,
        endAt: end,
        startTrusted: startTrusted,
        endTrusted: true,
        lifecycle: 'scheduled',
      ),
    );

Future<JournalControllers> _setup(
  f.Session session, {
  f.Notifications? notifications,
}) async {
  TestStorageSeeder.autoSyncDisabled();
  final store = notifications == null
      ? f.makeControllers(session, clock: () => _fixedNow)
      : JournalTestHarness.createControllers(
          sessionStore: session,
          notificationService: notifications,
          widgetSnapshotService: f.WidgetService(),
          clock: () => _fixedNow,
        );
  await store.restoreSession();
  await (store.accountSessionRepository as LocalAssignmentRepository)
      .mergeAndSave([f.sample('shared')]);
  await store.restoreSession();
  return store;
}

class _FailingSaveStore extends TestJournalScope {
  _FailingSaveStore()
    : super.create(
        sessionStore: f.Session(),
        notificationService: f.Notifications(),
        widgetSnapshotService: f.WidgetService(),
        clock: () => _fixedNow,
      ) {
    bindOverrides(
      home: _FailHomeView(controllers!.home, pulse: pulse),
      notebook: _FailNotebookView(controllers!.notebook, pulse: pulse),
      reminders: _FailRemindersView(controllers!.reminders, pulse: pulse),
    );
  }
}

class _FailHomeView extends DelegatingHomeCourseworkFeed {
  _FailHomeView(super.base, {super.pulse});
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => false;
}

class _FailNotebookView extends DelegatingManualNotebookActions {
  _FailNotebookView(super.base, {super.pulse});
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => false;
}

class _FailRemindersView extends DelegatingReminderSettingsActions {
  _FailRemindersView(super.base, {super.pulse});
  @override
  Future<bool> savePersonal(
    PersonalWorkspace Function(PersonalWorkspace) update,
    int expectedEpoch,
  ) async => false;
}

Future<_FailingSaveStore> _setupFailingSave() async {
  TestStorageSeeder.autoSyncDisabled();
  final store = _FailingSaveStore();
  await store.restoreSession();
  await (store.accountSessionRepository as LocalAssignmentRepository)
      .mergeAndSave([f.sample('shared')]);
  await store.restoreSession();
  return store;
}

Future<void> _scrollPlannerTo(WidgetTester tester, Finder finder) async {
  final plannerList = find.byType(ListView).last;
  final plannerScrollable = find
      .descendant(of: plannerList, matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(finder, 180, scrollable: plannerScrollable);
  await tester.pumpAndSettle();
}

Future<({Completer<void> gate, Future<bool> save})> _pauseReminderRuleSave(
  WidgetTester tester,
  JournalScopeData store,
  f.Notifications notifications,
) async {
  final gate = notifications.gate = Completer<void>();
  final started = notifications.started = Completer<void>();
  final save = store.reminders.saveReminderRule([7]);
  await tester.pump();
  expect(started.isCompleted, isTrue);
  return (gate: gate, save: save);
}

void main() {
  testWidgets('bottom action guides selection and generates before saving', (
    tester,
  ) async {
    await (FontLoader(
      Journal.bodyFamily,
    )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
    final boundary = GlobalKey();
    Future<void> capture(String name) async {
      if (!const bool.fromEnvironment('CAPTURE_UI')) return;
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final out = Directory(
          '${Directory.systemTemp.path}/learning-assistant-visual',
        );
        await out.create(recursive: true);
        await File(
          '${out.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: JournalScope(
          data: store,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: DailyPlanScreen(clock: () => _fixedNow),
          ),
        ),
      ),
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('planning-save'));
    await capture('generate');
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('请先勾选要规划的作业，再填写预计耗时。'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
      '25',
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    await capture('save');
    expect(find.text('加入当天计划'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(store.notebook.personal.plans.single.minutes, 25);
  });

  Future<void> pumpPlanScreen(
    WidgetTester tester,
    JournalScopeData store,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
  }

  Future<void> openPlanner(
    WidgetTester tester,
    JournalScopeData store, {
    String assignmentId = 'cx:work:1:2:shared',
  }) async {
    await pumpPlanScreen(tester, store);
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '60');
    await tester.tap(find.byKey(ValueKey('planning-candidate-$assignmentId')));
    await tester.pump();
    await tester.enterText(
      find.byKey(ValueKey('planning-estimate-$assignmentId')),
      '25',
    );
  }

  testWidgets('planner explains three sections with a fixed example', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
    expect(find.text('安排学习时间'), findsOneWidget);
    expect(find.text('选作业、填预计耗时，根据可用时间生成安排。'), findsOneWidget);
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();

    expect(find.text('选择作业'), findsOneWidget);
    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-budget')),
    );
    expect(find.text('填写可用时间与耗时'), findsOneWidget);
    final budget = tester.widget<TextField>(
      find.byKey(const ValueKey('planning-budget')),
    );
    expect(budget.decoration?.labelText, '当天可用时间（分钟）');
    expect(find.text('示例：今天有 60 分钟，两份作业预计各 30 分钟，可生成安排后再确认。'), findsOneWidget);

    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-generate')),
    );
    expect(find.text('查看安排'), findsOneWidget);
    expect(find.text('生成安排'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner remains usable at 320dp with double text', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: DailyPlanScreen(clock: () => _fixedNow),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('安排学习时间'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();

    await _scrollPlannerTo(tester, find.text('填写可用时间与耗时'));
    expect(find.text('填写可用时间与耗时'), findsOneWidget);
    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-generate')),
    );
    expect(find.text('查看安排'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plannerOperableAt320x640WithKeyboardAndDoubleText', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              viewInsets: const EdgeInsets.only(bottom: 300),
            ),
            child: child!,
          ),
          home: DailyPlanScreen(clock: () => _fixedNow),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('安排学习时间'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();

    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pumpAndSettle();
    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-budget')),
    );
    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '60');
    await _scrollPlannerTo(
      tester,
      find.byKey(const ValueKey('planning-generate')),
    );
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();

    expect(find.text('查看安排'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner validates available time and estimated duration', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await openPlanner(tester, store);
    final action = find.byKey(const ValueKey('planning-save'));

    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '0');
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('当天可用时间应为1至1440分钟'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '60');
    await tester.enterText(
      find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
      '0',
    );
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(find.text('预计耗时应为1至1440分钟；未填写的作业不会被自动安排'), findsOneWidget);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner shows insufficient available time as manual work', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await openPlanner(tester, store);
    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '20');
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('预计耗时超过当天剩余可用时间'), findsWidgets);
    expect(find.text('重新生成安排'), findsWidgets);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner displays and preserves existing same-day work', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    final day = PersonalWorkspace.dayKey(_fixedNow);
    await store.notebook.savePersonal(
      (workspace) => workspace.withPlans([DailyPlanItem('existing', day, 20)]),
      store.session.accountEpoch,
    );
    await openPlanner(tester, store);
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    await _scrollPlannerTo(tester, find.text('已有未完成计划占用 20 分钟'));
    expect(find.text('预计剩余 15 分钟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    expect(store.notebook.personal.plans.length, 2);
    expect(
      store.notebook.personal.plans.map((plan) => plan.assignmentId),
      containsAll(['existing', 'cx:work:1:2:shared']),
    );
  });

  Future<void> failDeadlineRead(JournalControllers store) async {
    final original = store.home.findAssignment('cx:work:1:2:shared')!;
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([
          original.copyWith(
            clearDeadlineAt: true,
            deadlineTrusted: false,
            deadlineReadFailed: true,
            lastSyncedAt: original.lastSyncedAt.add(const Duration(seconds: 1)),
          ),
        ], completeSync: false);
    await store.refreshAssignments();
    expect(
      store.home.findAssignment(original.id)!.deadlineAt,
      original.deadlineAt,
    );
    expect(store.home.findAssignment(original.id)!.deadlineReadFailed, isTrue);
  }

  testWidgets('planner shows a confirmed deadline in Beijing time', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([
          f
              .sample('shared')
              .copyWith(deadlineAt: DateTime.utc(2030, 11, 6, 16, 30)),
        ]);
    await store.refreshAssignments();
    await openPlanner(tester, store);
    expect(find.textContaining('2030年11月7日 00:30'), findsOneWidget);
    expect(find.textContaining('未设置截止时间'), findsNothing);
  });

  for (final startTrusted in [true, false]) {
    final description = startTrusted
        ? 'the opening time'
        : 'an uncertain start';

    testWidgets('manual add shows $description for an exam', (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      final start = _fixedNow.add(const Duration(days: 2));
      final end = start.add(const Duration(hours: 2));
      store.replaceAssignmentsForTest([
        _exam(start, end, startTrusted: startTrusted),
      ]);
      await pumpPlanScreen(tester, store);
      await tester.tap(find.text('添加作业到计划'));
      await tester.pumpAndSettle();

      final opening = DateFormat(
        'M月d日 HH:mm',
      ).format(AssignmentQuery.beijing(start));
      expect(find.text('模拟考试'), findsOneWidget);
      expect(
        find.textContaining(startTrusted ? '开考 $opening' : '开考时间待确认'),
        findsOneWidget,
      );
      expect(find.textContaining('截止 '), findsNothing);
    });

    testWidgets('planner candidate shows $description for an exam', (
      tester,
    ) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      final start = _fixedNow.add(const Duration(days: 2));
      final end = start.add(const Duration(hours: 2));
      final exam = _exam(start, end, startTrusted: startTrusted);
      store.replaceAssignmentsForTest([exam]);
      await pumpPlanScreen(tester, store);
      await tester.tap(find.text('安排学习时间'));
      await tester.pumpAndSettle();

      final opening = DateFormat(
        'yyyy年M月d日 HH:mm',
      ).format(start.add(const Duration(hours: 8)));
      final candidate = find.byKey(ValueKey('planning-candidate-${exam.id}'));
      expect(candidate, findsOneWidget);
      expect(
        find.descendant(
          of: candidate,
          matching: find.textContaining(
            startTrusted ? '开考 $opening' : '开考时间待确认',
          ),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('regenerating uses a newly failed deadline read', (tester) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await openPlanner(tester, store);
    await failDeadlineRead(store);
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    expect(find.text('自动纳入'), findsNothing);
    expect(find.textContaining('截止时间读取失败'), findsWidgets);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner preserves explicit no-deadline semantics', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave([
          f
              .sample('shared')
              .copyWith(clearDeadlineAt: true, deadlineTrusted: true),
        ]);
    // A newly fetched, explicit no-deadline item must actually clear the model.
    store.replaceAssignmentsForTest([
      f.sample('shared').copyWith(clearDeadlineAt: true, deadlineTrusted: true),
    ]);
    await openPlanner(tester, store);
    expect(find.textContaining('无截止日期'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    expect(find.text('自动纳入'), findsNothing);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets(
    'unrelated refresh still permits save and repeated taps do not duplicate',
    (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      await openPlanner(tester, store);
      await tester.tap(find.byKey(const ValueKey('planning-generate')));
      await tester.pumpAndSettle();
      await (store.accountSessionRepository as LocalAssignmentRepository)
          .mergeAndSave([f.sample('shared').copyWith(lastSyncedAt: _fixedNow)]);
      await store.refreshAssignments();
      await tester.tap(find.byKey(const ValueKey('planning-save')));
      await tester.tap(find.byKey(const ValueKey('planning-save')));
      await tester.pumpAndSettle();
      expect(store.notebook.personal.plans.length, 1);
      expect(store.notebook.personal.plans.single.minutes, 25);
    },
  );

  for (final logout in [false, true]) {
    testWidgets(
      'queued planner write rejects ${logout ? 'logout' : 'changed status'} before commit',
      (tester) async {
        final n = f.Notifications();
        final store = await _setup(f.Session(), notifications: n);
        addTearDown(store.dispose);
        await openPlanner(tester, store);
        await tester.tap(find.byKey(const ValueKey('planning-generate')));
        await tester.pumpAndSettle();
        final earlier = await _pauseReminderRuleSave(tester, store, n);
        await tester.tap(find.byKey(const ValueKey('planning-save')));
        await tester.pump();
        Future<void>? leaving;
        if (logout) {
          leaving = store.session
              .logout(); // epoch changes immediately, before queued work
        } else {
          store.replaceAssignmentsForTest([
            f.sample('shared', status: 'submitted'),
          ]);
        }
        earlier.gate.complete();
        await tester.pumpAndSettle();
        expect(await earlier.save, isTrue);
        if (leaving != null) await leaving;
        expect(store.notebook.personal.plans, isEmpty);
        expect(
          find.textContaining(logout ? '加入当天计划失败' : '重新生成安排'),
          findsWidgets,
        );
      },
    );
  }

  testWidgets('confirmation rejects a newly failed deadline read', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await openPlanner(tester, store);
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    await failDeadlineRead(store);
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(store.notebook.personal.plans, isEmpty);
    expect(find.textContaining('重新生成安排'), findsWidgets);
  });

  testWidgets('confirmation rechecks budget consumed by new same-day plans', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    await openPlanner(tester, store);
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    final day = PersonalWorkspace.dayKey(_fixedNow);
    await store.notebook.savePersonal(
      (w) => w.withPlans([DailyPlanItem('another-task', day, 50)]),
      store.session.accountEpoch,
    );
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(store.notebook.personal.plans.map((p) => p.assignmentId), [
      'another-task',
    ]);
    expect(find.textContaining('重新生成安排'), findsWidgets);
  });

  for (final queued in [false, true]) {
    testWidgets(
      '${queued ? 'queued confirmation' : 'confirmation'} rejects a shifted exam start with the same end',
      (tester) async {
        final notifications = f.Notifications();
        final store = await _setup(f.Session(), notifications: notifications);
        addTearDown(store.dispose);
        final start = _fixedNow.add(const Duration(days: 2));
        final end = start.add(const Duration(hours: 2));
        final exam = _exam(start, end);
        store.replaceAssignmentsForTest([exam]);
        await openPlanner(tester, store, assignmentId: exam.id);
        await tester.tap(find.byKey(const ValueKey('planning-generate')));
        await tester.pumpAndSettle();
        expect(find.text('加入当天计划'), findsOneWidget);

        void shiftStart() => store.replaceAssignmentsForTest([
          _exam(start.add(const Duration(minutes: 30)), end),
        ]);

        final confirm = find.byKey(const ValueKey('planning-save'));
        if (queued) {
          final earlier = await _pauseReminderRuleSave(
            tester,
            store,
            notifications,
          );
          await tester.tap(confirm);
          await tester.pump();
          shiftStart();
          earlier.gate.complete();
          await tester.pumpAndSettle();
          expect(await earlier.save, isTrue);
        } else {
          shiftStart();
          await tester.tap(confirm);
          await tester.pumpAndSettle();
        }

        expect(store.notebook.personal.plans, isEmpty);
        final message = queued ? '作业或当天计划已变化' : '作业信息已变化';
        expect(find.text('$message，请重新生成安排'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'confirmation accepts the same exam times refreshed as local time',
    (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      final start = _fixedNow.add(const Duration(days: 2));
      final end = start.add(const Duration(hours: 2));
      final exam = _exam(start, end);
      store.replaceAssignmentsForTest([exam]);
      await openPlanner(tester, store, assignmentId: exam.id);
      await tester.tap(find.byKey(const ValueKey('planning-generate')));
      await tester.pumpAndSettle();
      expect(find.text('加入当天计划'), findsOneWidget);

      store.replaceAssignmentsForTest([_exam(start.toLocal(), end.toLocal())]);
      await tester.tap(find.byKey(const ValueKey('planning-save')));
      await tester.pumpAndSettle();

      expect(store.notebook.personal.plans.map((plan) => plan.assignmentId), [
        exam.id,
      ]);
      expect(find.text('已加入当天计划'), findsOneWidget);
    },
  );

  testWidgets(
    'rule planner previews and saves only explicitly confirmed work',
    (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
        ),
      );
      await tester.tap(find.text('安排学习时间'));
      await tester.pumpAndSettle();

      expect(find.text('安排学习时间'), findsWidgets);
      await tester.enterText(
        find.byKey(const ValueKey('planning-budget')),
        '60',
      );
      await tester.tap(
        find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
        '25',
      );
      await tester.tap(find.byKey(const ValueKey('planning-generate')));
      await tester.pumpAndSettle();

      await _scrollPlannerTo(
        tester,
        find.byKey(const ValueKey('planning-suggested-cx:work:1:2:shared')),
      );
      expect(find.text('自动纳入'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('planning-suggested-cx:work:1:2:shared')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('planning-save')));
      await tester.pumpAndSettle();

      expect(
        store.notebook.personal.plans.single.assignmentId,
        'cx:work:1:2:shared',
      );
      expect(store.notebook.personal.plans.single.minutes, 25);
      expect(find.text('已加入当天计划'), findsOneWidget);
    },
  );

  testWidgets('planner never guesses a missing estimate', (tester) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();

    expect(find.textContaining('需要填写预计耗时'), findsWidgets);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('planning-save')),
    );
    expect(save.onPressed, isNotNull);
    expect(find.text('加入当天计划'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(find.text('加入当天计划'), findsNothing);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner invalidates a preview after budget or estimate edits', (
    tester,
  ) async {
    final store = await _setup(f.Session());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
      '25',
    );
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    expect(find.text('自动纳入'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('planning-budget')), '20');
    await tester.pump();

    expect(find.text('自动纳入'), findsNothing);
    final save = tester.widget<FilledButton>(
      find.byKey(const ValueKey('planning-save')),
    );
    expect(save.onPressed, isNotNull);
    expect(find.text('加入当天计划'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();
    expect(find.text('加入当天计划'), findsNothing);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner rejects confirmation after the account changes', (
    tester,
  ) async {
    final session = f.Session();
    final store = await _setup(session);
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
      '25',
    );
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();

    session.account = 'B';
    await store.restoreSession();
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('账号已变化'), findsOneWidget);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets('planner keeps the sheet open and reports a failed save', (
    tester,
  ) async {
    final store = await _setupFailingSave();
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      JournalScope(
        data: store,
        child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
      ),
    );
    await tester.tap(find.text('安排学习时间'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('planning-candidate-cx:work:1:2:shared')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('planning-estimate-cx:work:1:2:shared')),
      '25',
    );
    await tester.tap(find.byKey(const ValueKey('planning-generate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('planning-save')));
    await tester.pumpAndSettle();

    expect(find.text('安排学习时间'), findsWidgets);
    expect(find.textContaining('加入当天计划失败'), findsOneWidget);
    expect(store.notebook.personal.plans, isEmpty);
  });

  testWidgets(
    'manual add rejects save after account changes while dialog open',
    (tester) async {
      final session = f.Session();
      final store = await _setup(session);
      addTearDown(store.dispose);
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(home: DailyPlanScreen(clock: () => _fixedNow)),
        ),
      );
      await tester.tap(find.text('添加作业到计划'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('shared'));
      await tester.pumpAndSettle();

      session.account = 'B';
      await store.restoreSession();
      await tester.pump();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(store.notebook.personal.plans, isEmpty);
      expect(find.textContaining('保存失败'), findsOneWidget);
    },
  );

  testWidgets(
    'planner sheet lifts above soft keyboard via viewInsets.bottom (UI-022)',
    (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(viewInsets: const EdgeInsets.only(bottom: 280)),
              child: child!,
            ),
            home: DailyPlanScreen(clock: () => _fixedNow),
          ),
        ),
      );
      final openPlannerTile = find.text('安排学习时间');
      await tester.scrollUntilVisible(
        openPlannerTile,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(openPlannerTile);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const ValueKey('planning-save'));
      await tester.scrollUntilVisible(
        saveBtn,
        200,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(saveBtn, findsOneWidget);
      final saveRect = tester.getRect(saveBtn);
      // Above the 280dp keyboard inset on an 800dp viewport -> bottom <= 520dp
      expect(saveRect.bottom, lessThanOrEqualTo(520.0));
    },
  );

  testWidgets(
    'undoing plan removal preserves a newly re-added plan for the same day and assignment',
    (tester) async {
      final store = await _setup(f.Session());
      addTearDown(store.dispose);
      final day = PersonalWorkspace.dayKey(_fixedNow);
      await store.notebook.savePersonal(
        (workspace) =>
            workspace.withPlans([DailyPlanItem('cx:work:1:2:shared', day, 30)]),
        store.session.accountEpoch,
      );

      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp(
            home: DailyPlanScreen(
              focusAssignmentId: 'cx:work:1:2:shared',
              clock: () => _fixedNow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('移出计划'));
      await tester.pumpAndSettle();
      expect(store.notebook.personal.plans, isEmpty);
      expect(find.text('撤销'), findsOneWidget);

      // Re-add the same assignment on the same day with updated duration and done state.
      await store.notebook.savePersonal(
        (workspace) => workspace.withPlans([
          DailyPlanItem('cx:work:1:2:shared', day, 60, done: true),
        ]),
        store.session.accountEpoch,
      );
      await tester.pump();

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(store.notebook.personal.plans, hasLength(1));
      expect(store.notebook.personal.plans.single.minutes, 60);
      expect(store.notebook.personal.plans.single.done, isTrue);
      expect(find.text('该课业已在计划中，保留当前设置'), findsOneWidget);
    },
  );
}
