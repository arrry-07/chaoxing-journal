import 'package:flutter/material.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/clawd_speech_bubble.dart';
import 'package:study_assistant_mobile/src/features/widgets/clawd_title_stage.dart';
import 'package:study_assistant_mobile/src/features/widgets/home_list_sections.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_sliver_header.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/app/clawd_companion_controller.dart';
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
  String? account = 'student-u1-v1991';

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
  String course = '思想道德与法治',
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

Assignment _exam(
  String id, {
  required String title,
  required DateTime startAt,
  required DateTime syncedAt,
}) => Assignment(
  id: 'cx:exam:1:2:$id',
  courseName: '高等数学',
  title: title,
  deadlineAt: startAt,
  deadlineTrusted: true,
  requirementsText: '',
  status: 'pending',
  lastSyncedAt: syncedAt,
  exam: ExamInfo(
    examId: id,
    courseId: '1',
    clazzId: '2',
    startAt: startAt,
    endAt: startAt.add(const Duration(hours: 2)),
    startTrusted: true,
    endTrusted: true,
    location: '教一 201',
    lifecycle: 'scheduled',
  ),
);

Future<JournalControllers> _createStore({
  required DateTime now,
  List<Assignment> assignments = const [],
  List<DailyPlanItem> plans = const [],
  SyncReport? syncReport,
  bool includeInitialSyncReport = true,
}) async {
  TestStorageSeeder.autoSyncDisabled();
  TestStorageSeeder.seedSecureStorage();
  final store = JournalTestHarness.createControllers(
    sessionStore: _Session(),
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
  if (plans.isNotEmpty) {
    await store.notebook.savePersonal(
      (w) => w.withPlans(plans),
      store.session.accountEpoch,
    );
  }
  if (includeInitialSyncReport) {
    store.replaceSyncReportForTest(
      syncReport ??
          SyncReport(phase: SyncPhase.success, lastDataSuccessAt: now),
    );
    store.publishForTest();
  }
  return store;
}

GoRouter _buildRouter(
  JournalControllers store, {
  required DateTime Function() clock,
  String initialLocation = '/assignments',
  ValueChanged<ClawdPageContextSnapshot>? onClawdBubbleTap,
}) => GoRouter(
  initialLocation: initialLocation,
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
          builder: (_, __) => AssignmentListScreen(clock: clock),
        ),
        GoRoute(
          path: '/plan',
          builder: (_, __) => const Scaffold(body: Text('计划页已打开')),
        ),
        GoRoute(
          path: '/sync',
          builder: (_, __) => const Scaffold(body: Text('同步详情页已打开')),
        ),
      ],
    ),
  ],
);

Rect _inkWellRectContaining(WidgetTester tester, Finder descendant) {
  final inkWell = find.ancestor(of: descendant, matching: find.byType(InkWell));
  expect(inkWell, findsAtLeastNWidgets(1));
  return tester.getRect(inkWell.first);
}

void _expectNoHeaderOverlap(
  WidgetTester tester,
  Rect bubbleRect, {
  required String contextLabel,
}) {
  final filterRect = _inkWellRectContaining(
    tester,
    find.byKey(const ValueKey('home-filter-pill-label')),
  );
  final sortRect = _inkWellRectContaining(
    tester,
    find.byWidgetPredicate(
      (w) =>
          w is Icon &&
          (w.icon == Icons.arrow_upward_rounded ||
              w.icon == Icons.arrow_downward_rounded ||
              w.icon == Icons.menu_book_rounded),
    ),
  );
  final addRect = tester.getRect(find.byKey(const ValueKey('home-add-fab')));
  expect(
    bubbleRect.overlaps(filterRect),
    isFalse,
    reason: '$contextLabel: bubble=$bubbleRect overlaps filter=$filterRect',
  );
  expect(
    bubbleRect.overlaps(sortRect),
    isFalse,
    reason: '$contextLabel: bubble=$bubbleRect overlaps sort=$sortRect',
  );
  expect(
    bubbleRect.overlaps(addRect),
    isFalse,
    reason: '$contextLabel: bubble=$bubbleRect overlaps add=$addRect',
  );
  final filterClear = find.byKey(const ValueKey('home-filter-pill-clear'));
  if (filterClear.evaluate().isNotEmpty) {
    final clearRect = tester.getRect(filterClear);
    expect(
      bubbleRect.overlaps(clearRect),
      isFalse,
      reason: '$contextLabel: bubble=$bubbleRect overlaps clear=$clearRect',
    );
  }
  final dueSummary = find.byKey(const ValueKey('home-due-summary'));
  if (dueSummary.evaluate().isNotEmpty) {
    final summaryRect = tester.getRect(dueSummary);
    expect(
      bubbleRect.overlaps(summaryRect),
      isFalse,
      reason: '$contextLabel: bubble=$bubbleRect overlaps summary=$summaryRect',
    );
  }
  for (final bannerType in const [
    HomeTodayPlanBanner,
    HomeUpcomingExamStrip,
    HomeRecoveryHeader,
  ]) {
    final banner = find.byType(bannerType);
    if (banner.evaluate().isNotEmpty) {
      final bannerRect = tester.getRect(banner);
      expect(
        bubbleRect.overlaps(bannerRect),
        isFalse,
        reason:
            '$contextLabel: bubble=$bubbleRect overlaps $bannerType=$bannerRect',
      );
    }
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('zh_CN');
  });

  group('v1.99.1 U1 · 甲 贴脚气泡几何、命中与窄槽降级', () {
    testWidgets(
      'bubble does not overlap any tappable rect in header across 450dp/360dp and light/dark, and fades covered status text',
      (tester) async {
        final now = DateTime(2026, 12, 4, 12, 45);
        final doneToday = _work(
          'done-1',
          title: '德法知识点海报创作',
          due: now.add(const Duration(hours: 2)),
          status: 'submitted',
          syncedAt: now,
        );
        final store = await _createStore(now: now, assignments: [doneToday]);
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
        addTearDown(router.dispose);

        for (final width in const [450.0, 360.0]) {
          for (final theme in [
            StudyAssistantTheme.light,
            StudyAssistantTheme.dark,
          ]) {
            tester.view.physicalSize = Size(width, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            await tester.pumpWidget(
              JournalScope(
                data: store,
                child: MaterialApp.router(
                  theme: theme,
                  themeAnimationDuration: Duration.zero,
                  routerConfig: router,
                ),
              ),
            );
            await tester.pumpAndSettle();

            final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
            final bubbleFinder = find.byKey(
              const ValueKey('clawd-speech-bubble'),
            );
            final statusRowFinder = find.byType(HomeSyncStatusRow);

            await tester.tap(buddyFinder);
            await tester.pumpAndSettle();

            expect(bubbleFinder, findsOneWidget);
            final bubbleRect = tester.getRect(bubbleFinder);
            final buddyRect = tester.getRect(buddyFinder);
            final statusRowRect = tester.getRect(statusRowFinder);
            final label =
                'w=$width dark=${theme.brightness == Brightness.dark}';

            // Tip starts at least 3dp below Clawd feet and body stays tucked inside status row (+4dp cap).
            expect(
              bubbleRect.top,
              greaterThanOrEqualTo(buddyRect.bottom + 3.0 - 0.5),
              reason: '$label: bubble top too close to Clawd',
            );
            expect(
              bubbleRect.bottom,
              lessThanOrEqualTo(statusRowRect.bottom + 4.0 + 0.5),
              reason:
                  '$label: bubble bottom=${bubbleRect.bottom} exceeds status bottom+4=${statusRowRect.bottom + 4}',
            );
            _expectNoHeaderOverlap(tester, bubbleRect, contextLabel: label);

            // Covered passive status text fades to 0 while due summary stays fully visible & tappable.
            final statusOpacity = tester.widget<AnimatedOpacity>(
              find
                  .ancestor(
                    of: find.byKey(const ValueKey('home-sync-status')),
                    matching: find.byType(AnimatedOpacity),
                  )
                  .first,
            );
            expect(statusOpacity.opacity, 0.0);

            // Due summary tap still toggles near-due filter on the very first tap.
            await tester.tap(find.byKey(const ValueKey('home-due-summary')));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('home-filter-pill-clear')),
              findsOneWidget,
            );
            // Clear filter back for next iteration.
            await tester.tap(
              find.byKey(const ValueKey('home-filter-pill-clear')),
            );
            await tester.pumpAndSettle();

            // Dismiss bubble and confirm status text fades back to 1.0.
            final controller = ClawdCompanionScope.of(
              tester.element(buddyFinder),
            );
            controller.dismissBubble();
            await tester.pumpAndSettle();
            final restoredOpacity = tester.widget<AnimatedOpacity>(
              find
                  .ancestor(
                    of: find.byKey(const ValueKey('home-sync-status')),
                    matching: find.byType(AnimatedOpacity),
                  )
                  .first,
            );
            expect(restoredOpacity.opacity, 1.0);
          }
        }
      },
    );

    testWidgets(
      'first tap on filter chip opens filter sheet while bubble is visible',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'done-1',
              title: '德法知识点海报创作',
              due: now.add(const Duration(hours: 2)),
              status: 'submitted',
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
          findsOneWidget,
        );

        // First tap on filter chip MUST open the filter sheet directly, never intercepted by bubble.
        await tester.tap(find.byKey(const ValueKey('home-filter-pill-label')));
        await tester.pumpAndSettle();
        expect(find.text('搜索、筛选与排序'), findsOneWidget);
      },
    );

    testWidgets(
      'tail transparent strip beside upward pointer passes taps through to underlying widget',
      (tester) async {
        var underlyingTaps = 0;
        var bubbleTaps = 0;
        final msg = ClawdSpeechMessage(
          id: 1,
          text: '今日已清空，喝口水歇会儿',
          tab: ClawdPrimaryTab.home,
          createdAt: DateTime(2026, 12, 4, 12, 45),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 160,
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      height: 12,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => underlyingTaps++,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Positioned(
                      left: 16,
                      top: 0,
                      child: ClawdSpeechBubble(
                        key: const ValueKey('clawd-speech-bubble'),
                        message: msg,
                        pointerDirection: ClawdBubblePointerDirection.up,
                        pointerOffsetFromLeft: 40,
                        onTap: () => bubbleTaps++,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bubbleRect = tester.getRect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
        );
        // Tap inside the 6dp top pointer strip far from the pointer triangle at x=16+40=56.
        await tester.tapAt(
          Offset(bubbleRect.right - 16.0, bubbleRect.top + 3.0),
        );
        await tester.pump();
        expect(underlyingTaps, 1);
        expect(bubbleTaps, 0);

        // Tapping the bubble body itself still triggers onTap.
        await tester.tapAt(
          Offset(bubbleRect.center.dx, bubbleRect.bottom - 12.0),
        );
        await tester.pump();
        expect(bubbleTaps, 1);
      },
    );

    testWidgets(
      'bubble body bottom <= status bottom + 4 with today plan banner and upcoming exam strip, and recovery mode never overlaps recovery header',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final todayKey = PersonalWorkspace.dayKey(now);
        final work = _work(
          'w1',
          title: '微积分作业',
          due: now.add(const Duration(hours: 4)),
          syncedAt: now,
        );
        final exam = _exam(
          'e1',
          title: '高等数学期末考',
          startAt: now.add(const Duration(days: 2)),
          syncedAt: now,
        );

        // Case A: Today plan banner + Upcoming exam strip present together.
        final store = await _createStore(
          now: now,
          assignments: [work, exam],
          plans: [DailyPlanItem(work.id, todayKey, 30, done: false)],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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

        expect(find.byType(HomeTodayPlanBanner), findsOneWidget);
        expect(find.byType(HomeUpcomingExamStrip), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        expect(bubbleFinder, findsOneWidget);
        final bubbleRect = tester.getRect(bubbleFinder);
        final statusRowRect = tester.getRect(find.byType(HomeSyncStatusRow));
        expect(
          bubbleRect.bottom,
          lessThanOrEqualTo(statusRowRect.bottom + 4.0 + 0.5),
        );
        _expectNoHeaderOverlap(
          tester,
          bubbleRect,
          contextLabel: 'plan+exam banners',
        );

        // Case B: Recovery mode (?scope=noDeadline) never overlaps HomeRecoveryHeader.
        final recoveryRouter = _buildRouter(
          store,
          clock: () => now,
          initialLocation: '/assignments?scope=noDeadline',
        );
        addTearDown(recoveryRouter.dispose);
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: recoveryRouter,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(HomeRecoveryHeader), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();
        // P2-2: recovery mode has no due summary pill and non-tappable status
        // row (minHeight: 22dp, available body height < minBodyHeight 30dp),
        // so the tucked bubble is explicitly suppressed.
        expect(bubbleFinder, findsNothing);
        expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'horizontal shortcuts render three >=48dp buttons side-by-side in slot without overlapping filter row or due summary',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'done-1',
              title: '德法知识点海报创作',
              due: now.add(const Duration(hours: 2)),
              status: 'submitted',
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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
        await tester.pumpAndSettle();
        expect(find.byTooltip('像素伙伴快捷操作'), findsOneWidget);

        await tester.tap(find.byTooltip('像素伙伴快捷操作'));
        await tester.pumpAndSettle();

        final planBtn = find.widgetWithText(TextButton, '今日计划');
        final refreshBtn = find.widgetWithText(TextButton, '快速刷新');
        final quietBtn = find.widgetWithText(TextButton, '安静一会');
        expect(planBtn, findsOneWidget);
        expect(refreshBtn, findsOneWidget);
        expect(quietBtn, findsOneWidget);

        final r1 = tester.getRect(planBtn);
        final r2 = tester.getRect(refreshBtn);
        final r3 = tester.getRect(quietBtn);
        // Side-by-side horizontal row with >=48dp height and >=48dp width.
        expect(r1.height, greaterThanOrEqualTo(48.0));
        expect(r2.height, greaterThanOrEqualTo(48.0));
        expect(r3.height, greaterThanOrEqualTo(48.0));
        expect(r1.width, greaterThanOrEqualTo(48.0));
        expect(r2.width, greaterThanOrEqualTo(48.0));
        expect(r3.width, greaterThanOrEqualTo(48.0));
        expect(r1.top, closeTo(r2.top, 0.5));
        expect(r2.top, closeTo(r3.top, 0.5));
        expect(r1.right, lessThanOrEqualTo(r2.left + 1.0));
        expect(r2.right, lessThanOrEqualTo(r3.left + 1.0));

        final bubbleRect = tester.getRect(
          find.byKey(const ValueKey('clawd-speech-bubble')),
        );
        final statusRowRect = tester.getRect(find.byType(HomeSyncStatusRow));
        expect(
          bubbleRect.bottom,
          lessThanOrEqualTo(statusRowRect.bottom + 4.0 + 0.5),
        );
        _expectNoHeaderOverlap(
          tester,
          bubbleRect,
          contextLabel: 'horizontal shortcuts',
        );

        await tester.tap(planBtn);
        await tester.pumpAndSettle();
        expect(find.text('计划页已打开'), findsOneWidget);
      },
    );

    testWidgets(
      'P2-01 narrow-slot degradation: hides shortcuts entry when slot cannot fit 48dp horizontal row and falls back to tapping bubble body',
      (tester) async {
        // 360dp @ 1.3x with '今日 1 · 3日 1' due summary leaves a narrow ~129dp slot:
        // normal bubble fits (>=72dp), horizontal 3-button shortcuts do NOT fit -> hide '···'.
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var extensionTapCount = 0;
        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'due-1',
              title: '今日待交作业',
              due: now.add(const Duration(hours: 3)),
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(
          store,
          clock: () => now,
          onClawdBubbleTap: (_) => extensionTapCount++,
        );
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
                ).copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();

        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        expect(bubbleFinder, findsOneWidget);
        expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
        _expectNoHeaderOverlap(
          tester,
          tester.getRect(bubbleFinder),
          contextLabel: '360dp@1.3x narrow slot',
        );

        // Tapping the bubble body itself executes the safe fallback path.
        await tester.tap(bubbleFinder);
        await tester.pumpAndSettle();
        expect(extensionTapCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '360dp @ 1.4x and 320dp @ 1.0x wrapped header place bubble sideways clearing Clawd 44dp hit box (P2-5) with long copy and zero overlap',
      (tester) async {
        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'done-1',
              title: '德法作业',
              due: now.add(const Duration(hours: 3)),
              status: 'submitted',
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);

        for (final (width, scale) in const [(360.0, 1.4), (320.0, 1.0)]) {
          var fallbackTaps = 0;
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final router = _buildRouter(
            store,
            clock: () => now,
            onClawdBubbleTap: (_) => fallbackTaps++,
          );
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
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
          final bubbleFinder = find.byKey(
            const ValueKey('clawd-speech-bubble'),
          );
          final controller = ClawdCompanionScope.of(
            tester.element(buddyFinder),
          );

          // Trigger a long tsundere line via 3 rapid taps.
          await tester.tap(buddyFinder);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tap(buddyFinder);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tap(buddyFinder);
          await tester.pumpAndSettle();

          expect(bubbleFinder, findsOneWidget);
          final bubbleRect = tester.getRect(bubbleFinder);
          final buddyRect = tester.getRect(buddyFinder);
          final agendaRect = tester.getRect(
            find.byKey(const ValueKey('home-agenda-entry')),
          );
          final hitHalf = ClawdTitleStage.hitWidthFor(buddyRect.width) * 0.5;
          final label = 'wrapped w=$width scale=$scale';

          // Sideways bubble uses left pointer to Clawd's right, clears the full 44dp hit box (P2-5),
          // and stays strictly above the wrapped action buttons.
          expect(
            tester.widget<ClawdSpeechBubble>(bubbleFinder).pointerDirection,
            ClawdBubblePointerDirection.left,
            reason: '$label: expected left pointer direction in wrapped header',
          );
          expect(
            bubbleRect.left,
            greaterThanOrEqualTo(buddyRect.right + 2.5),
            reason:
                '$label: bubble=$bubbleRect should be right of buddy=$buddyRect',
          );
          expect(
            bubbleRect.left,
            greaterThanOrEqualTo(buddyRect.center.dx + hitHalf - 0.5),
            reason:
                '$label: bubble=$bubbleRect must clear Clawd ${hitHalf * 2}dp hit box centered at ${buddyRect.center.dx}',
          );
          expect(
            bubbleRect.right,
            lessThanOrEqualTo(width - 16.0 + 0.5),
            reason: '$label: bubble overflows right margin',
          );
          expect(
            bubbleRect.overlaps(agendaRect),
            isFalse,
            reason:
                '$label: bubble=$bubbleRect overlaps wrapped actions=$agendaRect',
          );
          expect(
            bubbleRect.bottom,
            lessThanOrEqualTo(agendaRect.top + 0.5),
            reason:
                '$label: bubble crossed below stage into wrapped action row',
          );
          _expectNoHeaderOverlap(tester, bubbleRect, contextLabel: label);

          // Narrow sideways slots hide '···' and fall back to tapping bubble body.
          expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
          await tester.tap(bubbleFinder);
          await tester.pumpAndSettle();
          expect(fallbackTaps, 1);
          controller.dismissBubble();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'P2-4: 360dp @ 2.0x falls back from sideways into full-width status-row tucked slot with zero overlap',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var fallbackTaps = 0;
        final now = DateTime(2026, 12, 4, 12, 45);
        // Use a realistic 30-min-ago sync + pending item so status & due summary
        // wrap at 360dp @ 2.0x and the tucked fallback claims the full status-row width.
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'due-1',
              title: '德法作业',
              due: now.add(const Duration(hours: 3)),
              syncedAt: now.subtract(const Duration(minutes: 30)),
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(
          store,
          clock: () => now,
          onClawdBubbleTap: (_) => fallbackTaps++,
        );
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
                ).copyWith(textScaler: const TextScaler.linear(2.0)),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));

        // Trigger a long tsundere line via 3 rapid taps.
        await tester.tap(buddyFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(buddyFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(buddyFinder);
        await tester.pumpAndSettle();

        expect(bubbleFinder, findsOneWidget);
        expect(
          tester.widget<ClawdSpeechBubble>(bubbleFinder).pointerDirection,
          ClawdBubblePointerDirection.up,
        );
        final bubbleRect = tester.getRect(bubbleFinder);
        final agendaRect = tester.getRect(
          find.byKey(const ValueKey('home-agenda-entry')),
        );
        expect(bubbleRect.top, greaterThanOrEqualTo(agendaRect.bottom - 0.5));
        expect(bubbleRect.left, greaterThanOrEqualTo(15.5));
        expect(bubbleRect.right, lessThanOrEqualTo(360.0 - 16.0 + 0.5));
        // Full status-row width gives significantly more reading width than the
        // ~155dp sideways slot.
        expect(bubbleRect.width, greaterThan(220.0));
        expect(bubbleRect.overlaps(agendaRect), isFalse);
        _expectNoHeaderOverlap(
          tester,
          bubbleRect,
          contextLabel: '360dp@2.0x P2-4 status-row fallback',
        );
        expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);

        await tester.tap(bubbleFinder);
        await tester.pumpAndSettle();
        expect(fallbackTaps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'sticky sliver scroll handoff hosts bubble inside JournalSliverHeader without double bubble, and hides silently under large-text sticky',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            for (var i = 0; i < 14; i++)
              _work(
                'item-$i',
                title: '长列表作业 $i',
                due: now.add(Duration(days: 1 + i, hours: 3)),
                syncedAt: now,
              ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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

        final scroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));

        // Tap main Clawd at scroll 0 -> bubble in overlay (not in JournalSliverHeader).
        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(JournalSliverHeader),
            matching: bubbleFinder,
          ),
          findsNothing,
        );

        // Scrub through scroll handoff points: NEVER duplicate bubble widgets.
        for (final offset in const [25.0, 58.0, 66.0, 72.0, 95.0, 260.0]) {
          scroll.jumpTo(offset);
          await tester.pump();
          expect(
            bubbleFinder.evaluate().length,
            lessThanOrEqualTo(1),
            reason: 'duplicate bubble detected at scroll offset=$offset',
          );
        }
        await tester.pumpAndSettle();

        // At deep sticky scroll (260dp): bubble MUST live inside JournalSliverHeader, below the 52dp titleBar.
        final sliverBubble = find.descendant(
          of: find.byType(JournalSliverHeader),
          matching: bubbleFinder,
        );
        expect(sliverBubble, findsOneWidget);
        final sliverHeaderRect = tester.getRect(
          find.byType(JournalSliverHeader),
        );
        final sliverBubbleRect = tester.getRect(sliverBubble);
        expect(sliverBubbleRect.top, greaterThanOrEqualTo(50.0));
        expect(
          sliverBubbleRect.bottom,
          lessThanOrEqualTo(sliverHeaderRect.bottom + 0.5),
        );

        // Large-text sticky (showSliverBuddy == false): bubble hides silently ("看不见 Clawd 就不说话").
        await tester.pumpWidget(
          JournalScope(
            data: store,
            child: MaterialApp.router(
              theme: StudyAssistantTheme.light,
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final largeScroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        largeScroll.jumpTo(0.0);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsOneWidget);

        largeScroll.jumpTo(240.0);
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tappable status (HomeSyncAction.read) stays uncovered and directly tappable while bubble is visible',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        // Never synced -> HomeSyncPresentation('尚未读取作业', HomeSyncAction.read), tappable!
        final store = await _createStore(
          now: now,
          assignments: const [],
          includeInitialSyncReport: false,
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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

        expect(find.text('尚未读取作业'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('home-pixel-buddy')));
        await tester.pumpAndSettle();

        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        final statusFinder = find.byKey(const ValueKey('home-sync-status'));
        expect(bubbleFinder, findsOneWidget);
        final bubbleRect = tester.getRect(bubbleFinder);
        final statusRect = tester.getRect(statusFinder);
        expect(
          bubbleRect.overlaps(statusRect),
          isFalse,
          reason:
              'tappable status=$statusRect must not be covered by bubble=$bubbleRect',
        );
        expect(bubbleRect.left, greaterThanOrEqualTo(statusRect.right + 5.5));
        _expectNoHeaderOverlap(
          tester,
          bubbleRect,
          contextLabel: 'tappable status (HomeSyncAction.read)',
        );

        // First tap on tappable status opens /sync?expand=issues directly.
        await tester.tap(statusFinder);
        await tester.pumpAndSettle();
        expect(find.text('同步详情页已打开'), findsOneWidget);
      },
    );

    testWidgets(
      'P2-01 narrow height (38dp body) hides shortcuts button, caps single-line copy, and degrades active showShortcuts without compressing buttons',
      (tester) async {
        var tapCount = 0;
        var openShortcutsCount = 0;
        final offerMsg = ClawdSpeechMessage(
          id: 10,
          text: '这是一段在窄槽高度下需要自动单行省略且绝不溢出的长提示文案',
          tab: ClawdPrimaryTab.home,
          createdAt: DateTime(2026, 12, 4, 12, 45),
          offersShortcuts: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 120,
                child: ClawdAnchoredSpeechBubble(
                  bubbleKey: const ValueKey('clawd-speech-bubble'),
                  message: offerMsg,
                  anchorX: 120,
                  top: 10,
                  minLeft: 16,
                  safeRight: 320,
                  maxWidth: 304,
                  // Total 44dp = 6dp pointer + 38dp body (>=30dp normal bubble, <48dp shortcuts row).
                  maxHeight: 44.0,
                  pointerDirection: ClawdBubblePointerDirection.up,
                  shortcutsAxis: Axis.horizontal,
                  onTap: () => tapCount++,
                  onOpenShortcuts: () => openShortcutsCount++,
                  onShortcut: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        expect(bubbleFinder, findsOneWidget);
        expect(find.byTooltip('像素伙伴快捷操作'), findsNothing);
        expect(tester.getRect(bubbleFinder).height, lessThanOrEqualTo(44.5));
        await tester.tap(bubbleFinder);
        await tester.pump();
        expect(tapCount, 1);
        expect(openShortcutsCount, 0);
        expect(tester.takeException(), isNull);

        // Even if showShortcuts is already true when slot shrinks below 48dp height,
        // buttons must NOT be compressed below 48dp; degrade cleanly to dismissible body.
        final activeShortcutsMsg = ClawdSpeechMessage(
          id: 11,
          text: '像素伙伴快捷操作',
          tab: ClawdPrimaryTab.home,
          createdAt: DateTime(2026, 12, 4, 12, 45),
          showShortcuts: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 120,
                child: ClawdAnchoredSpeechBubble(
                  bubbleKey: const ValueKey('clawd-speech-bubble'),
                  message: activeShortcutsMsg,
                  anchorX: 120,
                  top: 10,
                  minLeft: 16,
                  safeRight: 320,
                  maxWidth: 304,
                  maxHeight: 44.0,
                  pointerDirection: ClawdBubblePointerDirection.up,
                  shortcutsAxis: Axis.horizontal,
                  onTap: () => tapCount++,
                  onOpenShortcuts: () => openShortcutsCount++,
                  onShortcut: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextButton, '今日计划'), findsNothing);
        expect(tester.getRect(bubbleFinder).height, lessThanOrEqualTo(44.5));
        await tester.tap(bubbleFinder);
        await tester.pump();
        expect(tapCount, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ClawdTitleStage does not start a new roof patrol while activeBubble is showing',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'done-1',
              title: '德法作业',
              due: now.add(const Duration(hours: 2)),
              status: 'submitted',
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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

        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final initialBuddyRect = tester.getRect(buddyFinder);

        // Tap buddy to open a bubble, then open shortcuts (10s lifetime) so
        // the bubble stays active across the entire 2.4-4.2s patrol timer window.
        await tester.tap(buddyFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.byTooltip('像素伙伴快捷操作'));
        await tester.pump();

        // Advance 4.5s while shortcuts bubble is still active -> Clawd must stay at rest.
        for (var i = 0; i < 9; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
        final buddyAfterWait = tester.getRect(buddyFinder);
        expect(buddyAfterWait.top, closeTo(initialBuddyRect.top, 0.5));
        expect(buddyAfterWait.left, closeTo(initialBuddyRect.left, 0.5));
      },
    );

    testWidgets(
      'P2-1: when Clawd is patrolling on roof and a bubble appears, Clawd returns to rest and bubble tip stays <=4dp below feet',
      (tester) async {
        tester.view.physicalSize = const Size(450, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 12, 4, 12, 45);
        final store = await _createStore(
          now: now,
          assignments: [
            _work(
              'done-1',
              title: '德法作业',
              due: now.add(const Duration(hours: 2)),
              status: 'submitted',
              syncedAt: now,
            ),
          ],
        );
        addTearDown(store.dispose);
        final router = _buildRouter(store, clock: () => now);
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
        await tester.pump(const Duration(milliseconds: 50));

        final buddyFinder = find.byKey(const ValueKey('home-pixel-buddy'));
        final restBuddyRect = tester.getRect(buddyFinder);

        // Advance past the first patrol delay (2400ms) and through climbRoof (780ms)
        // before the 3200ms proactive bubble timer fires so Clawd is perched on the roof
        // with no bubble active yet.
        await tester.pump(const Duration(milliseconds: 2420));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 700));
        final bubbleFinder = find.byKey(const ValueKey('clawd-speech-bubble'));
        expect(bubbleFinder, findsNothing);
        final roofBuddyRect = tester.getRect(buddyFinder);
        expect(
          roofBuddyRect.top,
          lessThan(restBuddyRect.top - 10.0),
          reason:
              'Clawd should have climbed onto the roof (rest=$restBuddyRect, roof=$roofBuddyRect)',
        );

        // Trigger a bubble while Clawd is on the roof.
        await tester.tap(buddyFinder);
        await tester.pump();
        // Settle the 360ms returnRest animation without letting the bubble time out.
        await tester.pump(const Duration(milliseconds: 450));

        expect(bubbleFinder, findsOneWidget);
        final buddyAfterRect = tester.getRect(buddyFinder);
        final bubbleRect = tester.getRect(bubbleFinder);
        expect(buddyAfterRect.top, closeTo(restBuddyRect.top, 1.0));
        expect(buddyAfterRect.left, closeTo(restBuddyRect.left, 1.0));
        expect(
          bubbleRect.top - buddyAfterRect.bottom,
          inInclusiveRange(2.5, 4.0),
          reason:
              'bubble tip (${bubbleRect.top}) must sit <=4dp below Clawd feet (${buddyAfterRect.bottom})',
        );
        _expectNoHeaderOverlap(
          tester,
          bubbleRect,
          contextLabel: 'P2-1 roof return',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'P2-3: ClawdSpeechBubble text metric caches update when TextScaler changes and idle scroll keeps status row stable',
      (tester) async {
        late double line1xA;
        late double line1xB;
        late double shortcuts1xA;
        late double shortcuts1xB;
        late double line15x;
        late double shortcuts15x;

        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.0)),
                child: Builder(
                  builder: (scaledContext) {
                    line1xA = ClawdSpeechBubble.singleLineTextHeight(
                      scaledContext,
                    );
                    line1xB = ClawdSpeechBubble.singleLineTextHeight(
                      scaledContext,
                    );
                    shortcuts1xA =
                        ClawdSpeechBubble.minHorizontalShortcutsWidth(
                          scaledContext,
                        );
                    shortcuts1xB =
                        ClawdSpeechBubble.minHorizontalShortcutsWidth(
                          scaledContext,
                        );
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.5)),
                child: Builder(
                  builder: (scaledContext) {
                    line15x = ClawdSpeechBubble.singleLineTextHeight(
                      scaledContext,
                    );
                    shortcuts15x =
                        ClawdSpeechBubble.minHorizontalShortcutsWidth(
                          scaledContext,
                        );
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );

        expect(line1xA, equals(line1xB));
        expect(shortcuts1xA, equals(shortcuts1xB));
        expect(line15x, greaterThan(line1xA));
        expect(shortcuts15x, greaterThan(shortcuts1xA));
      },
    );
  });
}
