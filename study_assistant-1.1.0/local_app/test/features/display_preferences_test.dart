import 'package:journal_core/journal_core.dart';
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:study_assistant_mobile/src/services/interaction_feedback_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/display_settings_screen.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:study_assistant_mobile/src/features/widgets/assignment_card.dart';
import 'package:study_assistant_mobile/src/features/widgets/manual_home_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/features/widgets/appearance_controls.dart';

import '../fixtures/painted_switch_track.dart';

import '../support/test_assembler.dart';

class _Widgets extends WidgetSnapshotService {
  List<WidgetSnapshotItem> items = [];
  int saves = 0;
  @override
  Future<void> saveSnapshot(List<WidgetSnapshotItem> snapshots) async {
    saves++;
    items = snapshots;
  }
}

class _BlockedJournal extends LocalAssignmentRepository {
  final read = Completer<List<Assignment>>();

  @override
  Future<List<Assignment>> loadJournal() => read.future;
}

JournalControllers store() => JournalTestHarness.createControllers(
  sessionStore: SecureSessionStore(),
  notificationService: LocalNotificationService(),
  widgetSnapshotService: _Widgets(),
);
void main() {
  testWidgets('display controls and picker align in either theme at 360dp', (
    t,
  ) async {
    TestStorageSeeder.empty();
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 900);
    addTearDown(t.view.reset);
    final s = store();
    addTearDown(s.dispose);
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: DisplaySettingsScreen(),
          ),
        ),
      );
      final buddy = find.byKey(const ValueKey('display-pixel-buddy-mode'));
      final range = find.text('桌面小组件范围');
      final rangeRight =
          t.getRect(find.byIcon(Icons.chevron_right_rounded).last).right - 7;
      final help = find.byTooltip('查看说明');
      expect(t.getSize(help), const Size(48, 48));
      expect(
        t.getRect(find.byIcon(Icons.help_outline_rounded)).right - 1.6,
        closeTo(rangeRight, 2),
      );
      final buddyRight =
          t
              .getRect(
                find.descendant(
                  of: buddy,
                  matching: find.byIcon(Icons.chevron_right_rounded),
                ),
              )
              .right -
          7;
      for (final title in ['紧凑密度', '显示倒计时']) {
        final tile = find.widgetWithText(SwitchListTile, title);
        final toggle = find.descendant(of: tile, matching: find.byType(Switch));
        final subtitle = t.widget<SwitchListTile>(tile).subtitle! as Text;
        expect(
          t.getRect(find.text(subtitle.data!)).right,
          lessThan(t.getRect(toggle).left),
        );
        final row = t.getRect(tile);
        expect(row.height, greaterThanOrEqualTo(48));
        final initialValue = t.widget<Switch>(toggle).value;
        expect(paintedSwitchTrackRight(t, toggle), closeTo(buddyRight, 2));
        await t.tapAt(Offset(row.right - 2, row.center.dy));
        await t.pumpAndSettle();
        expect(t.widget<Switch>(toggle).value, !initialValue);
        expect(paintedSwitchTrackRight(t, toggle), closeTo(buddyRight, 2));
        await t.tap(find.text(title));
        await t.pumpAndSettle();
        expect(t.widget<Switch>(toggle).value, initialValue);
      }
      for (final entry in [buddy, range]) {
        await t.tap(entry);
        await t.pumpAndSettle();
        final close = find.byTooltip('关闭');
        expect(t.getSize(close), const Size(48, 48));
        expect(
          t.getRect(find.byIcon(Icons.close_rounded)).right - 4.5,
          closeTo(
            t.getRect(find.byIcon(Icons.check_rounded).last).right - 2.8,
            2,
          ),
        );
        final rect = t.getRect(close);
        await t.tapAt(Offset(rect.left + 4, rect.center.dy));
        await t.pumpAndSettle();
        expect(close, findsNothing);
        expect(t.takeException(), isNull);
      }
    }
  });

  testWidgets('appearance switches align with the display shortcut at 360dp', (
    t,
  ) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 900);
    addTearDown(t.view.reset);
    final s = store();
    addTearDown(s.dispose);
    for (final theme in [StudyAssistantTheme.light, StudyAssistantTheme.dark]) {
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  AppearanceControls(display: s.display, onMore: () {}),
                ],
              ),
            ),
          ),
        ),
      );
      // The 20dp rounded chevron glyph leaves 7dp of blank space on its end.
      final chevronRight =
          t.getRect(find.byIcon(Icons.chevron_right_rounded)).right - 7;
      final toggles = find.byType(Switch);
      expect(toggles, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        expect(
          paintedSwitchTrackRight(t, toggles.at(i)),
          closeTo(chevronRight, 2),
        );
      }
      expect(t.takeException(), isNull);
    }
  });

  test(
    'legacy display preferences follow system and preserve other choices',
    () {
      final legacy = DisplayPreferences.decode(
        '{"compact":true,"countdown":true,"range":"week"}',
      );
      expect(legacy.themeMode, JournalThemeMode.system);
      expect(legacy.soundEnabled, isTrue);
      expect(legacy.hapticsEnabled, isTrue);
      expect(legacy.clawdVisibility, ClawdVisibilityMode.allPrimaryTabs);
      expect(legacy.showPixelBuddy, isTrue);
      expect(legacy.showClawdOnSecondaryTabs, isTrue);

      final restored = DisplayPreferences.decode(
        legacy
            .copyWith(
              themeMode: JournalThemeMode.dark,
              soundEnabled: false,
              hapticsEnabled: false,
              showPixelBuddy: false,
            )
            .encode(),
      );
      expect(restored.themeMode, JournalThemeMode.dark);
      expect(restored.soundEnabled, isFalse);
      expect(restored.hapticsEnabled, isFalse);
      expect(restored.clawdVisibility, ClawdVisibilityMode.off);
      expect(restored.showPixelBuddy, isFalse);
      expect(restored.showClawdOnSecondaryTabs, isFalse);
      expect(restored.compact, isTrue);
      expect(restored.countdown, isTrue);
      expect(restored.widgetRange, WidgetRange.week);

      final homeOnly = DisplayPreferences.decode(
        const DisplayPreferences(
          clawdVisibility: ClawdVisibilityMode.homeOnly,
        ).encode(),
      );
      expect(homeOnly.clawdVisibility, ClawdVisibilityMode.homeOnly);
      expect(homeOnly.showPixelBuddy, isTrue);
      expect(homeOnly.showClawdOnSecondaryTabs, isFalse);

      expect(
        DisplayPreferences.decode('{"themeMode":"future"}').themeMode,
        JournalThemeMode.system,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":"yes"}').clawdVisibility,
        ClawdVisibilityMode.allPrimaryTabs,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":false}').clawdVisibility,
        ClawdVisibilityMode.off,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":true}').clawdVisibility,
        ClawdVisibilityMode.allPrimaryTabs,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":"off"}').clawdVisibility,
        ClawdVisibilityMode.off,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":"homeOnly"}').clawdVisibility,
        ClawdVisibilityMode.homeOnly,
      );
      expect(
        DisplayPreferences.decode('{"pixelBuddy":"unknown"}').clawdVisibility,
        ClawdVisibilityMode.allPrimaryTabs,
      );
    },
  );

  testWidgets(
    'display settings picks 3-mode Clawd visibility without widget snapshot',
    (t) async {
      TestStorageSeeder.empty();
      final s = store();
      addTearDown(s.dispose);
      final widgets = s.reminderController.widgetSnapshotService as _Widgets;
      expect(
        s.display.display.clawdVisibility,
        ClawdVisibilityMode.allPrimaryTabs,
      );
      expect(s.display.display.showPixelBuddy, isTrue);

      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: DisplaySettingsScreen()),
        ),
      );
      final tile = find.byKey(const ValueKey('display-pixel-buddy-mode'));
      expect(tile, findsOneWidget);
      expect(find.text('像素伙伴 Clawd'), findsOneWidget);
      expect(find.text('全部主页面'), findsOneWidget);

      await t.ensureVisible(tile);
      await t.tap(tile);
      await t.pumpAndSettle();
      await t.tap(find.text('仅首页'));
      await t.pumpAndSettle();
      expect(s.display.display.clawdVisibility, ClawdVisibilityMode.homeOnly);
      expect(s.display.display.showPixelBuddy, isTrue);
      expect(s.display.display.showClawdOnSecondaryTabs, isFalse);
      expect(widgets.saves, 0);

      await t.tap(tile);
      await t.pumpAndSettle();
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      expect(s.display.display.clawdVisibility, ClawdVisibilityMode.off);
      expect(s.display.display.showPixelBuddy, isFalse);
      expect(widgets.saves, 0);

      final prefs = await SharedPreferences.getInstance();
      expect(
        DisplayPreferences.decode(
          prefs.getString('display_preferences_v1'),
        ).clawdVisibility,
        ClawdVisibilityMode.off,
      );

      await t.tap(tile);
      await t.pumpAndSettle();
      await t.tap(find.text('全部主页面'));
      await t.pumpAndSettle();
      expect(
        s.display.display.clawdVisibility,
        ClawdVisibilityMode.allPrimaryTabs,
      );
      expect(s.display.display.showPixelBuddy, isTrue);
      expect(s.display.display.showClawdOnSecondaryTabs, isTrue);
      expect(widgets.saves, 0);
    },
  );

  test('theme updates while journal operations wait', () async {
    TestStorageSeeder.empty();
    final repository = _BlockedJournal();
    final widgets = _Widgets();
    final s = JournalTestHarness.createControllers(
      sessionStore: SecureSessionStore(),
      notificationService: LocalNotificationService(),
      widgetSnapshotService: widgets,
      repository: repository,
    );
    addTearDown(s.dispose);
    final sync = s.refreshAssignments();
    await Future<void>.delayed(Duration.zero);
    expect(s.session.isLoading, isTrue);
    final seen = <JournalThemeMode>[];
    s.display.displayListenable.addListener(
      () => seen.add(s.display.display.themeMode),
    );
    final saved = s.display.saveDisplay(
      s.display.display.copyWith(themeMode: JournalThemeMode.dark),
    );
    try {
      expect(seen, [JournalThemeMode.dark]);
      await saved.timeout(const Duration(seconds: 1));
      expect(widgets.saves, 0);
    } finally {
      repository.read.complete([]);
      await sync;
      await saved;
    }
  });

  testWidgets('interaction sound and haptics can be enabled independently', (
    t,
  ) async {
    InteractionFeedback.debugReset();
    addTearDown(InteractionFeedback.debugReset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final messenger = t.binding.defaultBinaryMessenger;
      const sound = MethodChannel('study_assistant/interaction_sound');
      final feedback = <Map<dynamic, dynamic>>[];
      messenger.setMockMethodCallHandler(sound, (call) async {
        expect(call.method, 'feedback');
        feedback.add(call.arguments as Map);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(sound, null));

      InteractionFeedback.trigger(
        const DisplayPreferences(hapticsEnabled: false),
        kind: InteractionSoundKind.pin,
      );
      InteractionFeedback.trigger(
        const DisplayPreferences(soundEnabled: false),
        kind: InteractionSoundKind.complete,
      );
      InteractionFeedback.trigger(
        const DisplayPreferences(soundEnabled: false, hapticsEnabled: false),
      );
      await t.pump();
      expect(feedback, [
        {'kind': 'pin', 'sound': true, 'haptics': false},
        {'kind': 'complete', 'sound': false, 'haptics': true},
      ]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'tap feedback debounces within 90ms unless preview or other kind',
    (t) async {
      InteractionFeedback.debugReset();
      addTearDown(InteractionFeedback.debugReset);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final messenger = t.binding.defaultBinaryMessenger;
        const sound = MethodChannel('study_assistant/interaction_sound');
        final calls = <String>[];
        messenger.setMockMethodCallHandler(sound, (call) async {
          calls.add((call.arguments as Map)['kind'] as String);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(sound, null));

        var clock = DateTime(2026, 11, 21, 18, 0, 0);
        InteractionFeedback.now = () => clock;
        const prefs = DisplayPreferences();

        // Same timestamp: two taps emit once.
        InteractionFeedback.trigger(prefs);
        InteractionFeedback.trigger(prefs);
        expect(calls, ['tap']);

        // Tap followed by preview: true emits twice.
        InteractionFeedback.trigger(prefs, preview: true);
        expect(calls, ['tap', 'tap']);

        // Advancing clock by 100ms allows tap again.
        clock = clock.add(const Duration(milliseconds: 100));
        InteractionFeedback.trigger(prefs);
        expect(calls, ['tap', 'tap', 'tap']);

        // Tap followed immediately by pin emits twice.
        InteractionFeedback.trigger(prefs, kind: InteractionSoundKind.pin);
        await t.pump();
        expect(calls, ['tap', 'tap', 'tap', 'pin']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'triggerSyncDoneIfReady guards identical reports, errors, non-success phases, and epoch switches',
    (t) async {
      InteractionFeedback.debugReset();
      addTearDown(InteractionFeedback.debugReset);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final messenger = t.binding.defaultBinaryMessenger;
        const sound = MethodChannel('study_assistant/interaction_sound');
        final calls = <String>[];
        messenger.setMockMethodCallHandler(sound, (call) async {
          calls.add((call.arguments as Map)['kind'] as String);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(sound, null));

        const prefs = DisplayPreferences();
        const base = SyncReport(phase: SyncPhase.idle);
        final ok = SyncReport(
          phase: SyncPhase.success,
          attemptedAt: DateTime(2026, 11, 22, 10, 0),
        );

        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: prefs,
          before: base,
          after: base,
          beforeEpoch: 1,
          afterEpoch: 1,
          operationError: null,
        );
        await t.pump();
        expect(calls, isEmpty, reason: 'unchanged report must not emit');

        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: prefs,
          before: base,
          after: const SyncReport(phase: SyncPhase.partial),
          beforeEpoch: 1,
          afterEpoch: 1,
          operationError: null,
        );
        await t.pump();
        expect(calls, isEmpty, reason: 'partial phase must not emit');

        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: prefs,
          before: base,
          after: ok,
          beforeEpoch: 1,
          afterEpoch: 1,
          operationError: '保存失败',
        );
        await t.pump();
        expect(calls, isEmpty, reason: 'operationError must suppress syncDone');

        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: prefs,
          before: base,
          after: ok,
          beforeEpoch: 1,
          afterEpoch: 2,
          operationError: null,
        );
        await t.pump();
        expect(calls, isEmpty, reason: 'epoch change must suppress syncDone');

        InteractionFeedback.triggerSyncDoneIfReady(
          prefs: prefs,
          before: base,
          after: ok,
          beforeEpoch: 1,
          afterEpoch: 1,
          operationError: null,
        );
        await t.pump();
        expect(calls, ['syncDone']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test('widget ranges use trusted exam timeline rather than work deadline', () {
    final now = DateTime.utc(2026, 11, 16, 2);
    Assignment exam(
      String id,
      DateTime start, {
      String lifecycle = 'scheduled',
      bool trusted = true,
    }) => Assignment(
      id: 'cx:exam:1:2:$id',
      source: AssignmentSource.exam,
      title: id,
      courseName: '课程',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: now,
      exam: ExamInfo(
        examId: id,
        courseId: '1',
        clazzId: '2',
        lifecycle: lifecycle,
        startAt: start,
        startTrusted: trusted,
      ),
    );
    final today = exam('1', now.add(const Duration(hours: 1)));
    final tomorrow = exam('2', now.add(const Duration(days: 1)));
    final ended = exam(
      '3',
      now.add(const Duration(days: 1)),
      lifecycle: 'ended',
    );
    final unknown = exam(
      '4',
      now.add(const Duration(hours: 1)),
      trusted: false,
    );
    final rows = [today, tomorrow, ended, unknown];
    expect(
      const DisplayPreferences(
        widgetRange: WidgetRange.today,
      ).forWidget(rows, now),
      [today],
    );
    expect(
      const DisplayPreferences(
        widgetRange: WidgetRange.week,
      ).forWidget(rows, now),
      [today, tomorrow],
    );
    expect(const DisplayPreferences().forWidget(rows, now), [
      today,
      tomorrow,
      unknown,
    ]);
  });

  group('widget ranges and exams that started before Beijing midnight', () {
    // Start and now share a UTC date, but span two Beijing dates.
    final start = DateTime.utc(2026, 11, 16, 15, 30);
    final now = DateTime.utc(2026, 11, 16, 16, 30);
    final tomorrow = DateTime.utc(2026, 11, 17, 17, 30);

    Assignment exam(
      String id, {
      String lifecycle = 'scheduled',
      DateTime? endAt,
      bool endTrusted = false,
      int? durationMinutes,
    }) => Assignment(
      id: 'cx:exam:1:2:$id',
      source: AssignmentSource.exam,
      title: id,
      courseName: '课程',
      deadlineAt: null,
      requirementsText: '',
      status: 'pending',
      lastSyncedAt: now,
      exam: ExamInfo(
        examId: id,
        courseId: '1',
        clazzId: '2',
        lifecycle: lifecycle,
        startAt: start,
        startTrusted: true,
        endAt: endAt,
        endTrusted: endTrusted,
        durationMinutes: durationMinutes,
      ),
    );

    for (final range in [WidgetRange.today, WidgetRange.week]) {
      test('${range.name} keeps cross-day exams still in progress', () {
        final rows = [
          exam('1', endAt: tomorrow, endTrusted: true),
          exam('2', lifecycle: 'inProgress'),
          exam('3', durationMinutes: 120),
        ];
        final display = DisplayPreferences(widgetRange: range);
        expect(
          display.forWidget(rows, now).map((a) => a.title),
          unorderedEquals(['1', '2', '3']),
        );
      });
    }

    test('ended or cancelled status overrides ongoing exam evidence', () {
      final rows = [
        exam('1', lifecycle: 'ended', endAt: tomorrow, endTrusted: true),
        exam('2', lifecycle: 'cancelled', durationMinutes: 120),
        exam('3', lifecycle: 'inProgress', endAt: now, endTrusted: true),
      ];
      for (final range in WidgetRange.values) {
        final display = DisplayPreferences(widgetRange: range);
        expect(display.forWidget(rows, now), isEmpty, reason: range.name);
      }
    });

    test('an untrusted end or elapsed duration does not extend the range', () {
      final rows = [exam('1', endAt: tomorrow), exam('2', durationMinutes: 30)];
      for (final range in [WidgetRange.today, WidgetRange.week]) {
        final display = DisplayPreferences(widgetRange: range);
        expect(display.forWidget(rows, now), isEmpty, reason: range.name);
      }
    });
  });

  testWidgets(
    'settings save and restore without publishing logged-out records',
    (t) async {
      TestStorageSeeder.empty();
      final s = store();
      addTearDown(s.dispose);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: DisplaySettingsScreen()),
        ),
      );
      await t.ensureVisible(find.text('紧凑密度'));
      await t.tap(find.text('紧凑密度'));
      await t.pumpAndSettle();
      expect(s.display.display.compact, true);
      expect(
        find.byKey(const ValueKey('compact-density-preview')),
        findsOneWidget,
      );
      expect(find.text('紧凑'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(
        DisplayPreferences.decode(
          prefs.getString('display_preferences_v1'),
        ).compact,
        true,
      );
      final widgets = s.reminderController.widgetSnapshotService as _Widgets;
      expect(widgets.saves, 0);
      await s.display.saveDisplay(
        s.display.display.copyWith(widgetRange: WidgetRange.week),
      );
      await s.display.saveDisplay(
        s.display.display.copyWith(soundEnabled: false),
      );
      await s.display.saveDisplay(
        s.display.display.copyWith(hapticsEnabled: false),
      );
      expect(widgets.saves, 1);
      expect(widgets.items, isEmpty);
      expect(widgets.lastSavedAuthenticated, isFalse);
      final restored = DisplayPreferences.decode(
        prefs.getString('display_preferences_v1'),
      );
      expect(restored.widgetRange, WidgetRange.week);
      expect(restored.soundEnabled, isFalse);
      expect(restored.hapticsEnabled, isFalse);
    },
  );
  testWidgets(
    'course filter uses class identity and preserves stored assignments',
    (t) async {
      TestStorageSeeder.autoSyncDisabled();
      final s = JournalTestHarness.createControllers(
        sessionStore: FakeSecureSessionStore(account: 'synthetic-filter'),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: _Widgets(),
      );
      await s.restoreSession();
      addTearDown(s.dispose);
      final now = DateTime.now();
      s.replaceAssignmentsForTest([
        for (var i = 1; i <= 2; i++)
          Assignment(
            id: 'cx:work:1:$i:1',
            title: '作业$i',
            courseName: '同名课程',
            deadlineAt: now.add(const Duration(hours: 2)),
            status: 'pending',
            requirementsText: '',
            lastSyncedAt: now,
          ),
      ]);
      await t.pumpWidget(
        JournalScope(
          data: s,
          child: MaterialApp(home: Scaffold(body: AssignmentListScreen())),
        ),
      );
      await t.tap(find.text('搜索与筛选'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('home-course-filter')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('course-option-1:2')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('应用'));
      await t.pumpAndSettle();
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.text('作业1'), findsNothing);
      expect(find.text('作业2'), findsOneWidget);
      expect(s.home.assignments.length, 2);
      expect(s.home.follows('1:1'), true);
    },
  );
  testWidgets('compact countdown stays readable at 320 width and double text', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final now = DateTime.utc(2026);
    final a = Assignment(
      id: 'cx:work:1:2:1',
      title: '很长的作业名称与课程安排',
      courseName: '课程',
      deadlineAt: now.add(const Duration(hours: 2)),
      status: 'pending',
      requirementsText: '',
      lastSyncedAt: now,
    );
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: AssignmentCard(
                assignment: a,
                now: now,
                compact: true,
                countdown: true,
                onTap: () {},
                onOpenAssignment: () {},
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('剩余2小时'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'compact density cuts single and stacked card height by at least 15%',
    (t) async {
      t.view.physicalSize = const Size(390, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final now = DateTime.utc(2026, 11, 26, 2);

      Assignment item(String id) => Assignment(
        id: 'cx:work:9:2:$id',
        title: '综合实验与分析报告及课程项目复盘总结材料（样例）',
        courseName: '计算方法与实践专题研讨课程',
        requirementsText: '',
        status: 'pending',
        deadlineAt: DateTime.utc(2026, 11, 27, 7, 23),
        deadlineTrusted: true,
        lastSyncedAt: now,
      );

      Future<double> measure({
        required String key,
        required bool compact,
        required int count,
      }) async {
        await t.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  key: ValueKey(key),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < count; i++)
                      AssignmentCard(
                        assignment: item('$key-$i'),
                        now: now,
                        compact: compact,
                        onTap: () {},
                        onOpenAssignment: () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$key/$compact/$count');
        return t.getSize(find.byKey(ValueKey(key))).height;
      }

      final singleNormal = await measure(
        key: 'single-normal',
        compact: false,
        count: 1,
      );
      final singleCompact = await measure(
        key: 'single-compact',
        compact: true,
        count: 1,
      );
      final stackedNormal = await measure(
        key: 'stacked-normal',
        compact: false,
        count: 2,
      );
      final stackedCompact = await measure(
        key: 'stacked-compact',
        compact: true,
        count: 2,
      );

      expect(singleCompact, lessThanOrEqualTo(singleNormal * 0.85));
      expect(stackedCompact, lessThanOrEqualTo(stackedNormal * 0.85));
    },
  );

  testWidgets(
    'compact cards keep 48x48 actions and zero overflow at 320dp double text',
    (t) async {
      t.view.physicalSize = const Size(320, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final now = DateTime.utc(2026, 11, 26, 2);
      final items = [
        Assignment(
          id: 'cx:work:320:2:1',
          title: '三百二十像素双倍字体下的紧凑课业标题一',
          courseName: '计算方法与实践专题研讨课程',
          requirementsText: '',
          status: 'pending',
          deadlineAt: DateTime.utc(2026, 11, 26, 7, 23),
          deadlineTrusted: true,
          lastSyncedAt: now,
        ),
        Assignment(
          id: 'cx:work:320:2:2',
          title: '三百二十像素双倍字体下的紧凑课业标题二',
          courseName: '大学物理B（下）',
          requirementsText: '',
          status: 'pending',
          deadlineAt: DateTime.utc(2026, 11, 26, 8, 23),
          deadlineTrusted: true,
          lastSyncedAt: now,
        ),
      ];

      await t.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                key: const ValueKey('compact-double-text-stack'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < items.length; i++)
                    AssignmentCard(
                      key: ValueKey('compact-double-card-$i'),
                      assignment: items[i],
                      now: now,
                      compact: true,
                      onTap: () {},
                      onOpenAssignment: () {},
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      for (var i = 0; i < items.length; i++) {
        expect(
          t.getSize(find.byKey(ValueKey('compact-double-card-$i'))).width,
          lessThanOrEqualTo(288),
        );
        final action = find.byKey(ValueKey('open-assignment-${items[i].id}'));
        expect(action, findsOneWidget);
        expect(t.getSize(action).width, greaterThanOrEqualTo(48));
        expect(t.getSize(action).height, greaterThanOrEqualTo(48));
      }
    },
  );

  testWidgets(
    'compact manual card keeps 48dp height and touch target at 0.85x text',
    (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final now = DateTime.utc(2026, 11, 26, 2);
      final entry = ManualEntry(
        id: 'm-compact',
        title: '无备注待办',
        kind: ManualEntry.kindTodo,
        at: now.add(const Duration(hours: 2)),
      );

      await t.pumpWidget(
        MaterialApp(
          theme: StudyAssistantTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(0.85)),
            child: child!,
          ),
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: ManualHomeCard(
                entry: entry,
                now: now,
                compact: true,
                onTap: () {},
                onToggleDone: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      expect(
        t.getSize(find.byType(ManualHomeCard)).height,
        greaterThanOrEqualTo(48),
      );
      final complete = find.byKey(ValueKey('complete-manual-${entry.id}'));
      expect(complete, findsOneWidget);
      expect(t.getSize(complete).width, greaterThanOrEqualTo(48));
      expect(t.getSize(complete).height, greaterThanOrEqualTo(48));
    },
  );

  testWidgets('font choice previews each family, saves and persists', (
    t,
  ) async {
    TestStorageSeeder.empty();
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 2400);
    addTearDown(t.view.reset);
    final s = store();
    addTearDown(s.dispose);
    expect(s.display.display.fontChoice, FontChoice.wenkai);

    await t.pumpWidget(
      JournalScope(
        data: s,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: DisplaySettingsScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();

    TextStyle renderedPreview(FontChoice choice) {
      final preview = find.byKey(ValueKey('font-preview-${choice.name}'));
      final richText = t.widget<RichText>(
        find.descendant(of: preview, matching: find.byType(RichText)).first,
      );
      return richText.text.style ?? const TextStyle();
    }

    // Each option previews in its own family regardless of the active choice.
    expect(renderedPreview(FontChoice.wenkai).fontFamily, Journal.titleFamily);
    expect(
      renderedPreview(FontChoice.system).fontFamily,
      isNot(Journal.titleFamily),
    );
    expect(
      renderedPreview(FontChoice.system).fontSize,
      renderedPreview(FontChoice.wenkai).fontSize,
    );

    final systemTile = find.byKey(const ValueKey('display-font-system'));
    expect(t.getSize(systemTile).height, greaterThanOrEqualTo(48));
    expect(
      t.getSize(find.byKey(const ValueKey('display-font-wenkai'))).height,
      greaterThanOrEqualTo(48),
    );
    final handle = t.ensureSemantics();
    SemanticsNode fontTile(FontChoice choice) =>
        t.getSemantics(find.byKey(ValueKey('display-font-${choice.name}')));
    expect(fontTile(FontChoice.wenkai).getSemanticsData().label, '霞鹜文楷');
    expect(fontTile(FontChoice.wenkai).flagsCollection.isButton, isTrue);
    expect(
      fontTile(FontChoice.wenkai).flagsCollection.isSelected,
      Tristate.isTrue,
    );

    await t.ensureVisible(systemTile);
    await t.tap(systemTile);
    await t.pumpAndSettle();
    expect(s.display.display.fontChoice, FontChoice.system);
    expect(fontTile(FontChoice.system).getSemanticsData().label, '系统字体');
    expect(
      fontTile(FontChoice.system).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      fontTile(FontChoice.wenkai).flagsCollection.isSelected,
      Tristate.isFalse,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(
      DisplayPreferences.decode(
        prefs.getString('display_preferences_v1'),
      ).fontChoice,
      FontChoice.system,
    );

    await t.tap(find.byKey(const ValueKey('display-font-wenkai')));
    await t.pumpAndSettle();
    expect(s.display.display.fontChoice, FontChoice.wenkai);
    expect(
      DisplayPreferences.decode(
        prefs.getString('display_preferences_v1'),
      ).fontChoice,
      FontChoice.wenkai,
    );
    handle.dispose();
  });

  test('preferences round trip and recover malformed/unknown settings', () {
    final d = DisplayPreferences.decode(
      const DisplayPreferences(
        compact: true,
        countdown: true,
        widgetRange: WidgetRange.week,
      ).encode(),
    );
    expect(d.compact, true);
    expect(d.countdown, true);
    expect(d.widgetRange, WidgetRange.week);
    expect(DisplayPreferences.decode('bad').compact, false);
    expect(
      DisplayPreferences.decode('{"range":"future"}').widgetRange,
      WidgetRange.all,
    );
  });

  test('font choice round trips and falls back to WenKai', () {
    expect(const DisplayPreferences().fontChoice, FontChoice.wenkai);

    final system = DisplayPreferences.decode(
      const DisplayPreferences(fontChoice: FontChoice.system).encode(),
    );
    expect(system.fontChoice, FontChoice.system);

    final encoded = const DisplayPreferences(
      compact: true,
      fontChoice: FontChoice.system,
    ).encode();
    expect(encoded, contains('"fontChoice":"system"'));
    final restored = DisplayPreferences.decode(encoded);
    expect(restored.fontChoice, FontChoice.system);
    expect(restored.compact, true);

    for (final raw in [
      null,
      '',
      '{}',
      '{"fontChoice":""}',
      '{"fontChoice":"future"}',
      '{"fontChoice":true}',
      'bad',
    ]) {
      expect(
        DisplayPreferences.decode(raw).fontChoice,
        FontChoice.wenkai,
        reason: 'raw: $raw',
      );
    }
  });

  test('widget ranges use Beijing midnight and exclude expired deadlines', () {
    final now = DateTime.utc(2026, 11, 6, 15);
    Assignment a(String id, DateTime? date) => Assignment(
      id: 'cx:work:1:2:$id',
      title: id,
      courseName: '课',
      deadlineAt: date,
      status: 'pending',
      requirementsText: '',
      lastSyncedAt: now,
    );
    final items = [
      a('1', now.subtract(const Duration(minutes: 1))),
      a('2', now.add(const Duration(minutes: 30))),
      a('3', now.add(const Duration(hours: 1))),
      a('4', now.add(const Duration(days: 6))),
      a('5', now.add(const Duration(days: 7))),
      a('6', null),
      a('exact', now),
    ];
    expect(
      const DisplayPreferences(
        widgetRange: WidgetRange.today,
      ).forWidget(items, now).map((a) => a.title),
      ['2'],
    );
    expect(
      const DisplayPreferences(
        widgetRange: WidgetRange.week,
      ).forWidget(items, now).map((a) => a.title),
      ['2', '3', '4'],
    );
    expect(const DisplayPreferences().forWidget(items, now).length, 7);
  });
  test(
    'countdown rounds conservatively and uses Beijing calendar day diff >= 24h',
    () {
      final now = DateTime.utc(2026); // Beijing 2026-01-01 08:00
      expect(
        DisplayPreferences.remaining(now.add(const Duration(seconds: 1)), now),
        '剩余1分钟',
      );
      expect(
        DisplayPreferences.remaining(
          now.add(const Duration(minutes: 45, seconds: 50)),
          now,
        ),
        '剩余45分钟',
      );
      expect(
        DisplayPreferences.remaining(
          now.add(const Duration(hours: 23, minutes: 50)),
          now,
        ),
        '剩余23小时',
      );
      expect(DisplayPreferences.remaining(now, now), '已截止');

      // 34 hours before tomorrow 22:50 Beijing -> must be '明天', never '剩余2天'/'剩2天'.
      final bjNow = DateTime.utc(2026, 11, 27, 4, 50); // Beijing 12:50
      final bjTomorrow2250 = DateTime.utc(
        2026,
        11,
        28,
        14,
        50,
      ); // Beijing 22:50 (+34h)
      expect(DisplayPreferences.remaining(bjTomorrow2250, bjNow), '明天');
      expect(AssignmentCard.compactRemaining(bjTomorrow2250, bjNow), '明天');

      final bjDayAfter2250 = DateTime.utc(2026, 11, 29, 14, 50); // +58h
      expect(DisplayPreferences.remaining(bjDayAfter2250, bjNow), '后天');
      expect(AssignmentCard.compactRemaining(bjDayAfter2250, bjNow), '后天');

      final bjThreeDaysLater = DateTime.utc(2026, 11, 30, 14, 50); // +82h
      expect(DisplayPreferences.remaining(bjThreeDaysLater, bjNow), '剩余3天');
      expect(AssignmentCard.compactRemaining(bjThreeDaysLater, bjNow), '剩3天');

      // Spanning US DST spring-forward (2026-03-08) must still compute exact Beijing days.
      final preDstBj = DateTime.utc(
        2026,
        3,
        7,
        4,
        0,
      ); // Beijing 2026-03-07 12:00
      final postDstBj = DateTime.utc(
        2026,
        3,
        9,
        10,
        0,
      ); // Beijing 2026-03-09 18:00
      expect(DisplayPreferences.beijingDayDiff(postDstBj, preDstBj), 2);
      expect(DisplayPreferences.remaining(postDstBj, preDstBj), '后天');
      expect(AssignmentCard.compactRemaining(postDstBj, preDstBj), '后天');
    },
  );
}
