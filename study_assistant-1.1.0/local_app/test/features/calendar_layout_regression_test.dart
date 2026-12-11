import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

class _Store extends TestJournalScope {
  _Store()
    : super.create(
        sessionStore: SecureSessionStore(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      );
}

Assignment _work(
  String id, {
  required String title,
  required DateTime deadlineAt,
  String course = '课程',
  String courseId = 'c',
  String classId = 'k',
  bool trusted = true,
}) => Assignment(
  id: 'cx:work:$courseId:$classId:$id',
  courseName: course,
  title: title,
  requirementsText: '',
  status: 'pending',
  deadlineAt: deadlineAt,
  deadlineTrusted: trusted,
  lastSyncedAt: DateTime.utc(2026, 11, 1),
);

Assignment _exam(String id, {required DateTime start}) => Assignment(
  id: 'cx:exam:4:5:$id',
  source: AssignmentSource.exam,
  courseName: '考试课程',
  title: '考试',
  deadlineAt: null,
  requirementsText: '',
  status: 'unknown',
  lastSyncedAt: DateTime.utc(2026, 11, 1),
  exam: ExamInfo(
    examId: id,
    courseId: '4',
    clazzId: '5',
    startAt: start,
    startTrusted: true,
    lifecycle: 'scheduled',
  ),
);

Future<void> _pump(
  WidgetTester tester,
  _Store store, {
  required DateTime now,
  Size size = const Size(320, 640),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    JournalScope(
      data: store,
      child: MaterialApp(
        theme: StudyAssistantTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: CalendarScreen(clock: () => now)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _daySemantics(int month, int day, {bool today = false}) =>
    find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label ?? '').startsWith(
            '$month月$day日${today ? '，今天' : ''}',
          ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestStorageSeeder.empty());

  testWidgets('calendar cells fit trusted font at 320dp across text scales', (
    tester,
  ) async {
    await (FontLoader(
      Journal.bodyFamily,
    )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
    final now = DateTime.utc(2026, 11, 18, 2);
    for (final scale in [1.0, 1.38, 1.7, 2.0]) {
      final store = _Store()
        ..replaceAssignmentsForTest([
          _work(
            'today',
            title: '今日课业',
            deadlineAt: DateTime.utc(2026, 11, 18, 15, 59),
          ),
        ]);
      addTearDown(store.dispose);
      await _pump(tester, store, now: now, scale: scale);
      expect(tester.takeException(), isNull, reason: 'scale $scale');
      expect(find.byKey(const ValueKey('calendar-dots-18')), findsOneWidget);
      final cell = tester.getSize(_daySemantics(11, 18, today: true));
      expect(cell.height, greaterThanOrEqualTo(48), reason: 'scale $scale');
      if (scale == 1.0) {
        expect(cell.height, closeTo(48, 0.01));
        expect(
          tester.getTopLeft(find.text('18')).dy,
          closeTo(tester.getTopLeft(find.text('19')).dy, 0.01),
        );
        expect(
          find.byKey(const ValueKey('calendar-month-inline')),
          findsOneWidget,
        );
      }
      if (scale == 1.38) {
        expect(cell.height, greaterThan(48));
      }
      if (scale == 2.0) {
        expect(
          find.byKey(const ValueKey('calendar-month-stacked')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey('calendar-month-inline')).evaluate().length +
            find
                .byKey(const ValueKey('calendar-month-stacked'))
                .evaluate()
                .length,
        1,
        reason: 'scale $scale',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'six-week month keeps the last row selectable and agenda scrolls',
    (tester) async {
      await (FontLoader(
        Journal.bodyFamily,
      )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
      final now = DateTime.utc(2026, 8, 18, 2);
      final store = _Store()
        ..replaceAssignmentsForTest([
          for (var i = 1; i <= 7; i++)
            _work(
              'w$i',
              title: '作业$i',
              deadlineAt: DateTime.utc(2026, 8, 31, i, 0),
            ),
        ]);
      addTearDown(store.dispose);
      await _pump(tester, store, now: now, scale: 1.38);
      expect(tester.takeException(), isNull);

      final last = find.text('31');
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.text('8月31日 · 议程'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('作业7'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('作业7'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('calendar supports horizontal month swipe and week collapse', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 18, 2);
    final store = _Store();
    addTearDown(store.dispose);
    await _pump(tester, store, now: now, size: const Size(390, 840));

    expect(find.text('2026年11月'), findsOneWidget);
    final viewport = find.byKey(const ValueKey('calendar-grid-viewport'));
    final fullGridSize = tester.getSize(viewport);

    // Toggle week collapse: grid shrinks to a single row height.
    await tester.tap(find.byKey(const ValueKey('calendar-week-toggle')));
    await tester.pumpAndSettle();
    final collapsedSize = tester.getSize(viewport);
    expect(collapsedSize.height, lessThan(fullGridSize.height * 0.4));

    // Expand back to month view and swipe left to December 2026.
    await tester.tap(find.byKey(const ValueKey('calendar-week-toggle')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('2026年12月'), findsOneWidget);
  });

  testWidgets('compact and countdown preferences reach calendar cards', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final now = DateTime.utc(2026, 11, 18, 2);
      final store = _Store()
        ..replaceDisplayForTest(
          const DisplayPreferences(compact: true, countdown: true),
        )
        ..replaceAssignmentsForTest([
          _work(
            'today',
            title: '普通课业',
            deadlineAt: DateTime.utc(2026, 11, 18, 15, 59),
          ),
          _exam('exam', start: DateTime.utc(2026, 11, 18, 1)),
        ]);
      addTearDown(store.dispose);
      await _pump(tester, store, now: now, size: const Size(390, 900));
      final cards = tester.widgetList<AssignmentCard>(
        find.byType(AssignmentCard),
      );
      expect(cards, hasLength(2));
      expect(cards.every((card) => card.compact), isTrue);
      expect(cards.every((card) => card.countdown), isTrue);

      final workLabel = tester
          .getSemantics(find.bySemanticsLabel(RegExp('^普通课业，课程，')))
          .getSemanticsData()
          .label;
      expect(workLabel, contains('截止 11月18日 23:59'));
      expect(workLabel, contains('剩余'));

      final examLabel = tester
          .getSemantics(find.bySemanticsLabel(RegExp('^考试，考试课程，')))
          .getSemanticsData()
          .label;
      expect(examLabel, isNot(contains('剩余')));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'untrusted deadline card keeps its pending wording without countdown',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(390, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: AssignmentCard(
                assignment: _work(
                  'pending',
                  title: '待确认课业',
                  deadlineAt: DateTime.utc(2026, 11, 20, 15, 59),
                  trusted: false,
                ),
                now: DateTime.utc(2026, 11, 18, 2),
                countdown: true,
                onTap: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = tester
            .getSemantics(find.bySemanticsLabel(RegExp('^待确认课业，课程，')))
            .getSemanticsData()
            .label;
        expect(label, contains('截止时间待确认'));
        expect(label, isNot(contains('剩余')));
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'Phase 5A calendar shows warm vermilion cell tint only at >= 3 items, preserves today/selected/week/month & large text across themes',
    (tester) async {
      await (FontLoader(
        Journal.bodyFamily,
      )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
      final now = DateTime.utc(2026, 12, 28, 2); // Beijing Dec 28 10:00
      final day19TwoItems = DateTime.utc(2026, 12, 19, 1);
      final day28TodayThreeItems = DateTime.utc(2026, 12, 28, 3);
      final day29SelectedThreeItems = DateTime.utc(2026, 12, 29, 4);

      final store = _Store()
        ..replaceAssignmentsForTest([
          _work('d19-1', title: '两项之一', deadlineAt: day19TwoItems),
          _work('d19-2', title: '两项之二', deadlineAt: day19TwoItems),
          _work('d28-1', title: '今天三项之一', deadlineAt: day28TodayThreeItems),
          _work('d28-2', title: '今天三项之二', deadlineAt: day28TodayThreeItems),
          _work('d29-1', title: '明天三项之一', deadlineAt: day29SelectedThreeItems),
          _work('d29-2', title: '明天三项之二', deadlineAt: day29SelectedThreeItems),
          _exam('d29-3', start: day29SelectedThreeItems),
        ])
        ..replaceNotebookForTest(
          StudyNotebook(
            entries: [
              ManualEntry(
                id: 'm28',
                title: '今天三项之三',
                kind: 'todo',
                at: day28TodayThreeItems,
              ),
            ],
          ),
        );
      addTearDown(store.dispose);

      for (final brightness in [Brightness.light, Brightness.dark]) {
        final theme = brightness == Brightness.light
            ? StudyAssistantTheme.light
            : StudyAssistantTheme.dark;
        final palette = brightness == Brightness.light
            ? JournalPalette.light
            : JournalPalette.dark;
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
              home: Scaffold(body: CalendarScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: '$brightness');
        expect(
          find.byKey(const ValueKey('calendar-busy-day-2026-12-19')),
          findsNothing,
        );
        // Day 28 is initially selected, so solid selection covers busy tint; Day 29 (3 items, unselected) shows warm busy tint.
        expect(
          find.byKey(const ValueKey('calendar-busy-day-2026-12-28')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('calendar-busy-day-2026-12-29')),
          findsOneWidget,
        );
        final todayCell = find.byKey(const ValueKey('calendar-day-2026-12-28'));
        expect(todayCell, findsOneWidget);

        // Select day 29 (also 3+ items): day 28 falls back to busy warm tint + today ring; day 29 uses solid primaryFill.
        final day29 = find.descendant(
          of: find.byKey(const ValueKey('calendar-grid-viewport')),
          matching: find.text('29'),
        );
        await tester.ensureVisible(day29);
        await tester.pumpAndSettle();
        await tester.tap(day29);
        await tester.pumpAndSettle();
        expect(find.text('12月29日 · 议程'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('calendar-busy-day-2026-12-28')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('calendar-busy-day-2026-12-29')),
          findsNothing,
        );
        final day29Cell = find.byKey(const ValueKey('calendar-day-2026-12-29'));
        final day29Circle = tester.widget<AnimatedContainer>(
          find.descendant(
            of: day29Cell,
            matching: find.byType(AnimatedContainer),
          ),
        );
        final day29Decoration = day29Circle.decoration! as BoxDecoration;
        expect(day29Decoration.color, palette.primaryFill);

        // Week collapse toggle + cross-year navigation at 2.0x text scale.
        final weekToggle = find.byKey(const ValueKey('calendar-week-toggle'));
        await tester.ensureVisible(weekToggle);
        await tester.pumpAndSettle();
        await tester.tap(weekToggle);
        await tester.pumpAndSettle();
        final nextMonth = find.byTooltip('下个月');
        await tester.scrollUntilVisible(
          nextMonth,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(nextMonth);
        await tester.pumpAndSettle();
        expect(find.text('2027年1月'), findsOneWidget);
        final backToday = find.text('回今天');
        await tester.scrollUntilVisible(
          backToday,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(backToday);
        await tester.pumpAndSettle();
        expect(find.text('2026年12月'), findsOneWidget);
        await tester.scrollUntilVisible(
          weekToggle,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(weekToggle);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$brightness');
      }
    },
  );

  testWidgets(
    'calendar week toggle handle meets 44dp height, dark contrast, and renders no extra text hint',
    (tester) async {
      final now = DateTime.utc(2026, 12, 10, 2);
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final (label, theme) in [
        ('light', StudyAssistantTheme.light),
        ('dark', StudyAssistantTheme.dark),
      ]) {
        final store = _Store();
        addTearDown(store.dispose);
        final palette = theme.extension<JournalPalette>()!;

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: theme,
              themeAnimationDuration: Duration.zero,
              home: Scaffold(body: CalendarScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final weekToggle = find.byKey(const ValueKey('calendar-week-toggle'));
        expect(weekToggle, findsOneWidget, reason: label);
        expect(
          tester.getSize(weekToggle).height,
          greaterThanOrEqualTo(48.0),
          reason: label,
        );
        expect(
          find.descendant(of: weekToggle, matching: find.byType(Text)),
          findsNothing,
          reason: '$label should not add text hint',
        );

        final handleFinder = find.descendant(
          of: weekToggle,
          matching: find.byType(Container),
        );
        expect(handleFinder, findsOneWidget, reason: label);
        final handleSize = tester.getSize(handleFinder);
        expect(handleSize, const Size(34.0, 4.0), reason: label);
        final decoration =
            tester.widget<Container>(handleFinder).decoration! as BoxDecoration;
        expect(decoration.color, palette.ruleStrong, reason: label);
      }
    },
  );

  testWidgets(
    'collapsed week view swipes by 7 days across month boundary and semantics skip zero counts',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final now = DateTime.utc(2026, 11, 28, 2); // Sat Nov 28, 2026 Beijing
        final store = _Store()
          ..replaceAssignmentsForTest([
            _work(
              'overdue',
              title: '逾期作业',
              deadlineAt: DateTime.utc(2026, 11, 25, 2),
            ),
          ])
          ..replaceNotebookForTest(
            StudyNotebook(
              entries: [
                ManualEntry(
                  id: 'me-1',
                  title: '个人口试',
                  kind: ManualEntry.kindExam,
                  at: DateTime.utc(2026, 11, 28, 4),
                ),
              ],
            ),
          );
        addTearDown(store.dispose);
        await _pump(tester, store, now: now, size: const Size(390, 840));

        // Blank day reports concise '无安排' without zero counts.
        final blankLabel = tester
            .getSemantics(_daySemantics(11, 27))
            .getSemanticsData()
            .label;
        expect(blankLabel, '11月27日，无安排');

        // Overdue homework day reports '已逾期作业' and omits zero categories.
        final overdueLabel = tester
            .getSemantics(_daySemantics(11, 25))
            .getSemanticsData()
            .label;
        expect(overdueLabel, contains('1份已逾期作业'));
        expect(overdueLabel, isNot(contains('0份')));

        // Manual exam day reports '个人考试'.
        final examLabel = tester
            .getSemantics(_daySemantics(11, 28, today: true))
            .getSemanticsData()
            .label;
        expect(examLabel, contains('1项个人考试'));

        // Collapse to week view and swipe left -> advances +7 days to Dec 5, 2026.
        await tester.tap(find.byKey(const ValueKey('calendar-week-toggle')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('calendar-week-page-view')),
          findsOneWidget,
        );
        await tester.drag(
          find.byKey(const ValueKey('calendar-week-page-view')),
          const Offset(-300, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('2026年12月'), findsOneWidget);
        expect(find.text('12月5日 · 议程'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'FB-021 today circle, date numeral, today bar, and event dots stay non-overlapping across scales, themes, selection states, and month/week views',
    (tester) async {
      await (FontLoader(
        Journal.bodyFamily,
      )..addFont(rootBundle.load('assets/type/LXGWWenKaiScreen.ttf'))).load();
      final now = DateTime.utc(2026, 11, 18, 2); // Beijing Nov 18 10:00

      void assertTodayGeometry(String label) {
        final cellFinder = find.byKey(
          const ValueKey('calendar-day-2026-11-18'),
        );
        final circleFinder = find.descendant(
          of: cellFinder,
          matching: find.byType(AnimatedContainer),
        );
        final textFinder = find.descendant(
          of: cellFinder,
          matching: find.text('18'),
        );
        final barFinder = find.byKey(
          const ValueKey('calendar-today-bar-2026-11-18'),
        );
        final dotsFinder = find.byKey(const ValueKey('calendar-dots-18'));

        expect(cellFinder, findsOneWidget, reason: '$label: cell');
        expect(circleFinder, findsOneWidget, reason: '$label: circle');
        expect(textFinder, findsOneWidget, reason: '$label: text');
        expect(barFinder, findsOneWidget, reason: '$label: bar');
        expect(dotsFinder, findsOneWidget, reason: '$label: dots');

        final cellRect = tester.getRect(cellFinder);
        final circleRect = tester.getRect(circleFinder);
        final textRect = tester.getRect(textFinder);
        final barRect = tester.getRect(barFinder);
        final dotsRect = tester.getRect(dotsFinder);

        expect(
          textRect.top,
          greaterThanOrEqualTo(circleRect.top + 1.5),
          reason: '$label: numeral top clearance inside circle',
        );
        expect(
          textRect.bottom,
          lessThanOrEqualTo(circleRect.bottom - 1.5),
          reason: '$label: numeral bottom clearance inside circle',
        );
        expect(
          textRect.left,
          greaterThanOrEqualTo(circleRect.left + 1.5),
          reason: '$label: numeral left clearance inside circle',
        );
        expect(
          textRect.right,
          lessThanOrEqualTo(circleRect.right - 1.5),
          reason: '$label: numeral right clearance inside circle',
        );

        expect(
          textRect.overlaps(barRect),
          isFalse,
          reason: '$label: numeral must not overlap today bar',
        );
        expect(
          circleRect.overlaps(barRect),
          isFalse,
          reason: '$label: circle must not overlap today bar',
        );
        expect(
          barRect.top,
          greaterThanOrEqualTo(circleRect.bottom + 1.5),
          reason: '$label: today bar must sit below circle with gap',
        );

        expect(
          barRect.overlaps(dotsRect),
          isFalse,
          reason: '$label: today bar must not overlap event dots',
        );
        expect(
          dotsRect.top,
          greaterThanOrEqualTo(barRect.bottom + 1.5),
          reason: '$label: event dots must sit below today bar with gap',
        );

        expect(
          circleRect.top,
          greaterThanOrEqualTo(cellRect.top - 0.01),
          reason: '$label: circle within cell top',
        );
        expect(
          dotsRect.bottom,
          lessThanOrEqualTo(cellRect.bottom + 0.01),
          reason: '$label: dots within cell bottom',
        );
        expect(tester.takeException(), isNull, reason: '$label: no exception');
      }

      for (final (themeName, theme) in [
        ('light', StudyAssistantTheme.light),
        ('dark', StudyAssistantTheme.dark),
      ]) {
        for (final scale in [1.0, 1.5, 2.0]) {
          final store = _Store()
            ..replaceAssignmentsForTest([
              _work(
                'today-work',
                title: '今日作业',
                deadlineAt: DateTime.utc(2026, 11, 18, 15, 59),
              ),
              _exam('today-exam', start: DateTime.utc(2026, 11, 18, 4)),
            ]);
          addTearDown(store.dispose);

          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp(
                theme: theme,
                themeAnimationDuration: Duration.zero,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(body: CalendarScreen(clock: () => now)),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Month view · today selected
          assertTodayGeometry('$themeName scale=$scale month selected');

          // 2. Month view · today unselected (select day 19)
          final day19 = find.descendant(
            of: find.byKey(const ValueKey('calendar-day-2026-11-19')),
            matching: find.text('19'),
          );
          await tester.tap(day19);
          await tester.pumpAndSettle();
          assertTodayGeometry('$themeName scale=$scale month unselected');

          // 3. Week view · today unselected
          final weekToggle = find.byKey(const ValueKey('calendar-week-toggle'));
          await tester.ensureVisible(weekToggle);
          await tester.pumpAndSettle();
          await tester.tap(weekToggle);
          await tester.pumpAndSettle();
          assertTodayGeometry('$themeName scale=$scale week unselected');

          // 4. Week view · today selected
          final todayInWeek = find.descendant(
            of: find.byKey(const ValueKey('calendar-day-2026-11-18')),
            matching: find.text('18'),
          );
          await tester.tap(todayInWeek);
          await tester.pumpAndSettle();
          assertTodayGeometry('$themeName scale=$scale week selected');

          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );
}
