import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/coursework_status_pill.dart';
import 'package:study_assistant_mobile/src/features/widgets/manual_home_card.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

Assignment sample(String id, {String status = 'pending', DateTime? due}) =>
    Assignment(
      id: 'cx:work:1:2:$id',
      title: '阅读材料与综合实验报告修订说明（2026）',
      courseName: '中国近现代史纲要与跨学科专题讨论课程',
      deadlineAt: due,
      requirementsText: '',
      status: status,
      lastSyncedAt: DateTime(2026, 11, 5),
    );

void main() {
  testWidgets('home restores journal heading without losing sync actions', (
    t,
  ) async {
    final s = JournalTestHarness.createControllers(
      sessionStore: SecureSessionStore(),
      notificationService: LocalNotificationService(),
      widgetSnapshotService: WidgetSnapshotService(),
    );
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
    expect(find.text('课业手记'), findsOneWidget);
    expect(find.text('CAMPUS JOURNAL   /   01'), findsNothing);
    expect(t.widget<Text>(find.text('课业手记')).style, Journal.tabTitle);
    expect(find.byTooltip('刷新作业'), findsOneWidget);
    expect(find.byTooltip('更多'), findsOneWidget);
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    expect(find.text('复制近 7 天待办'), findsOneWidget);
    expect(find.text('同步详情'), findsOneWidget);
  });

  testWidgets('unknown submission keeps exact label and never claims overdue', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        theme: StudyAssistantTheme.light,
        home: Scaffold(
          body: AssignmentCard(
            assignment: sample(
              'unknown',
              status: 'unknown',
              due: DateTime.utc(2026, 11, 4, 7, 49),
            ),
            now: DateTime.utc(2026, 11, 5),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('提交状态未知'), findsOneWidget);
    expect(find.textContaining('已逾期'), findsNothing);
    expect(find.text('15:49'), findsOneWidget);
  });

  testWidgets(
    'timeline time precedes title and remains usable at large sizes',
    (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      for (final scale in [1.0, 2.0]) {
        t.view.physicalSize = const Size(320, 900);
        var taps = 0;
        final a = sample('known', due: DateTime.utc(2026, 11, 6, 7, 49));
        await t.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  AssignmentCard(
                    assignment: a,
                    now: DateTime.utc(2026, 11, 5),
                    onTap: () => taps++,
                  ),
                ],
              ),
            ),
          ),
        );
        expect(t.takeException(), isNull);
        expect(find.text('15:49'), findsOneWidget);
        if (scale == 1.0) {
          expect(
            t.getRect(find.text('15:49')).right,
            lessThan(t.getRect(find.text(a.title)).left),
          );
        } else {
          expect(
            t.getRect(find.text('15:49')).bottom,
            lessThanOrEqualTo(t.getRect(find.text(a.title)).top),
          );
        }
        expect(find.textContaining('11月6日 15:49'), findsOneWidget);
        await t.tap(find.text(a.title));
        expect(taps, 1);
      }
    },
  );

  testWidgets(
    'course markers and classroom state fit narrow cards in both themes',
    (t) async {
      t.view.physicalSize = const Size(320, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final now = DateTime.utc(2026, 11, 5, 2);
      final task = Assignment(
        id: 'cx:activity:1:2:3',
        activityType: 42,
        courseName: '大学物理（下）实验与综合讨论',
        title: '随堂练习',
        deadlineAt: now.add(const Duration(hours: 5)),
        requirementsText: '',
        status: 'pending',
        lastSyncedAt: now,
      );
      final work = sample('known', due: task.deadlineAt);
      const manual = ManualEntry(
        id: 'experiment',
        title: '实验预习',
        kind: ManualEntry.kindTodo,
        course: ' 大学物理（下）实验与综合讨论 ',
      );

      for (final theme in [
        StudyAssistantTheme.light,
        StudyAssistantTheme.dark,
      ]) {
        final palette = theme.extension<JournalPalette>()!;
        for (final scale in [1.0, 2.0]) {
          await t.pumpWidget(
            MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      AssignmentCard(
                        assignment: task,
                        now: now,
                        compact: true,
                        onTap: () {},
                        onOpenAssignment: () {},
                      ),
                      AssignmentCard(assignment: work, now: now, onTap: () {}),
                      ManualHomeCard(
                        entry: manual,
                        now: now,
                        onTap: () {},
                        onToggleDone: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(t.takeException(), isNull);
          final labels = t.widgetList<JournalCourseLabel>(
            find.byType(JournalCourseLabel),
          );
          expect(labels.map((label) => label.color), [
            palette.courseDotColor('1:2'),
            palette.courseDotColor('1:2'),
            palette.courseDotColor(manual.course.trim()),
          ]);
          expect(find.text('任务'), findsOneWidget);
          expect(find.text('待提交'), findsNWidgets(2));
          expect(find.text('任务 · 待提交'), findsNothing);
          final launch = find.byKey(ValueKey('open-assignment-${task.id}'));
          expect(t.getSize(launch).height, greaterThanOrEqualTo(48));
          expect(t.getSize(launch).width, greaterThanOrEqualTo(48));
          if (scale == 1.0) {
            final icon = t.widget<Icon>(
              find.descendant(
                of: launch,
                matching: find.byIcon(Icons.open_in_new_rounded),
              ),
            );
            expect(icon.color, palette.subtle);
          }
        }
      }
    },
  );

  group('Phase 1A semantic vermilion & secondary readability', () {
    double linearChannel(double c) => c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

    double luminance(Color color) =>
        0.2126 * linearChannel(color.r) +
        0.7152 * linearChannel(color.g) +
        0.0722 * linearChannel(color.b);

    double contrastRatio(Color fg, Color bg) {
      final l1 = luminance(fg);
      final l2 = luminance(bg);
      return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
    }

    test('course color slots are stable and independently tuned by theme', () {
      const light = JournalPalette.light;
      const dark = JournalPalette.dark;
      expect(light.courseDotColor('1:2'), const Color(0xFF5E7496));
      expect(dark.courseDotColor('1:2'), const Color(0xFF93A8CA));
      expect(light.courseDotColor('2:3'), const Color(0xFFA86653));
      for (final p in [light, dark]) {
        final colors = {for (var i = 0; i < 8; i++) p.courseDotColor('$i')};
        expect(colors, hasLength(8));
        final pinnedSurface = Color.alphaBlend(
          p.cardEmphasisTintStart,
          p.sheet,
        );
        for (final color in colors) {
          expect(contrastRatio(color, pinnedSurface), greaterThanOrEqualTo(3));
        }
      }
    });

    test('home roles meet contrast targets on light and dark surfaces', () {
      for (final p in [JournalPalette.light, JournalPalette.dark]) {
        for (final pair in [
          (p.onPrimaryFill, p.primaryFill),
          (p.accent, p.sage),
          (p.todoGreen, p.todoGreenBg),
          (p.overdueSky, p.overdueSkyBg),
        ]) {
          expect(contrastRatio(pair.$1, pair.$2), greaterThanOrEqualTo(4.5));
        }
        for (final pair in [
          (p.subtle, p.parchment),
          (p.urgencySoonBar, p.sheet),
          (p.urgencyUpcomingBar, p.sheet),
          (p.urgencyUpcomingBar, p.paper),
        ]) {
          expect(
            contrastRatio(Color.alphaBlend(pair.$1, pair.$2), pair.$2),
            greaterThanOrEqualTo(3),
          );
        }
      }
    });

    test(
      'JournalPalette syncs vermilion and muted tokens across light & dark',
      () {
        const light = JournalPalette.light;
        const dark = JournalPalette.dark;

        expect(Journal.berry, const Color(0xFFB83227));
        expect(Journal.berryBg, const Color(0xFFFDF0EC));
        expect(Journal.berryBorder, const Color(0xFFEFC8BE));
        expect(Journal.muted, const Color(0xFF45403B));
        expect(Journal.examOrange, const Color(0xFFB45309));
        expect(Journal.todoGreen, const Color(0xFF2B7A4B));

        expect(light.berry, Journal.berry);
        expect(light.berryBg, Journal.berryBg);
        expect(light.berryBorder, Journal.berryBorder);
        expect(light.muted, Journal.muted);
        expect(light.examOrange, Journal.examOrange);
        expect(light.todoGreen, Journal.todoGreen);

        expect(dark.berry, const Color(0xFFEC776A));
        expect(dark.berryBg, const Color(0xFF33221E));
        expect(dark.berryBorder, const Color(0xFF6B3D32));
        expect(dark.muted, const Color(0xFFC7C1B8));
        expect(dark.examOrange, const Color(0xFFF0AA64));
        expect(dark.todoGreen, const Color(0xFF66C78C));

        expect(
          contrastRatio(light.berry, light.berryBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.berry, light.sheet),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.muted, light.paper),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.muted, light.parchment),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.examOrange, light.examOrangeBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.examOrange, light.sheet),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(light.todoGreen, light.todoGreenBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(light.todoGreen, light.sheet),
          greaterThanOrEqualTo(3.0),
        );

        expect(
          contrastRatio(dark.berry, dark.berryBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.berry, dark.sheet),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.muted, dark.paper),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.muted, dark.parchment),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.examOrange, dark.examOrangeBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.examOrange, dark.sheet),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(dark.todoGreen, dark.todoGreenBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.todoGreen, dark.sheet),
          greaterThanOrEqualTo(3.0),
        );

        final copied = light.copyWith(
          berryBorder: const Color(0xFF112233),
          berryBg: const Color(0xFF445566),
          muted: const Color(0xFF778899),
          examOrange: const Color(0xFFAA5500),
          todoGreen: const Color(0xFF116633),
        );
        expect(copied.berryBorder, const Color(0xFF112233));
        expect(copied.berryBg, const Color(0xFF445566));
        expect(copied.muted, const Color(0xFF778899));
        expect(copied.examOrange, const Color(0xFFAA5500));
        expect(copied.todoGreen, const Color(0xFF116633));
        expect(copied, isNot(equals(light)));
        expect(copied.dayHeading.color, const Color(0xFF778899));
        expect(copied.metadata.color, const Color(0xFF778899));

        final mid = light.lerp(dark, 0.5);
        expect(
          mid.berryBorder,
          Color.lerp(light.berryBorder, dark.berryBorder, 0.5),
        );
        expect(mid.berryBg, Color.lerp(light.berryBg, dark.berryBg, 0.5));
        expect(mid.muted, Color.lerp(light.muted, dark.muted, 0.5));
        expect(
          mid.examOrange,
          Color.lerp(light.examOrange, dark.examOrange, 0.5),
        );
        expect(mid.todoGreen, Color.lerp(light.todoGreen, dark.todoGreen, 0.5));

        expect(
          contrastRatio(light.overdueSky, light.overdueSkyBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(dark.overdueSky, dark.overdueSkyBg),
          greaterThanOrEqualTo(4.5),
        );
        for (final p in [light, dark]) {
          expect(contrastRatio(p.ink, p.sheet), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(p.muted, p.sheet), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(p.muted, p.paper), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(p.accent, p.slateBg), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(p.ochre, p.ochreBg), greaterThanOrEqualTo(4.5));
          expect(
            contrastRatio(p.onPrimaryFill, p.primaryFill),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrastRatio(p.onInvertedSurface, p.ink),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrastRatio(p.onPrimaryFill, p.berry),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrastRatio(p.snackActionColor, p.ink),
            greaterThanOrEqualTo(4.5),
          );
        }

        final skyCopied = light.copyWith(
          overdueSky: const Color(0xFF0284C7),
          overdueSkyBg: const Color(0xFFE0F2FE),
        );
        expect(skyCopied.overdueSky, const Color(0xFF0284C7));
        expect(skyCopied.overdueSkyBg, const Color(0xFFE0F2FE));
        expect(skyCopied, isNot(equals(light)));
        expect(
          mid.overdueSky,
          Color.lerp(light.overdueSky, dark.overdueSky, 0.5),
        );
        expect(
          mid.overdueSkyBg,
          Color.lerp(light.overdueSkyBg, dark.overdueSkyBg, 0.5),
        );
      },
    );

    test('dark segmented control tokens elevate thumb clearly over track', () {
      const light = JournalPalette.light;
      const dark = JournalPalette.dark;

      expect(dark.segmentTrack, const Color(0xFF1D1C19));
      expect(dark.segmentThumb, const Color(0xFF35342F));
      expect(dark.segmentThumb, isNot(dark.sheetElevated));
      expect(
        dark.segmentThumbBorder,
        Border.all(color: const Color(0xFF4E4A42), width: 0.8),
      );
      expect(
        contrastRatio(dark.segmentThumb, dark.segmentTrack),
        greaterThan(1.35),
      );

      expect(light.segmentTrack, light.parchment);
      expect(light.segmentThumb, light.sheet);
      expect(light.segmentThumbBorder, isNull);
    });
  });
}
