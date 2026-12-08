import 'dart:async';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/manual_agenda_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/clawd_speech_bubble.dart';
import 'package:study_assistant_mobile/src/features/widgets/clawd_title_stage.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_pixel_buddy.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_sliver_header.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/app/clawd_companion_controller.dart';
import 'package:study_assistant_mobile/src/services/interaction_feedback_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

import '../support/test_assembler.dart';

class _Snapshot extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}

  @override
  Future<void> saveAssignmentsForContext(
    List<Assignment> assignments, {
    bool authenticated = true,
    dynamic range,
  }) async {}
}

class _Session extends SecureSessionStore {
  String? account = 'student-clawd-v1911';

  @override
  Future<String?> readChaoxingAccount() async => account;

  @override
  Future<String?> readChaoxingPassword() async =>
      account == null ? null : 'secret';

  @override
  Future<String?> readChaoxingDisplayName() async => '手记同学';

  @override
  Future<String?> readChaoxingAvatarUrl() async => null;

  @override
  Future<void> clear() async {
    account = null;
  }
}

Assignment _work(
  String id, {
  String course = '软件工程',
  required String title,
  DateTime? due,
  String status = 'pending',
  required DateTime syncedAt,
}) => Assignment(
  id: 'cx:work:1:2:$id',
  courseName: course,
  title: title,
  deadlineAt: due,
  deadlineTrusted: due != null,
  requirementsText: '',
  status: status,
  lastSyncedAt: syncedAt,
);

Future<JournalControllers> _createSeededStore({
  required DateTime now,
  List<Assignment> assignments = const [],
  List<ManualEntry> entries = const [],
  _Session? session,
}) async {
  TestStorageSeeder.autoSyncDisabled();
  TestStorageSeeder.seedSecureStorage();
  final store = JournalTestHarness.createControllers(
    sessionStore: session ?? _Session(),
    notificationService: FakeNotificationService(),
    widgetSnapshotService: _Snapshot(),
    clock: () => now,
  );
  await store.restoreSession();
  if (assignments.isNotEmpty) {
    await (store.accountSessionRepository as LocalAssignmentRepository)
        .mergeAndSave(assignments);
    await store.restoreSession();
  }
  if (entries.isNotEmpty) {
    await store.notebook.saveNotebook(
      (_) => StudyNotebook(entries: entries),
      store.session.accountEpoch,
    );
  }
  store.replaceSyncReportForTest(
    SyncReport(phase: SyncPhase.success, lastDataSuccessAt: now),
  );
  store.publishForTest();
  return store;
}

GoRouter _buildShellRouter(
  JournalScopeData store, {
  required DateTime Function() clock,
  ValueChanged<ClawdPageContextSnapshot>? onClawdBubbleTap,
  bool noTransitionPages = false,
}) {
  Page<void> tabPage(GoRouterState state, Widget child) {
    if (!noTransitionPages) {
      return MaterialPage<void>(key: state.pageKey, child: child);
    }
    return NoTransitionPage<void>(key: state.pageKey, child: child);
  }

  return GoRouter(
    initialLocation: '/assignments',
    routes: [
      ShellRoute(
        builder: (_, __, child) => AppShell(
          scope: store,
          clock: clock,
          onClawdBubbleTap: onClawdBubbleTap,
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/assignments',
            pageBuilder: (_, state) =>
                tabPage(state, AssignmentListScreen(clock: clock)),
          ),
          GoRoute(
            path: '/calendar',
            pageBuilder: (_, state) =>
                tabPage(state, CalendarScreen(clock: clock)),
          ),
          GoRoute(
            path: '/stats',
            pageBuilder: (_, state) =>
                tabPage(state, StatsScreen(clock: clock)),
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (_, state) => tabPage(state, ProfileScreen()),
          ),
          GoRoute(path: '/agenda', builder: (_, __) => ManualAgendaScreen()),
          GoRoute(
            path: '/plan',
            builder: (_, __) => const Scaffold(body: Text('计划页已打开')),
          ),
          GoRoute(
            path: '/assignments/:id',
            builder: (_, state) =>
                Scaffold(body: Text(state.pathParameters['id']!)),
          ),
        ],
      ),
    ],
  );
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));

  test(
    'Clawd actions expire on switch and silence business bubbles for an hour',
    () {
      var now = DateTime(2026, 11, 26, 8);
      final actions = <ClawdBubbleAction>[];
      final controller = ClawdCompanionController(
        clock: () => now,
        onAction: actions.add,
      );
      addTearDown(controller.dispose);
      controller.updateEnvironment(reducedMotion: true);
      controller.registerTap();
      controller.openShortcuts();
      controller.tapShortcut(ClawdBubbleActionKind.quickRefresh);
      expect(actions.single.kind, ClawdBubbleActionKind.quickRefresh);
      expect(controller.activeBubble, isNull);

      controller.registerTap();
      controller.openShortcuts();
      controller.tapShortcut(ClawdBubbleActionKind.quiet);
      expect(controller.isQuiet, isTrue);
      controller.dismissBubble();
      controller.reportBusinessEvent(
        ClawdBusinessEvent.newWork,
        assignmentId: 'old',
      );
      expect(controller.activeBubble, isNull);
      now = now.add(const Duration(hours: 1));
      controller.reportBusinessEvent(
        ClawdBusinessEvent.newWork,
        assignmentId: 'old',
      );
      expect(controller.activeBubble?.action?.assignmentId, 'old');
      controller.resetForAccountChange();
      controller.onBubbleTapped();
      expect(actions, hasLength(1));
      expect(controller.activeBubble, isNull);
    },
  );

  test('Clawd rotates six eligible lines before repeating a recent line', () {
    final controller = ClawdCompanionController();
    addTearDown(controller.dispose);
    controller.updateEnvironment(reducedMotion: true);
    String lineAfterTap() {
      controller.registerTap();
      return controller.activeBubble!.text;
    }

    final lines = List.generate(6, (_) => lineAfterTap());
    expect(lines.toSet(), hasLength(6));
    expect(lineAfterTap(), lines.first);
  });

  testWidgets(
    'Clawd action opens course work and its shortcuts open the plan at 360dp',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime(2026, 11, 26, 12);
      final work = _work(
        'urgent1',
        course: '课程',
        title: '临期作业',
        due: now.add(const Duration(minutes: 40)),
        syncedAt: now,
      );
      final store = await _createSeededStore(now: now, assignments: [work]);
      addTearDown(store.dispose);
      final router = _buildShellRouter(store, clock: () => now);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.dark,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 3350));
      await tester.pump(const Duration(milliseconds: 180));
      final bubble = find.byKey(const ValueKey('clawd-speech-bubble'));
      expect(bubble, findsOneWidget);
      expect(
        tester.widget<ClawdSpeechBubble>(bubble).message.action?.assignmentId,
        work.id,
      );
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(find.text(work.id), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();

      final controller = ClawdCompanionScope.of(
        tester.element(find.byType(AssignmentListScreen)),
      );
      controller.reportBusinessEvent(
        ClawdBusinessEvent.newWork,
        assignmentId: 'deleted',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(AppShell.currentLocationOf(router), '/assignments');
      expect(bubble, findsNothing);

      // At 360dp @ 1.3x with '今日 1 · 3日 1' due summary, slot width cannot fit a
      // 48dp horizontal 3-button row -> P2-01 hides '···' and tapping bubble falls back.
      await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      expect(bubble, findsOneWidget);
      expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(bubble, findsNothing);

      // Allow the 1200ms combo window to reset before the next single-tap shortcut test.
      await tester.pump(const Duration(milliseconds: 1300));

      // When the slot fits 3 horizontal >=48dp shortcut buttons (360dp @ 1.0x with
      // compact all-clear summary), '···' opens horizontal shortcuts and launches /plan.
      store.replaceAssignmentsForTest([
        _work(
          'done1',
          course: '课程',
          title: '已完成作业',
          due: now.add(const Duration(hours: 2)),
          status: 'submitted',
          syncedAt: now,
        ),
      ]);
      store.publishForTest();
      await tester.pumpWidget(
        JournalScope(
          data: store,
          child: MaterialApp.router(
            theme: StudyAssistantTheme.dark,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      await tester.tap(find.byTooltip('像素伙伴快捷操作'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      final plan = find.widgetWithText(TextButton, '今日计划');
      expect(plan, findsOneWidget);
      expect(tester.getSize(plan).height, greaterThanOrEqualTo(48));
      await tester.tap(plan);
      await tester.pumpAndSettle();
      expect(find.text('计划页已打开'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  group('M1 · controller lifecycle, account reset, and bubble extension hook', () {
    test('proactive cooldown (>=15 min), silent guards, and account reset', () {
      var current = DateTime(2026, 11, 26, 8, 15); // local morning window
      final controller = ClawdCompanionController(clock: () => current);
      addTearDown(controller.dispose);

      const snapshot = ClawdPageContextSnapshot(
        tab: ClawdPrimaryTab.home,
        dueToday: 2,
        dueIn3Days: 3,
      );
      controller.updateEnvironment(
        displayPrefs: const DisplayPreferences(),
        appResumed: true,
        tickerEnabled: true,
        reducedMotion: false,
        isSyncing: false,
        hasSyncErrorOrPending: false,
        snapshot: snapshot,
      );

      expect(controller.maybeEmitProactiveBubble(), isTrue);
      expect(controller.activeBubble?.text, '早安，今日有2项待办哦');

      // Dismiss and retry immediately -> greeting bucket cooled down, falls through to dueToday bucket.
      controller.dismissBubble();
      expect(controller.maybeEmitProactiveBubble(), isTrue);
      expect(controller.activeBubble?.text, '今日还剩2项临期课业');

      // Both morning greeting & dueToday buckets are cooled down inside 15m.
      controller.dismissBubble();
      current = current.add(const Duration(minutes: 10));
      expect(controller.maybeEmitProactiveBubble(), isFalse);

      // Advance past 15m -> greeting bucket fires again.
      current = current.add(const Duration(minutes: 6));
      expect(controller.maybeEmitProactiveBubble(), isTrue);

      // Late-night window (23:10) after clearing previous bucket.
      controller.resetForAccountChange();
      current = DateTime(2026, 11, 26, 23, 10);
      controller.updateEnvironment(
        snapshot: const ClawdPageContextSnapshot(
          tab: ClawdPrimaryTab.home,
          dueToday: 0,
          completedToday: 0,
        ),
      );
      expect(controller.maybeEmitProactiveBubble(), isTrue);
      expect(controller.activeBubble?.text, '夜深啦，忙完这一笔早点休息');

      // Silent when syncing, error, reducedMotion, or paused.
      controller.dismissBubble();
      controller.updateEnvironment(isSyncing: true);
      expect(controller.maybeEmitProactiveBubble(), isFalse);
      controller.updateEnvironment(
        isSyncing: false,
        hasSyncErrorOrPending: true,
      );
      expect(controller.maybeEmitProactiveBubble(), isFalse);
      controller.updateEnvironment(
        hasSyncErrorOrPending: false,
        reducedMotion: true,
      );
      expect(controller.maybeEmitProactiveBubble(), isFalse);
      controller.updateEnvironment(reducedMotion: false, appResumed: false);
      expect(controller.maybeEmitProactiveBubble(), isFalse);
    });

    testWidgets(
      'AppShell shares controller across tabs, resets on account change, and forwards sanitized snapshot on bubble hook',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final session = _Session();
        final store = await _createSeededStore(
          now: now,
          session: session,
          assignments: [
            _work(
              'today-1',
              course: '机密课程名称ABC',
              title: '实验报告',
              due: now.add(const Duration(hours: 4)),
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);

        ClawdPageContextSnapshot? hookedSnapshot;
        final router = _buildShellRouter(
          store,
          clock: () => now,
          onClawdBubbleTap: (snap) => hookedSnapshot = snap,
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap home buddy -> bubble appears; tap bubble -> extension hook receives sanitized snapshot.
        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pump();
        expect(hookedSnapshot, isNotNull);
        expect(hookedSnapshot!.routePath, '/assignments');
        expect(hookedSnapshot!.dueToday, 1);

        // Switch to Calendar tab -> shared controller retains tapCount/comboCount.
        await tester.tap(find.text('日历'));
        await tester.pumpAndSettle();
        final calendarCameo = find.byKey(
          const ValueKey('calendar-pixel-buddy'),
        );
        expect(calendarCameo, findsOneWidget);
        final controller = ClawdCompanionScope.of(
          tester.element(calendarCameo),
        );
        expect(controller.tapCount, 1);

        // Second quick tap on Calendar continues combo to 2.
        await tester.tap(calendarCameo);
        await tester.pump();
        expect(controller.tapCount, 2);
        expect(controller.comboCount, 2);
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        // Switch to Stats & Profile -> cameos present; secondary route '/agenda' hides Clawd.
        await tester.tap(find.text('统计'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('stats-pixel-buddy')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('stats-pixel-buddy')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        await tester.tap(find.text('我的'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('profile-pixel-buddy')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('profile-pixel-buddy')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        unawaited(router.push('/agenda'));
        await tester.pumpAndSettle();
        expect(find.byType(JournalPixelBuddy), findsNothing);
        expect(find.byKey(const ValueKey('clawd-speech-bubble')), findsNothing);
        router.pop();
        await tester.pumpAndSettle();

        // Switch to homeOnly -> secondary tab cameos hide, home keeps Clawd.
        await store.display.saveDisplay(
          store.display.display.copyWith(
            clawdVisibility: ClawdVisibilityMode.homeOnly,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('profile-pixel-buddy')), findsNothing);
        await tester.tap(find.text('首页'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-pixel-buddy')), findsOneWidget);

        // Switch to off -> home Clawd also hides.
        await store.display.saveDisplay(
          store.display.display.copyWith(
            clawdVisibility: ClawdVisibilityMode.off,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('home-pixel-buddy')), findsNothing);

        // Account change resets interaction memory & combo.
        session.account = 'student-another';
        await store.restoreSession();
        await tester.pumpAndSettle();
        expect(controller.tapCount, 0);
        expect(controller.comboCount, 0);
        expect(controller.activeBubble, isNull);
      },
    );
  });

  group(
    'M1 regression · NoTransitionPage tab switches keep shared Clawd interactive',
    () {
      testWidgets(
        'departing primary tabs do not poison shared tickerEnabled or snapshots',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          final store = await _createSeededStore(
            now: now,
            assignments: [
              _work(
                'today-1',
                title: '路由切换回归作业',
                due: now.add(const Duration(hours: 4)),
                syncedAt: now,
              ),
            ],
          );
          addTearDown(store.dispose);

          final router = _buildShellRouter(
            store,
            clock: () => now,
            noTransitionPages: true,
          );
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          const bubbleFinder = ValueKey('clawd-speech-bubble');
          await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
          await tester.pump();
          expect(find.byKey(bubbleFinder), findsOneWidget);

          await tester.tap(find.text('日历'));
          await tester.pump();
          final calendarBuddy = find.byKey(
            const ValueKey('calendar-pixel-buddy'),
          );
          expect(calendarBuddy, findsOneWidget);
          final calendarController = ClawdCompanionScope.of(
            tester.element(calendarBuddy),
          );
          expect(calendarController.tickerEnabled, isTrue);
          expect(
            calendarController.latestSnapshot?.tab,
            ClawdPrimaryTab.calendar,
          );

          await tester.tap(calendarBuddy);
          await tester.pump();
          expect(find.byKey(bubbleFinder), findsOneWidget);
          expect(
            calendarController.activeBubble?.tab,
            ClawdPrimaryTab.calendar,
          );
          final calendarTitleRect = tester.getRect(find.text('课业日历'));
          final calendarBuddyRect = tester.getRect(calendarBuddy);
          final calendarBubbleRect = tester.getRect(find.byKey(bubbleFinder));
          // The keyed rect includes the 6dp upward pointer, so compare the pill
          // body top against the title to prove the text itself is not covered.
          final calendarPillTop = calendarBubbleRect.top + 6.0;
          expect(
            calendarPillTop,
            greaterThanOrEqualTo(calendarTitleRect.bottom + 2.0 - 0.1),
          );
          expect(
            calendarPillTop,
            // 26sp tab title sits shorter than the buddy, so allow a slightly
            // larger gap while still anchoring the bubble just under the title.
            lessThanOrEqualTo(calendarTitleRect.bottom + 18.0),
          );
          expect(
            calendarPillTop,
            greaterThanOrEqualTo(calendarBuddyRect.bottom - 0.1),
          );
          expect(
            calendarBubbleRect.top,
            lessThanOrEqualTo(calendarBuddyRect.bottom + 8.0),
          );
          expect(
            (calendarBubbleRect.center.dx - calendarBuddyRect.center.dx).abs(),
            lessThanOrEqualTo(4.0),
          );
          expect(
            find.descendant(
              of: find.byKey(bubbleFinder),
              matching: find.textContaining('今天'),
            ),
            findsOneWidget,
          );

          await tester.tap(find.text('统计'));
          await tester.pump();
          final statsBuddy = find.byKey(const ValueKey('stats-pixel-buddy'));
          expect(statsBuddy, findsOneWidget);
          final statsController = ClawdCompanionScope.of(
            tester.element(statsBuddy),
          );
          expect(statsController.tickerEnabled, isTrue);
          expect(statsController.latestSnapshot?.tab, ClawdPrimaryTab.stats);

          await tester.tap(statsBuddy);
          await tester.pump();
          expect(find.byKey(bubbleFinder), findsOneWidget);
          expect(statsController.activeBubble?.tab, ClawdPrimaryTab.stats);
          final statsTitleBottom = tester.getRect(find.text('课业统计')).bottom;
          final statsBuddyBottom = tester.getRect(statsBuddy).bottom;
          final statsBubbleRect = tester.getRect(find.byKey(bubbleFinder));
          expect(
            statsBubbleRect.top,
            greaterThanOrEqualTo(statsTitleBottom + 2.0 - 0.1),
          );
          expect(
            statsBubbleRect.top,
            lessThanOrEqualTo(statsBuddyBottom + 8.0),
          );

          await tester.tap(find.text('我的'));
          await tester.pump();
          final profileBuddy = find.byKey(
            const ValueKey('profile-pixel-buddy'),
          );
          expect(profileBuddy, findsOneWidget);
          final profileController = ClawdCompanionScope.of(
            tester.element(profileBuddy),
          );
          expect(profileController.tickerEnabled, isTrue);
          expect(
            profileController.latestSnapshot?.tab,
            ClawdPrimaryTab.profile,
          );

          await tester.tap(profileBuddy);
          await tester.pump();
          expect(find.byKey(bubbleFinder), findsOneWidget);
          expect(profileController.activeBubble?.tab, ClawdPrimaryTab.profile);
          final profileTitleBottom = tester.getRect(find.text('我的手记')).bottom;
          final profileBuddyBottom = tester.getRect(profileBuddy).bottom;
          final profileBubbleRect = tester.getRect(find.byKey(bubbleFinder));
          expect(
            profileBubbleRect.top,
            greaterThanOrEqualTo(profileTitleBottom + 2.0 - 0.1),
          );
          expect(
            profileBubbleRect.top,
            lessThanOrEqualTo(profileBuddyBottom + 8.0),
          );

          await tester.tap(find.text('首页'));
          await tester.pump();
          final homeBuddy = find.byKey(const ValueKey('home-pixel-buddy'));
          expect(homeBuddy, findsOneWidget);
          final homeController = ClawdCompanionScope.of(
            tester.element(homeBuddy),
          );
          expect(homeController.tickerEnabled, isTrue);
          expect(homeController.latestSnapshot?.tab, ClawdPrimaryTab.home);

          await tester.tap(homeBuddy);
          await tester.pump();
          expect(find.byKey(bubbleFinder), findsOneWidget);
          expect(homeController.activeBubble?.tab, ClawdPrimaryTab.home);
          final homeBubbleRect = tester.getRect(find.byKey(bubbleFinder));
          final homeBuddyRect = tester.getRect(homeBuddy);
          final dueSummaryRect = tester.getRect(
            find.byKey(const ValueKey('home-due-summary')),
          );
          final filterPillRect = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('home-filter-pill-label')),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(
            homeBubbleRect.top,
            greaterThanOrEqualTo(homeBuddyRect.bottom + 3.0 - 0.5),
          );
          expect(homeBubbleRect.overlaps(dueSummaryRect), isFalse);
          expect(homeBubbleRect.overlaps(filterPillRect), isFalse);
        },
      );

      testWidgets(
        'secondary routes pause proactive bubbles and resume scheduling on pop',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          final store = await _createSeededStore(
            now: now,
            assignments: [
              _work(
                'today-1',
                title: '主动冒泡暂停回归作业',
                due: now.add(const Duration(hours: 4)),
                syncedAt: now,
              ),
            ],
          );
          addTearDown(store.dispose);

          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
              ),
            ),
          );
          await tester.pump();

          final homeBuddy = find.byKey(const ValueKey('home-pixel-buddy'));
          expect(homeBuddy, findsOneWidget);
          final controller = ClawdCompanionScope.of(tester.element(homeBuddy));
          final bubbleIds = <int>{};
          ClawdSpeechMessage? lastBubble;
          void recordBubble() {
            final bubble = controller.activeBubble;
            if (bubble != null && bubble.id != lastBubble?.id) {
              lastBubble = bubble;
              bubbleIds.add(bubble.id);
            }
          }

          controller.addListener(recordBubble);
          addTearDown(() => controller.removeListener(recordBubble));

          // Push a secondary route inside the initial 3.2s proactive window.
          unawaited(router.push('/agenda'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 4));
          expect(controller.activeBubble, isNull);
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsNothing,
          );
          expect(bubbleIds, isEmpty);

          // Popping back to home resumes the schedule without a consumed cooldown.
          router.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 3300));
          expect(bubbleIds.length, 1);
          expect(controller.activeBubble, isNotNull);
          expect(controller.activeBubble?.tab, ClawdPrimaryTab.home);
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          await tester.pump(const Duration(milliseconds: 2600));
        },
      );
    },
  );

  group('M2 & M3 · equal-height stage, Shimeji gestures, bubble & zero blue stars', () {
    testWidgets(
      'equal-height 38dp at >=350dp, zero blue stars, pure status row, tap-to-dismiss & scroll isolation',
      (tester) async {
        tester.view.physicalSize = const Size(824, 1830);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            _work(
              'today-1',
              title: '高数习题',
              due: now.add(const Duration(hours: 3)),
              syncedAt: now,
            ),
            for (var i = 0; i < 14; i++)
              _work(
                'future-$i',
                title: '长列表课业 $i',
                due: now.add(Duration(days: 2 + i)),
                syncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);

        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Unified 34dp buddy and zero Icons.auto_awesome_rounded anywhere on home.
        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        expect(tester.widget<JournalPixelBuddy>(buddyFinder).size, 34.0);
        expect(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == Icons.auto_awesome_rounded,
          ),
          findsNothing,
        );

        // 2. Pure status row stays '刚刚更新' while ClawdSpeechBubble displays text and tap dismisses it.
        expect(find.text('刚刚更新'), findsOneWidget);
        await tester.tap(buddyFinder);
        await tester.pump();
        expect(find.text('刚刚更新'), findsOneWidget);
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        expect(bubbleFinder, findsOneWidget);
        final tuckedRect = tester.getRect(bubbleFinder);
        final dueSummaryRect = tester.getRect(
          find.byKey(const ValueKey('home-due-summary')),
        );
        final filterPillRect = tester.getRect(
          find
              .ancestor(
                of: find.byKey(const ValueKey('home-filter-pill-label')),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(tuckedRect.left, greaterThanOrEqualTo(16.0 - 0.1));
        expect(tuckedRect.right, lessThanOrEqualTo(dueSummaryRect.left - 5.5));
        expect(tuckedRect.overlaps(dueSummaryRect), isFalse);
        expect(tuckedRect.overlaps(filterPillRect), isFalse);
        await tester.tap(bubbleFinder);
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsNothing);

        // 3. 3+ combo triggers tsundere bubble & long-press triggers pet bubble.
        await tester.tap(buddyFinder);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(buddyFinder);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(buddyFinder);
        await tester.pump();
        expect(bubbleFinder, findsOneWidget);
        final tsundereWidget = tester.widget<ClawdSpeechBubble>(bubbleFinder);
        expect(tsundereWidget.message.isTsundere, isTrue);

        await tester.longPress(buddyFinder);
        await tester.pump();
        expect(
          find.descendant(
            of: bubbleFinder,
            matching: find.textContaining('呼噜'),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 2600));
        await tester.pumpAndSettle();

        // 4. Dragging Clawd grabs & springs back cleanly within safe boundary left of action buttons.
        final startCenter = tester.getCenter(buddyFinder);
        final drag = await tester.startGesture(startCenter);
        await drag.moveBy(const Offset(180, -8));
        await tester.pump();
        expect(
          tester.getRect(buddyFinder).right,
          lessThanOrEqualTo(
            tester
                .getRect(find.byKey(const ValueKey('home-agenda-entry')))
                .left,
          ),
        );
        expect(find.text('呜哇！快放我下来，够不着字啦！'), findsOneWidget);
        await drag.up();
        await tester.pumpAndSettle();
        expect(find.text('噗咚，安全着陆！'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 5. Scroll isolation: dragging vertically from '课业手记' text scrolls ListView cleanly.
        final titleTextCenter = tester.getCenter(find.text('课业手记'));
        await tester.dragFrom(titleTextCenter, const Offset(0, -240));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('home-sliver-pixel-buddy')),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == Icons.auto_awesome_rounded,
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'autonomous Shimeji choreography settles cleanly and degrades under disableAnimations / recoveryScope / 320dp@2x',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            _work(
              'today-1',
              title: '舞台巡逻测试',
              due: now.add(const Duration(hours: 4)),
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);

        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.dark,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Advance past autonomous Shimeji choreography timer (2600-4500ms) -> settles with zero timeout.
        await tester.pump(const Duration(milliseconds: 3000));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Recovery scope degrades ClawdTitleStage to stationary mode.
        router.go('/assignments?scope=noDeadline');
        await tester.pumpAndSettle();
        final recoveryStage = tester.widget<ClawdTitleStage>(
          find.byType(ClawdTitleStage),
        );
        expect(recoveryStage.allowStageMotion, isFalse);

        // 320dp @ 2x textScale degrades cleanly with zero overflow.
        tester.view.physicalSize = const Size(320, 720);
        router.go('/assignments');
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.dark,
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final degradedStage = tester.widget<ClawdTitleStage>(
          find.byType(ClawdTitleStage),
        );
        expect(degradedStage.allowStageMotion, isFalse);
        expect(degradedStage.buddySize, 24.0);
      },
    );
  });

  group('M4 · InteractionFeedback 8-bit Clawd channel & syncTick throttle', () {
    testWidgets(
      'clawdJump/clawdCombo2/clawdCombo3 are never swallowed by tap throttle and clawdSyncTick enforces >=320ms without haptics',
      (tester) async {
        InteractionFeedback.debugReset();
        addTearDown(InteractionFeedback.debugReset);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;

        try {
          var current = DateTime(2026, 11, 26, 10, 0, 0);
          InteractionFeedback.now = () => current;

          final calls = <Map<String, dynamic>>[];
          const channel = MethodChannel('study_assistant/interaction_sound');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (call) async {
              calls.add(Map<String, dynamic>.from(call.arguments as Map));
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );

          const prefs = DisplayPreferences(
            soundEnabled: true,
            hapticsEnabled: true,
          );

          // Rapid combo taps within 30ms (< 90ms tap throttle) must all fire.
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdJump,
          );
          current = current.add(const Duration(milliseconds: 30));
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdCombo2,
          );
          current = current.add(const Duration(milliseconds: 30));
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdCombo3,
          );
          await tester.pump();

          expect(calls.map((c) => c['kind']).toList(), [
            'clawdJump',
            'clawdCombo2',
            'clawdCombo3',
          ]);
          expect(
            calls.every((c) => c['sound'] == true && c['haptics'] == true),
            isTrue,
          );

          // clawdSyncTick enforces >= 320ms throttle and ALWAYS passes haptics: false.
          calls.clear();
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdSyncTick,
          );
          current = current.add(const Duration(milliseconds: 180));
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdSyncTick,
          );
          current = current.add(
            const Duration(milliseconds: 150),
          ); // 330ms total
          InteractionFeedback.trigger(
            prefs,
            kind: InteractionSoundKind.clawdSyncTick,
          );
          await tester.pump();

          expect(calls.length, 2);
          expect(
            calls.every(
              (c) =>
                  c['kind'] == 'clawdSyncTick' &&
                  c['sound'] == true &&
                  c['haptics'] == false,
            ),
            isTrue,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  group(
    'Gate 1 regressions · bubble bounds, shared pulse, standalone calendar, reduced motion, unified warning',
    () {
      testWidgets(
        'ClawdSpeechBubble pointer stays inside actual pill width on Stats, Profile, short home landing bubble, and 330dp sliver',
        (tester) async {
          // 1) Unit geometry check on short text with right-anchored & oversized left offsets.
          final now = DateTime.utc(2026, 11, 26, 2, 0);
          await tester.pumpWidget(
            MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(
                body: Center(
                  child: ClawdSpeechBubble(
                    key: const ValueKey('short-right-bubble'),
                    message: ClawdSpeechMessage(
                      id: 1,
                      text: '嗨！',
                      tab: ClawdPrimaryTab.stats,
                      createdAt: now,
                    ),
                    maxWidth: 220.0,
                    pointerOffsetFromRight: 20.0,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final shortRect = tester.getRect(
            find.byKey(const ValueKey('short-right-bubble')),
          );
          expect(shortRect.width, lessThan(100.0));
          final shortPainter = tester
              .widget<CustomPaint>(
                find.descendant(
                  of: find.byKey(const ValueKey('short-right-bubble')),
                  matching: find.byType(CustomPaint),
                ),
              )
              .painter!;
          final clampedRightCenter = ClawdSpeechBubble.clampPointerCenterX(
            actualWidth: shortRect.width,
            pointerOffsetFromRight: 20.0,
          );
          expect(clampedRightCenter, greaterThanOrEqualTo(14.0));
          expect(clampedRightCenter, lessThanOrEqualTo(shortRect.width - 14.0));
          expect(shortPainter.shouldRepaint(shortPainter), isFalse);

          // 2) Stats & Profile pages keep short bubble + pointer strictly inside screen and bubble outline.
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final store = await _createSeededStore(now: now);
          addTearDown(store.dispose);
          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('统计'));
          await tester.pumpAndSettle();
          final statsTitleRect = tester.getRect(find.text('课业统计'));
          final statsBuddyFinder = find.byKey(
            const ValueKey('stats-pixel-buddy'),
          );
          final statsBuddyRect = tester.getRect(statsBuddyFinder);
          expect(
            statsBuddyRect.left,
            greaterThanOrEqualTo(statsTitleRect.right),
          );
          expect(
            statsBuddyRect.left - statsTitleRect.right,
            lessThanOrEqualTo(16.0),
          );
          await tester.tap(statsBuddyFinder);
          await tester.pumpAndSettle();
          final statsBubbleFinder = find.byKey(
            const ValueKey('clawd-speech-bubble'),
          );
          final statsBubbleRect = tester.getRect(statsBubbleFinder);
          expect(statsBubbleRect.left, greaterThanOrEqualTo(0.0));
          expect(statsBubbleRect.right, lessThanOrEqualTo(360.0));
          expect(
            statsBubbleRect.top,
            greaterThanOrEqualTo(statsBuddyRect.bottom + 2.0),
          );
          final statsBubbleWidget = tester.widget<ClawdSpeechBubble>(
            statsBubbleFinder,
          );
          final statsPtrOffset = statsBubbleWidget.pointerAnchor?.offset;
          expect(statsPtrOffset, isNotNull);
          expect(
            statsBubbleRect.left + statsPtrOffset!,
            closeTo(statsBuddyRect.center.dx, 1.5),
          );
          final statsPtrX =
              statsBubbleRect.left +
              ClawdSpeechBubble.clampPointerCenterX(
                actualWidth: statsBubbleRect.width,
                dynamicOffset: statsPtrOffset,
              );
          expect(statsPtrX, greaterThanOrEqualTo(statsBubbleRect.left + 14.0));
          expect(statsPtrX, lessThanOrEqualTo(statsBubbleRect.right - 14.0));

          await tester.tap(find.text('我的'));
          await tester.pumpAndSettle();
          final profileTitleRect = tester.getRect(find.text('我的手记'));
          final profileBuddyFinder = find.byKey(
            const ValueKey('profile-pixel-buddy'),
          );
          final profileBuddyRect = tester.getRect(profileBuddyFinder);
          expect(
            profileBuddyRect.left,
            greaterThanOrEqualTo(profileTitleRect.right),
          );
          expect(
            profileBuddyRect.left - profileTitleRect.right,
            lessThanOrEqualTo(16.0),
          );
          await tester.tap(profileBuddyFinder);
          await tester.pumpAndSettle();
          final profileBubbleFinder = find.byKey(
            const ValueKey('clawd-speech-bubble'),
          );
          final profileBubbleRect = tester.getRect(profileBubbleFinder);
          expect(profileBubbleRect.left, greaterThanOrEqualTo(0.0));
          expect(profileBubbleRect.right, lessThanOrEqualTo(360.0));
          expect(
            profileBubbleRect.top,
            greaterThanOrEqualTo(profileBuddyRect.bottom + 2.0),
          );
          final profileBubbleWidget = tester.widget<ClawdSpeechBubble>(
            profileBubbleFinder,
          );
          final profilePtrOffset = profileBubbleWidget.pointerAnchor?.offset;
          expect(profilePtrOffset, isNotNull);
          expect(
            profileBubbleRect.left + profilePtrOffset!,
            closeTo(profileBuddyRect.center.dx, 1.5),
          );
          final profilePtrX =
              profileBubbleRect.left +
              ClawdSpeechBubble.clampPointerCenterX(
                actualWidth: profileBubbleRect.width,
                dynamicOffset: profilePtrOffset,
              );
          expect(
            profilePtrX,
            greaterThanOrEqualTo(profileBubbleRect.left + 14.0),
          );
          expect(
            profilePtrX,
            lessThanOrEqualTo(profileBubbleRect.right - 14.0),
          );

          // 3) Home right-side landing short bubble ('噗咚，安全着陆！') stays inside stage & avoids 4 action buttons.
          final seededListStore = await _createSeededStore(
            now: now,
            assignments: [
              for (var i = 0; i < 14; i++)
                _work(
                  'narrow-$i',
                  title: '窄屏列表作业 $i',
                  due: now.add(Duration(days: 1 + i)),
                  syncedAt: now,
                ),
            ],
          );
          addTearDown(seededListStore.dispose);
          final narrowRouter = _buildShellRouter(
            seededListStore,
            clock: () => now,
          );
          addTearDown(narrowRouter.dispose);

          tester.view.physicalSize = const Size(412, 915);
          await tester.pumpWidget(
            JournalScope(
              data: seededListStore,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: narrowRouter,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final homeBuddyFinder = find.byKey(
            const ValueKey('home-pixel-buddy'),
          );
          final drag = await tester.startGesture(
            tester.getCenter(homeBuddyFinder),
          );
          await drag.moveBy(const Offset(180, -4));
          await tester.pump();
          await drag.up();
          await tester.pumpAndSettle();
          expect(find.text('噗咚，安全着陆！'), findsOneWidget);
          final landingBubble = tester.getRect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
          );
          final landingSummary = tester.getRect(
            find.byKey(const ValueKey('home-due-summary')),
          );
          final landingFilter = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('home-filter-pill-label')),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(landingBubble.left, greaterThanOrEqualTo(16.0 - 0.1));
          expect(
            landingBubble.right,
            lessThanOrEqualTo(landingSummary.left - 5.5),
          );
          expect(landingBubble.overlaps(landingSummary), isFalse);
          expect(landingBubble.overlaps(landingFilter), isFalse);
          await tester.pump(const Duration(milliseconds: 2000));
          await tester.pumpAndSettle();

          // 4) 330dp narrow screen sliver bubble lives inside JournalSliverHeader below the 52dp title bar.
          tester.view.physicalSize = const Size(330, 720);
          await tester.pumpWidget(
            JournalScope(
              data: seededListStore,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: narrowRouter,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -320),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('home-sliver-pixel-buddy')),
          );
          await tester.pump();
          final sliverBubbleFinder = find.descendant(
            of: find.byType(JournalSliverHeader),
            matching: find.byKey(const ValueKey('clawd-speech-bubble')),
          );
          expect(sliverBubbleFinder, findsOneWidget);
          final sliverBubbleRect = tester.getRect(sliverBubbleFinder);
          expect(sliverBubbleRect.left, greaterThanOrEqualTo(16.0 - 0.1));
          expect(sliverBubbleRect.right, lessThanOrEqualTo(330.0 - 16.0 + 0.1));
          expect(sliverBubbleRect.top, greaterThanOrEqualTo(50.0));
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(milliseconds: 2600));
          await tester.pumpAndSettle();
        },
      );

      testWidgets(
        'cross-tab taps share single 1200ms combo and 4th rapid tap increments transientPulse to replay tsunderePuff',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          final store = await _createSeededStore(now: now);
          addTearDown(store.dispose);
          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
          await tester.pump();
          await tester.tap(find.text('日历'));
          await tester.pumpAndSettle();

          final calendarBuddy = find.byKey(
            const ValueKey('calendar-pixel-buddy'),
          );
          final controller = ClawdCompanionScope.of(
            tester.element(calendarBuddy),
          );
          expect(controller.comboCount, 1);

          await tester.tap(calendarBuddy);
          await tester.pump(const Duration(milliseconds: 80));
          expect(controller.comboCount, 2);

          await tester.tap(calendarBuddy);
          await tester.pump(const Duration(milliseconds: 80));
          expect(controller.comboCount, 3);
          expect(controller.transientPose, ClawdTransientPose.tsundere);
          final pulseAt3 = controller.transientPulse;

          await tester.tap(calendarBuddy);
          await tester.pump();
          expect(controller.comboCount, 4);
          expect(controller.transientPose, ClawdTransientPose.tsundere);
          expect(controller.transientPulse, pulseAt3 + 1);
          final buddyWidget = tester.widget<JournalPixelBuddy>(
            find.descendant(
              of: calendarBuddy,
              matching: find.byType(JournalPixelBuddy),
            ),
          );
          expect(buddyWidget.poseOverride, JournalPixelBuddyPose.tsunderePuff);
          expect(buddyWidget.posePulse, controller.transientPulse);

          await tester.pump(const Duration(milliseconds: 2600));
          await tester.pumpAndSettle();
        },
      );

      testWidgets(
        'standalone CalendarScreen resets local controller on account switch and logout',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          final session = _Session();
          final store = await _createSeededStore(now: now, session: session);
          addTearDown(store.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp(
                theme: StudyAssistantTheme.light,
                home: Scaffold(body: CalendarScreen(clock: () => now)),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final cameo = find.byKey(const ValueKey('calendar-pixel-buddy'));
          await tester.tap(cameo);
          await tester.pump();
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsOneWidget,
          );

          session.account = 'student-calendar-switched';
          await store.restoreSession();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsNothing,
          );

          // Re-tap then logout -> clears local bubble & state.
          await tester.tap(cameo);
          await tester.pump();
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsOneWidget,
          );
          await store.session.logout();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('clawd-speech-bubble')),
            findsNothing,
          );
        },
      );

      testWidgets(
        'disableAnimations skips long-press petting transient pose on stage and controller',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          final store = await _createSeededStore(now: now);
          addTearDown(store.dispose);
          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: true),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final homeBuddy = find.byKey(const ValueKey('home-pixel-buddy'));
          final controller = ClawdCompanionScope.of(tester.element(homeBuddy));
          await tester.longPress(homeBuddy);
          await tester.pumpAndSettle();
          expect(controller.transientPose, ClawdTransientPose.none);
          expect(controller.petCount, 0);

          controller.startPet(
            snapshot: const ClawdPageContextSnapshot(tab: ClawdPrimaryTab.home),
          );
          expect(controller.transientPose, ClawdTransientPose.none);
          expect(controller.petCount, 0);
        },
      );

      testWidgets(
        'AppShell and all 4 primary tabs agree on hasSyncErrorOrPending under non-quiet warning without overwriting',
        (tester) async {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final now = DateTime.utc(2026, 11, 26, 2, 0);
          TestStorageSeeder.autoSyncDisabled();
          TestStorageSeeder.seedSecureStorage();
          final store = _WarningStore(clock: () => now);
          await store.restoreSession();
          store.replaceSyncReportForTest(
            SyncReport(phase: SyncPhase.success, lastDataSuccessAt: now),
          );
          addTearDown(store.dispose);

          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: StudyAssistantTheme.light,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final controller = ClawdCompanionScope.of(
            tester.element(find.byKey(const ValueKey('home-pixel-buddy'))),
          );
          expect(controller.hasSyncErrorOrPending, isTrue);

          for (final tab in ['日历', '统计', '我的', '首页']) {
            await tester.tap(find.text(tab));
            await tester.pumpAndSettle();
            expect(
              controller.hasSyncErrorOrPending,
              isTrue,
              reason: 'tab=$tab overwrote hasSyncErrorOrPending',
            );
          }
        },
      );
    },
  );

  group('v1.92.0 Stage A · overlap fixes, degradation cleanup & polish', () {
    testWidgets(
      'home non-sliver bubble avoids home-sync-status and right actions in light/dark themes and 320dp@2x',
      (tester) async {
        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            for (var i = 0; i < 6; i++)
              _work(
                'due-$i',
                title: '课业 $i',
                due: now.add(Duration(hours: 2 + i)),
                syncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);

        for (final theme in [
          StudyAssistantTheme.light,
          StudyAssistantTheme.dark,
        ]) {
          tester.view.physicalSize = const Size(412, 915);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final router = _buildShellRouter(store, clock: () => now);
          addTearDown(router.dispose);

          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(theme: theme, routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
          final dueSummaryFinder = find.byKey(
            const ValueKey('home-due-summary'),
          );
          final bubbleFinder = find.byKey(
            const ValueKey('clawd-speech-bubble'),
          );
          final agendaFinder = find.byKey(const ValueKey('home-agenda-entry'));

          // Single-line tucked bubble stays clear of due summary and filter row.
          await tester.tap(buddyFinder);
          await tester.pumpAndSettle();
          expect(bubbleFinder, findsOneWidget);
          var bubbleRect = tester.getRect(bubbleFinder);
          var buddyRect = tester.getRect(buddyFinder);
          var summaryRect = tester.getRect(dueSummaryFinder);
          var filterRect = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('home-filter-pill-label')),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(bubbleRect.top, greaterThanOrEqualTo(buddyRect.bottom + 2.5));
          expect(bubbleRect.overlaps(summaryRect), isFalse);
          expect(bubbleRect.overlaps(filterRect), isFalse);
          expect(bubbleRect.right, lessThanOrEqualTo(summaryRect.left - 5.5));

          // 3+ rapid combo triggers long 2-line tsundere bubble -> still zero overlap.
          await tester.tap(buddyFinder);
          await tester.pump(const Duration(milliseconds: 60));
          await tester.tap(buddyFinder);
          await tester.pumpAndSettle();
          expect(
            tester.widget<ClawdSpeechBubble>(bubbleFinder).message.isTsundere,
            isTrue,
          );
          bubbleRect = tester.getRect(bubbleFinder);
          summaryRect = tester.getRect(dueSummaryFinder);
          filterRect = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('home-filter-pill-label')),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(bubbleRect.overlaps(summaryRect), isFalse);
          expect(bubbleRect.overlaps(filterRect), isFalse);
          expect(bubbleRect.right, lessThanOrEqualTo(summaryRect.left - 5.5));

          await tester.pump(const Duration(milliseconds: 2600));
          await tester.pumpAndSettle();

          // 320dp @ 2x large text -> sideways slot cannot fit 2 lines so P2-4 falls
          // back to the full-width tucked status-row slot below wrapped actions with
          // zero overflow and zero overlap with wrapped actions / due summary / filter row.
          tester.view.physicalSize = const Size(320, 720);
          await tester.pumpWidget(
            JournalScope(
              data: store,
              child: MaterialApp.router(
                theme: theme,
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(2.0)),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.tap(buddyFinder);
          await tester.pumpAndSettle();
          expect(bubbleFinder, findsOneWidget);
          expect(
            tester.widget<ClawdSpeechBubble>(bubbleFinder).pointerDirection,
            ClawdBubblePointerDirection.up,
          );
          bubbleRect = tester.getRect(bubbleFinder);
          final wrappedAgendaRect = tester.getRect(agendaFinder);
          summaryRect = tester.getRect(dueSummaryFinder);
          filterRect = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('home-filter-pill-label')),
                  matching: find.byType(InkWell),
                )
                .first,
          );
          expect(
            bubbleRect.top,
            greaterThanOrEqualTo(wrappedAgendaRect.bottom - 0.5),
          );
          expect(bubbleRect.left, greaterThanOrEqualTo(15.5));
          expect(bubbleRect.right, lessThanOrEqualTo(320.0 - 16.0 + 0.5));
          expect(bubbleRect.overlaps(wrappedAgendaRect), isFalse);
          expect(bubbleRect.overlaps(summaryRect), isFalse);
          expect(bubbleRect.overlaps(filterRect), isFalse);
          expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.pump(const Duration(milliseconds: 2600));
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'all 6 ClawdTitleStage choreo cycles and drag-release stay strictly right of title text',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(now: now);
        addTearDown(store.dispose);
        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final titleFinder = find.text('课业手记');
        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final agendaFinder = find.byKey(const ValueKey('home-agenda-entry'));

        final stageFinder = find.byType(ClawdTitleStage);

        void expectSafeBounds(String phase) {
          final stageRect = tester.getRect(stageFinder);
          final titleRect = tester.getRect(titleFinder);
          final buddyRect = tester.getRect(buddyFinder);
          final agendaRect = tester.getRect(agendaFinder);
          expect(
            buddyRect.top,
            greaterThanOrEqualTo(stageRect.top - 0.01),
            reason:
                '$phase: buddy top escaped stage top ($buddyRect vs $stageRect)',
          );
          expect(
            buddyRect.overlaps(titleRect),
            isFalse,
            reason:
                '$phase: buddyRect=$buddyRect overlaps titleRect=$titleRect',
          );
          if (buddyRect.left < titleRect.right - 0.01) {
            expect(
              buddyRect.bottom,
              lessThanOrEqualTo(titleRect.top + 0.5),
              reason:
                  '$phase: roof buddy bottom ($buddyRect) must stay above title ($titleRect)',
            );
          }
          expect(
            buddyRect.right,
            lessThanOrEqualTo(agendaRect.left + 0.01),
            reason: '$phase: buddy crossed right actions boundary',
          );
        }

        expectSafeBounds('initial-rest');

        for (var cycle = 0; cycle < 6; cycle++) {
          final delayMs = 2400 + (cycle * 439) % 1801;
          await tester.pump(Duration(milliseconds: delayMs - 250));
          for (var frame = 0; frame < 16; frame++) {
            await tester.pump(const Duration(milliseconds: 80));
            expectSafeBounds('cycle-$cycle-frame-$frame');
          }
          await tester.pumpAndSettle();
          expectSafeBounds('cycle-$cycle-settled');
        }

        // Tap buddy even when perched on the roof -> triggers speech bubble & combo.
        await tester.tap(buddyFinder);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 2600));
        await tester.pumpAndSettle();

        // Drag buddy onto the title text on the left, release -> snaps cleanly without overlapping title.
        final titleCenter = tester.getCenter(titleFinder);
        final drag = await tester.startGesture(tester.getCenter(buddyFinder));
        await drag.moveTo(titleCenter);
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
        expectSafeBounds('drag-drop-settled');

        await tester.pump(const Duration(milliseconds: 2000));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'allowStageMotion degradation clears controller.transientPose without build-phase error',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(now: now);
        addTearDown(store.dispose);
        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final controller = ClawdCompanionScope.of(tester.element(buddyFinder));

        // Trigger transient pose via tap, then degrade via recoveryScope.
        await tester.tap(buddyFinder);
        await tester.pump();
        expect(controller.transientPose, ClawdTransientPose.wave);

        var postDegradeNotifications = 0;
        void countControllerNotify() => postDegradeNotifications++;
        controller.addListener(countControllerNotify);
        addTearDown(() => controller.removeListener(countControllerNotify));

        router.go('/assignments?scope=noDeadline');
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(postDegradeNotifications, greaterThanOrEqualTo(1));
        expect(
          tester
              .widget<ClawdTitleStage>(find.byType(ClawdTitleStage))
              .allowStageMotion,
          isFalse,
        );
        expect(controller.transientPose, ClawdTransientPose.none);

        // Return to normal, trigger transient pose, then degrade via narrow width < 330dp.
        router.go('/assignments');
        await tester.pumpAndSettle();
        await tester.tap(buddyFinder);
        await tester.pump();
        expect(controller.transientPose, isNot(ClawdTransientPose.none));

        tester.view.physicalSize = const Size(320, 720);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester
              .widget<ClawdTitleStage>(find.byType(ClawdTitleStage))
              .allowStageMotion,
          isFalse,
        );
        expect(controller.transientPose, ClawdTransientPose.none);

        await tester.pump(const Duration(milliseconds: 2600));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'endPet lingers petSquint for ~600ms, clears after 650ms, and cancels cleanly on interruption',
      (tester) async {
        final controller = ClawdCompanionController();
        addTearDown(controller.dispose);
        controller.updateEnvironment(
          displayPrefs: const DisplayPreferences(),
          appResumed: true,
          tickerEnabled: true,
          reducedMotion: false,
          isSyncing: false,
          hasSyncErrorOrPending: false,
        );

        const snapshot = ClawdPageContextSnapshot(tab: ClawdPrimaryTab.home);
        controller.startPet(snapshot: snapshot);
        expect(controller.transientPose, ClawdTransientPose.petting);

        controller.endPet();
        expect(controller.transientPose, ClawdTransientPose.petting);

        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.transientPose, ClawdTransientPose.petting);

        await tester.pump(const Duration(milliseconds: 350));
        expect(controller.transientPose, ClawdTransientPose.none);

        // New interaction / reset cancels linger timer cleanly.
        controller.startPet(snapshot: snapshot);
        controller.endPet();
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.transientPose, ClawdTransientPose.petting);
        controller.resetForAccountChange();
        expect(controller.transientPose, ClawdTransientPose.none);
        await tester.pump(const Duration(milliseconds: 700));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Stats & Profile dismiss bubble on scroll and all 3 secondary tabs treat SyncPhase.running as busy',
      (tester) async {
        tester.view.physicalSize = const Size(360, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            for (var i = 0; i < 6; i++)
              _work(
                'stat-$i',
                course: '课程$i',
                title: '作业$i',
                due: now.add(Duration(days: i + 1)),
                syncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);

        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Stats: tap cameo -> bubble shows; scroll ListView -> bubble dismisses.
        await tester.tap(find.text('统计'));
        await tester.pumpAndSettle();
        final statsCameo = find.byKey(const ValueKey('stats-pixel-buddy'));
        final controller = ClawdCompanionScope.of(tester.element(statsCameo));
        await tester.tap(statsCameo);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        await tester.drag(find.byType(ListView).first, const Offset(0, -140));
        await tester.pump();
        expect(find.byKey(const ValueKey('clawd-speech-bubble')), findsNothing);

        // 2. Profile: tap cameo -> bubble shows; scroll ListView -> bubble dismisses.
        await tester.tap(find.text('我的'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('profile-pixel-buddy')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        await tester.drag(find.byType(ListView).first, const Offset(0, -140));
        await tester.pump();
        expect(find.byKey(const ValueKey('clawd-speech-bubble')), findsNothing);

        // 3. Calendar / Stats / Profile treat SyncPhase.running as busy (isSyncing: true).
        for (final tab in ['日历', '统计', '我的']) {
          await tester.tap(find.text(tab));
          await tester.pumpAndSettle();
          store.replaceSyncReportForTest(
            const SyncReport(phase: SyncPhase.running),
          );
          store.publishForTest();
          await tester.pump();
          expect(
            controller.isSyncing,
            isTrue,
            reason: 'tab=$tab ignored SyncPhase.running',
          );

          store.replaceSyncReportForTest(
            SyncReport(phase: SyncPhase.success, lastDataSuccessAt: now),
          );
          store.publishForTest();
          await tester.pump();
          expect(controller.isSyncing, isFalse);
        }

        // 4. Calendar hides active bubble when SyncPhase.running is active.
        await tester.tap(find.text('日历'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('calendar-pixel-buddy')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );
        store.replaceSyncReportForTest(
          const SyncReport(phase: SyncPhase.running),
        );
        store.publishForTest();
        await tester.pump();
        expect(find.byKey(const ValueKey('clawd-speech-bubble')), findsNothing);
        store.replaceSyncReportForTest(
          SyncReport(phase: SyncPhase.success, lastDataSuccessAt: now),
        );
        store.publishForTest();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'ClawdTitleStage petting lingers petSquint at ~300ms after release and resets to normal after 650ms with zero settle timeout',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(now: now);
        addTearDown(store.dispose);
        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final gesture = await tester.startGesture(
          tester.getCenter(buddyFinder),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          tester.widget<JournalPixelBuddy>(buddyFinder).poseOverride,
          JournalPixelBuddyPose.petSquint,
        );

        await gesture.up();
        await tester.pump();
        expect(
          tester.widget<JournalPixelBuddy>(buddyFinder).poseOverride,
          JournalPixelBuddyPose.petSquint,
        );

        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.widget<JournalPixelBuddy>(buddyFinder).poseOverride,
          JournalPixelBuddyPose.petSquint,
        );

        await tester.pump(const Duration(milliseconds: 250));
        expect(
          tester.widget<JournalPixelBuddy>(buddyFinder).poseOverride,
          JournalPixelBuddyPose.petSquint,
        );

        await tester.pump(const Duration(milliseconds: 100));
        expect(
          tester.widget<JournalPixelBuddy>(buddyFinder).poseOverride,
          JournalPixelBuddyPose.normal,
        );

        await tester.pump(const Duration(milliseconds: 2600));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Stats & Profile cameo bubbles stay anchored below cameo and clear of title after scroll+rebuild+top and 24dp micro-scroll, and home 24dp micro-scroll avoids sync status',
      (tester) async {
        tester.view.physicalSize = const Size(360, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            for (var i = 0; i < 12; i++)
              Assignment(
                id: 'cx:work:1:${10 + i}:scroll-$i',
                courseName: '课程$i',
                title: '作业$i',
                deadlineAt: now.add(Duration(days: i + 1)),
                deadlineTrusted: true,
                requirementsText: '',
                status: 'pending',
                lastSyncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);

        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Home micro-scroll 24dp keeps tucked bubble clear of due summary and filter row.
        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pump();
        final homeScroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        homeScroll.jumpTo(24);
        await tester.pumpAndSettle();
        expect(homeScroll.pixels, 24);
        final homeBubbleRect = tester.getRect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
        );
        final homeSummaryRect = tester.getRect(
          find.byKey(const ValueKey('home-due-summary')),
        );
        final homeFilterRect = tester.getRect(
          find
              .ancestor(
                of: find.byKey(const ValueKey('home-filter-pill-label')),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(homeBubbleRect.overlaps(homeSummaryRect), isFalse);
        expect(homeBubbleRect.overlaps(homeFilterRect), isFalse);
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();

        // Home sliver tap in transition band (~34dp + 31dp roofHeadroom) hosts
        // bubble inside JournalSliverHeader, and immediate scroll back to top
        // returns it tucked cleanly clear of due summary and filter row.
        homeScroll.jumpTo(65.0);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home-sliver-pixel-buddy')));
        await tester.pump();
        final sliverTransitionFinder = find.descendant(
          of: find.byType(JournalSliverHeader),
          matching: find.byKey(const ValueKey('clawd-speech-bubble')),
        );
        expect(sliverTransitionFinder, findsOneWidget);
        final sliverTransitionBubble = tester.getRect(sliverTransitionFinder);
        expect(sliverTransitionBubble.top, greaterThanOrEqualTo(50.0));
        homeScroll.jumpTo(0.0);
        await tester.pump();
        expect(sliverTransitionFinder, findsNothing);
        final backToTopBubble = tester.getRect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
        );
        final backToTopSummary = tester.getRect(
          find.byKey(const ValueKey('home-due-summary')),
        );
        final backToTopFilter = tester.getRect(
          find
              .ancestor(
                of: find.byKey(const ValueKey('home-filter-pill-label')),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(backToTopBubble.overlaps(backToTopSummary), isFalse);
        expect(backToTopBubble.overlaps(backToTopFilter), isFalse);
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();

        Future<void> verifyCameoAndTitleBounds(
          String label, {
          required Finder titleFinder,
          required Finder cameoFinder,
        }) async {
          final bubbleFinder = find.byKey(
            const ValueKey('clawd-speech-bubble'),
          );
          expect(
            bubbleFinder,
            findsOneWidget,
            reason: '$label: bubble missing',
          );
          final bubbleRect = tester.getRect(bubbleFinder);
          final titleRect = tester.getRect(titleFinder);
          final cameoRect = tester.getRect(cameoFinder);
          final anchorFloor = cameoRect.bottom > titleRect.bottom
              ? cameoRect.bottom
              : titleRect.bottom;
          expect(
            bubbleRect.top,
            greaterThanOrEqualTo(cameoRect.bottom + 2.0),
            reason:
                '$label: bubble top=${bubbleRect.top} < cameo bottom=${cameoRect.bottom}',
          );
          expect(
            bubbleRect.top,
            lessThanOrEqualTo(anchorFloor + 12.0),
            reason:
                '$label: bubble top=${bubbleRect.top} drifted too far below anchorFloor=$anchorFloor',
          );
          expect(
            bubbleRect.overlaps(titleRect),
            isFalse,
            reason: '$label: bubble=$bubbleRect overlaps title=$titleRect',
          );
          expect(
            bubbleRect.overlaps(cameoRect),
            isFalse,
            reason: '$label: bubble=$bubbleRect overlaps cameo=$cameoRect',
          );
        }

        // StatsScreen: scroll 48dp -> rebuild via term filter -> scroll back to top -> tap cameo.
        await tester.tap(find.text('统计'));
        await tester.pumpAndSettle();
        final statsListFinder = find.byType(ListView).first;
        final statsScroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: statsListFinder,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        await tester.timedDrag(
          statsListFinder,
          const Offset(0, -48),
          const Duration(milliseconds: 500),
        );
        await tester.pumpAndSettle();
        expect(statsScroll.pixels, inInclusiveRange(44.0, 52.0));

        await tester.tap(
          find.byKey(const ValueKey('stats-term-scope-allTerms')),
        );
        await tester.pumpAndSettle();

        await tester.drag(statsListFinder, const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(statsScroll.pixels, 0.0);

        final statsTitleFinder = find.text('课业统计');
        final statsCameoFinder = find.byKey(
          const ValueKey('stats-pixel-buddy'),
        );
        await tester.tap(statsCameoFinder);
        await tester.pumpAndSettle();
        await verifyCameoAndTitleBounds(
          'stats-rebuild-top',
          titleFinder: statsTitleFinder,
          cameoFinder: statsCameoFinder,
        );
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();

        // StatsScreen: micro-scroll 24dp from top -> tap cameo.
        await tester.timedDrag(
          statsListFinder,
          const Offset(0, -24),
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(statsScroll.pixels, inInclusiveRange(20.0, 28.0));
        await tester.tap(statsCameoFinder);
        await tester.pumpAndSettle();
        await verifyCameoAndTitleBounds(
          'stats-micro-24dp',
          titleFinder: statsTitleFinder,
          cameoFinder: statsCameoFinder,
        );
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();

        // ProfileScreen: scroll 48dp -> rebuild via theme switch -> scroll back to top -> tap cameo.
        tester.view.physicalSize = const Size(360, 660);
        await tester.tap(find.text('我的'));
        await tester.pumpAndSettle();
        final profileListFinder = find.byType(ListView).first;
        final profileScroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: profileListFinder,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        Future<void> dragProfileToOffset(double targetOffset) async {
          final before = profileScroll.pixels;
          await tester.timedDragFrom(
            tester.getTopLeft(profileListFinder) + const Offset(8, 140),
            Offset(0, before - targetOffset),
            const Duration(milliseconds: 500),
          );
          await tester.pumpAndSettle();
          expect((profileScroll.pixels - before).abs(), greaterThan(8.0));
          if ((profileScroll.pixels - targetOffset).abs() > 4.0) {
            profileScroll.jumpTo(
              targetOffset.clamp(0.0, profileScroll.maxScrollExtent),
            );
            await tester.pumpAndSettle();
          }
        }

        await dragProfileToOffset(48.0);
        expect(profileScroll.pixels, inInclusiveRange(44.0, 52.0));

        await tester.tap(find.text(JournalThemeMode.dark.label));
        await tester.pumpAndSettle();
        expect(store.display.display.themeMode, JournalThemeMode.dark);

        await tester.drag(profileListFinder, const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(profileScroll.pixels, 0.0);

        final profileTitleFinder = find.text('我的手记');
        final profileCameoFinder = find.byKey(
          const ValueKey('profile-pixel-buddy'),
        );
        await tester.tap(profileCameoFinder);
        await tester.pumpAndSettle();
        await verifyCameoAndTitleBounds(
          'profile-rebuild-top',
          titleFinder: profileTitleFinder,
          cameoFinder: profileCameoFinder,
        );
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();

        // ProfileScreen: micro-scroll 24dp from top -> tap cameo.
        await dragProfileToOffset(24.0);
        expect(profileScroll.pixels, inInclusiveRange(20.0, 28.0));
        await tester.tap(profileCameoFinder);
        await tester.pumpAndSettle();
        await verifyCameoAndTitleBounds(
          'profile-micro-24dp',
          titleFinder: profileTitleFinder,
          cameoFinder: profileCameoFinder,
        );
        await tester.tap(find.byKey(const ValueKey('clawd-speech-bubble')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CalendarScreen anchors cameo bubble dynamically, dismisses on vertical scroll, preserves bubble across horizontal month swipe, and re-aligns at top',
      (tester) async {
        tester.view.physicalSize = const Size(360, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 26, 2, 0);
        final store = await _createSeededStore(
          now: now,
          assignments: [
            for (var i = 0; i < 10; i++)
              Assignment(
                id: 'cx:work:1:${20 + i}:cal-$i',
                courseName: '课程$i',
                title: '日历作业$i',
                deadlineAt: now.add(Duration(hours: i + 1)),
                deadlineTrusted: true,
                requirementsText: '',
                status: 'pending',
                lastSyncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);

        final router = _buildShellRouter(store, clock: () => now);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('日历'));
        await tester.pumpAndSettle();

        final titleFinder = find.text('课业日历');
        final cameoFinder = find.byKey(const ValueKey('calendar-pixel-buddy'));
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        final agendaButtonFinder = find.byKey(
          const ValueKey('calendar-agenda-entry'),
        );
        expect(agendaButtonFinder, findsOneWidget);
        expect(find.text('待办与考试'), findsNothing);
        expect(find.text('个人待办与考试'), findsNothing);
        expect(
          tester.getRect(agendaButtonFinder).left,
          greaterThan(tester.getRect(titleFinder).right),
        );

        void expectBubbleAligned(String label) {
          expect(
            bubbleFinder,
            findsOneWidget,
            reason: '$label: bubble missing',
          );
          final bubbleRect = tester.getRect(bubbleFinder);
          final titleRect = tester.getRect(titleFinder);
          final cameoRect = tester.getRect(cameoFinder);
          final anchorFloor = cameoRect.bottom > titleRect.bottom
              ? cameoRect.bottom
              : titleRect.bottom;
          expect(
            bubbleRect.top,
            greaterThanOrEqualTo(cameoRect.bottom + 2.0),
            reason:
                '$label: bubble top=${bubbleRect.top} < cameo bottom=${cameoRect.bottom}',
          );
          expect(
            bubbleRect.top,
            lessThanOrEqualTo(anchorFloor + 12.0),
            reason:
                '$label: bubble top=${bubbleRect.top} drifted below anchorFloor=$anchorFloor',
          );
          expect(
            bubbleRect.overlaps(titleRect),
            isFalse,
            reason: '$label: bubble=$bubbleRect overlaps title=$titleRect',
          );
          expect(
            bubbleRect.overlaps(cameoRect),
            isFalse,
            reason: '$label: bubble=$bubbleRect overlaps cameo=$cameoRect',
          );
        }

        // 1. Tap cameo at top -> aligned dynamically below title & cameo.
        await tester.tap(cameoFinder);
        await tester.pumpAndSettle();
        expectBubbleAligned('calendar-top');

        // 2. Horizontal month PageView swipe must NOT dismiss the active bubble.
        final monthPageView = find.byType(PageView).first;
        await tester.drag(monthPageView, const Offset(-260, 0));
        await tester.pumpAndSettle();
        expect(find.text('2026年12月'), findsOneWidget);
        expect(find.text('回今天'), findsOneWidget);
        expectBubbleAligned('calendar-after-month-swipe');

        // Swipe back to current month so today's rich agenda keeps ListView scrollable.
        await tester.tap(find.text('回今天'));
        await tester.pumpAndSettle();
        expect(find.text('2026年11月'), findsOneWidget);

        // 3. Vertical scroll > 0.5dp dismisses the bubble immediately.
        final calendarListFinder = find.byType(CustomScrollView).first;
        final calendarScroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: calendarListFinder,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(calendarScroll.maxScrollExtent, greaterThan(48.0));

        await tester.drag(calendarListFinder, const Offset(0, -120));
        await tester.pump();
        expect(bubbleFinder, findsNothing);
        await tester.pumpAndSettle();

        // 4. Scroll back to top -> re-tap cameo aligns cleanly.
        await tester.drag(calendarListFinder, const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(calendarScroll.pixels, 0.0);
        await tester.tap(cameoFinder);
        await tester.pumpAndSettle();
        expectBubbleAligned('calendar-back-to-top');
        await tester.tap(bubbleFinder);
        await tester.pumpAndSettle();

        // 5. Micro-scroll ~24dp -> re-tap cameo proves dynamic top (not hardcoded 56dp).
        await tester.timedDragFrom(
          tester.getTopLeft(calendarListFinder) + const Offset(8, 100),
          const Offset(0, -24),
          const Duration(milliseconds: 500),
        );
        await tester.pumpAndSettle();
        expect(calendarScroll.pixels, inInclusiveRange(20.0, 28.0));
        await tester.tap(cameoFinder);
        await tester.pumpAndSettle();
        final microBubbleTop = tester.getRect(bubbleFinder).top;
        expect(microBubbleTop, lessThan(44.0));
        expectBubbleAligned('calendar-micro-24dp');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('v1.93.0 M2 · unified 34dp Clawd, roof stage geometry & new poses', () {
    test(
      'sampleStagePath guarantees positive dy and zero glyph overlap across all frames',
      () {
        const buddySize = 34.0;
        const roofY = 0.25;
        const glyphRoofY = 34.25;
        const safeMinX = 132.0;
        const maxX = 200.0;
        const maxY = 42.0;

        final transitions = <(Offset, Offset, double)>[
          // Right safe zone -> climb up onto roof left character
          (const Offset(145.0, 36.0), const Offset(12.0, roofY), 5.0),
          // Roof patrol across characters
          (const Offset(12.0, roofY), const Offset(88.0, roofY), 5.0),
          // Roof -> slide/flip down back to right safe zone
          (const Offset(88.0, roofY), const Offset(145.0, 36.0), 6.0),
          // Right safe zone internal move
          (const Offset(145.0, 36.0), const Offset(190.0, 36.0), 4.0),
        ];

        for (final (start, end, arc) in transitions) {
          for (var step = 0; step <= 40; step++) {
            final t = step / 40.0;
            final pos = ClawdTitleStage.sampleStagePath(
              start: start,
              end: end,
              t: t,
              arcHeight: arc,
              roofY: roofY,
              safeMinX: safeMinX,
              maxX: maxX,
              maxY: maxY,
              allowRoof: true,
            );
            expect(pos.dy, greaterThanOrEqualTo(0.0));
            expect(pos.dx, inInclusiveRange(0.0, maxX));
            if (pos.dx < safeMinX - 0.01) {
              expect(pos.dy + buddySize, lessThanOrEqualTo(glyphRoofY + 1.0));
            }
          }
        }
      },
    );

    testWidgets(
      'all 4 primary tabs render unified 34dp Clawd on standard screens and render new poses without error',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 28, 2, 0);
        final store = await _createSeededStore(now: now);
        addTearDown(store.dispose);
        final router = _buildShellRouter(
          store,
          clock: () => now,
          noTransitionPages: true,
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Home: 34dp
        final homeBuddy = tester.widget<JournalPixelBuddy>(
          find.byKey(const ValueKey('home-pixel-buddy')),
        );
        expect(homeBuddy.size, 34.0);

        // Calendar, Stats, Profile: all 34dp
        for (final (tabLabel, cameoKey) in [
          ('日历', const ValueKey('calendar-pixel-buddy')),
          ('统计', const ValueKey('stats-pixel-buddy')),
          ('我的', const ValueKey('profile-pixel-buddy')),
        ]) {
          await tester.tap(find.text(tabLabel));
          await tester.pumpAndSettle();
          final cameoBuddy = tester.widget<JournalPixelBuddy>(
            find.descendant(
              of: find.byKey(cameoKey),
              matching: find.byType(JournalPixelBuddy),
            ),
          );
          expect(
            cameoBuddy.size,
            34.0,
            reason: '$tabLabel cameo should be 34dp',
          );
        }

        // Render all 3 new poses cleanly.
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: const Scaffold(
                body: Row(
                  children: [
                    JournalPixelBuddy(
                      size: 34,
                      poseOverride: JournalPixelBuddyPose.peekDown,
                      poseProgress: 0.4,
                    ),
                    JournalPixelBuddy(
                      size: 34,
                      poseOverride: JournalPixelBuddyPose.hopBounce,
                      poseProgress: 0.3,
                    ),
                    JournalPixelBuddy(
                      size: 34,
                      poseOverride: JournalPixelBuddyPose.stretchYawn,
                      poseProgress: 0.5,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '360dp standard phone keeps unified 34dp Clawd and roof motion on Home',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 11, 28, 2, 0);
        final store = await _createSeededStore(now: now);
        addTearDown(store.dispose);
        final router = _buildShellRouter(
          store,
          clock: () => now,
          noTransitionPages: true,
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeStage = tester.widget<ClawdTitleStage>(
          find.byType(ClawdTitleStage),
        );
        expect(homeStage.buddySize, 34.0);
        expect(homeStage.allowStageMotion, isTrue);
      },
    );
  });

  group('v1.93.1 M3b · ClawdTitleStage TextPainter 5-tuple metrics cache', () {
    testWidgets(
      'reuses cached rawW/rawH/scale/charCenters across animations & identical rebuilds and invalidates on any of the 5 key inputs',
      (tester) async {
        final controller = ClawdCompanionController();
        addTearDown(controller.dispose);
        final anchor = ValueNotifier<ClawdStageAnchor>(
          const ClawdStageAnchor(centerX: 0, bottomY: 0, safeWidth: 0),
        );
        addTearDown(anchor.dispose);

        Future<void> pumpStage({
          required String title,
          required TextStyle style,
          required TextDirection direction,
          required TextScaler textScaler,
          required double width,
          required int pulseTick,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(
                body: Directionality(
                  textDirection: direction,
                  child: MediaQuery(
                    data: MediaQueryData(
                      size: Size(width, 800),
                      textScaler: textScaler,
                    ),
                    child: Center(
                      child: SizedBox(
                        width: width,
                        child: ClawdTitleStage(
                          key: ValueKey('cached-stage-$pulseTick'),
                          title: title,
                          titleStyle: style,
                          controller: controller,
                          showBuddy: true,
                          buddySize: 34.0,
                          interactive: true,
                          allowStageMotion: true,
                          anchorNotifier: anchor,
                          snapshotBuilder: () => const ClawdPageContextSnapshot(
                            tab: ClawdPrimaryTab.home,
                            dueToday: 0,
                            dueIn3Days: 0,
                            completedToday: 0,
                            followedCourseCount: 1,
                            activeAgendaCount: 0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        const baseStyle = TextStyle(fontSize: 24, fontWeight: FontWeight.w700);
        ClawdTitleStage.debugTitleMetricsComputeCountForTesting = 0;

        // 1. Initial build computes once.
        await pumpStage(
          title: '课业手记',
          style: baseStyle,
          direction: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        final countAfterInitial =
            ClawdTitleStage.debugTitleMetricsComputeCountForTesting;
        expect(countAfterInitial, 1);
        final initialRestX = anchor.value.centerX;

        // 2. Controller notification + choreo animation ticks must reuse cache (0 extra layouts).
        controller.notifyListenersIfAlive();
        await tester.pump(const Duration(milliseconds: 2800));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        // Rebuild with identical 5-tuple (same Global/ValueKey keeps State).
        await pumpStage(
          title: '课业手记',
          style: baseStyle,
          direction: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(
          ClawdTitleStage.debugTitleMetricsComputeCountForTesting,
          countAfterInitial,
          reason:
              'Animation frames & identical rebuilds must not re-run TextPainter',
        );

        // Finish active patrol so buddy returns to rest before measuring rest X shift.
        await tester.pumpAndSettle();
        expect(
          ClawdTitleStage.debugTitleMetricsComputeCountForTesting,
          countAfterInitial,
        );

        // 3a. Invalidate by title -> recomputes and shifts buddy rest X.
        await pumpStage(
          title: '课业手记加长标题',
          style: baseStyle,
          direction: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(ClawdTitleStage.debugTitleMetricsComputeCountForTesting, 2);
        expect(anchor.value.centerX, greaterThan(initialRestX));

        // 3b. Invalidate by titleStyle -> recomputes.
        await pumpStage(
          title: '课业手记加长标题',
          style: baseStyle.copyWith(fontSize: 18),
          direction: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(ClawdTitleStage.debugTitleMetricsComputeCountForTesting, 3);

        // 3c. Invalidate by direction -> recomputes.
        await pumpStage(
          title: '课业手记加长标题',
          style: baseStyle.copyWith(fontSize: 18),
          direction: TextDirection.rtl,
          textScaler: TextScaler.noScaling,
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(ClawdTitleStage.debugTitleMetricsComputeCountForTesting, 4);

        // 3d. Invalidate by textScaler -> recomputes.
        await pumpStage(
          title: '课业手记加长标题',
          style: baseStyle.copyWith(fontSize: 18),
          direction: TextDirection.rtl,
          textScaler: const TextScaler.linear(1.3),
          width: 320.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(ClawdTitleStage.debugTitleMetricsComputeCountForTesting, 5);

        // 3e. Invalidate by availableTitleW (width shrink forces scale < 1.0) -> recomputes.
        await pumpStage(
          title: '课业手记加长标题',
          style: baseStyle.copyWith(fontSize: 18),
          direction: TextDirection.rtl,
          textScaler: const TextScaler.linear(1.3),
          width: 140.0,
          pulseTick: 0,
        );
        await tester.pump();
        expect(ClawdTitleStage.debugTitleMetricsComputeCountForTesting, 6);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'UI-037: scrolling home past sliver threshold disables ClawdTitleStage TickerMode so no two buddies animate concurrently',
      (tester) async {
        tester.view.physicalSize = const Size(412, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        TestStorageSeeder.autoSyncDisabled();
        TestStorageSeeder.seedSecureStorage();
        final now = DateTime.utc(2026, 11, 20, 4);
        final store = JournalTestHarness.createControllers(
          sessionStore: _Session(),
          notificationService: FakeNotificationService(),
          widgetSnapshotService: _Snapshot(),
          clock: () => now,
        );
        addTearDown(store.dispose);
        await store.restoreSession();
        await (store.accountSessionRepository as LocalAssignmentRepository)
            .mergeAndSave([
              for (var i = 0; i < 20; i++)
                _work(
                  'scroll-$i',
                  course: '计算机网络',
                  title: '滑动休眠测试任务 #$i',
                  due: now.add(Duration(hours: 4 + i * 2)),
                  syncedAt: now,
                ),
            ]);
        await store.restoreSession();

        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp(
              theme: StudyAssistantTheme.light,
              home: Scaffold(body: AssignmentListScreen(clock: () => now)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // At top: title stage is active and sliver buddy is not mounted.
        final stageFinder = find.byType(ClawdTitleStage);
        expect(stageFinder, findsOneWidget);
        final stageTickerAtTop = tester.widget<TickerMode>(
          find
              .ancestor(of: stageFinder, matching: find.byType(TickerMode))
              .first,
        );
        expect(stageTickerAtTop.enabled, isTrue);
        expect(
          find.byKey(const ValueKey('home-sliver-pixel-buddy')),
          findsNothing,
        );

        // Scroll down past threshold (~18 + 31 = 49dp): sliver buddy mounts and title stage sleeps.
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -140),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('home-sliver-pixel-buddy')),
          findsOneWidget,
        );
        if (stageFinder.evaluate().isNotEmpty) {
          final stageTickerScrolled = tester.widget<TickerMode>(
            find
                .ancestor(of: stageFinder, matching: find.byType(TickerMode))
                .first,
          );
          expect(stageTickerScrolled.enabled, isFalse);
        }

        // Scroll back to top: title stage wakes and sliver buddy unmounts.
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, 200),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('home-sliver-pixel-buddy')),
          findsNothing,
        );
        final stageTickerRestored = tester.widget<TickerMode>(
          find
              .ancestor(of: stageFinder, matching: find.byType(TickerMode))
              .first,
        );
        expect(stageTickerRestored.enabled, isTrue);
      },
    );
  });
}

class _WarningStore extends TestJournalScope {
  _WarningStore({super.clock})
    : super.create(
        sessionStore: _Session(),
        notificationService: FakeNotificationService(),
        widgetSnapshotService: _Snapshot(),
      ) {
    bindOverrides(
      sync: _WarningSyncView(controllers!.sync, pulse: pulse),
      session: _WarningSessionView(controllers!.session, pulse: pulse),
      home: _WarningHomeView(controllers!.home, pulse: pulse),
      reminders: _WarningRemindersView(controllers!.reminders, pulse: pulse),
      notebook: _WarningNotebookView(controllers!.notebook, pulse: pulse),
    );
  }
}

class _WarningSyncView extends DelegatingSyncStatusFeed {
  _WarningSyncView(super.base, {super.pulse});
  @override
  bool get hasNonQuietServiceWarning => true;
  @override
  String? get recoveryWarning => '本机记录恢复提示';
}

class _WarningSessionView extends DelegatingSessionAuthActions {
  _WarningSessionView(super.base, {super.pulse});
  @override
  String? get recoveryWarning => '本机记录恢复提示';
}

class _WarningHomeView extends DelegatingHomeCourseworkFeed {
  _WarningHomeView(super.base, {super.pulse});
  @override
  String? get recoveryWarning => '本机记录恢复提示';
}

class _WarningRemindersView extends DelegatingReminderSettingsActions {
  _WarningRemindersView(super.base, {super.pulse});
  @override
  String? get recoveryWarning => '本机记录恢复提示';
}

class _WarningNotebookView extends DelegatingManualNotebookActions {
  _WarningNotebookView(super.base, {super.pulse});
  @override
  String? get recoveryWarning => '本机记录恢复提示';
}
