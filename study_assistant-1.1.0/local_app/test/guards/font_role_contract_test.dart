import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/display_settings_screen.dart';
import 'package:study_assistant_mobile/src/features/login_screen.dart';
import 'package:study_assistant_mobile/src/features/profile_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/main.dart';

import '../support/test_assembler.dart';

class _Session extends SecureSessionStore {}

class _AuthSession extends DelegatingSessionAuthActions {
  _AuthSession(super.base, {this.authenticated = false});
  bool authenticated;

  @override
  bool get isAuthenticated => authenticated;
}

class _NoAutoSync extends DelegatingSyncStatusFeed {
  _NoAutoSync(super.base);

  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

TestJournalScope _buildScope({bool authenticated = false}) {
  final controllers = JournalTestHarness.createControllers(
    sessionStore: _Session(),
    notificationService: FakeNotificationService(),
    widgetSnapshotService: FakeWidgetSnapshotService(),
  );
  return TestJournalScope.fromControllers(
    controllers,
    session: (base) => _AuthSession(base, authenticated: authenticated),
    sync: _NoAutoSync.new,
  );
}

TextStyle _renderedStyle(WidgetTester tester, Finder textFinder) {
  final richText = tester.widget<RichText>(
    find.descendant(of: textFinder, matching: find.byType(RichText)).first,
  );
  return richText.text.style ?? const TextStyle();
}

bool _wrongRole({required bool title, required TextStyle style}) {
  if (title) {
    return style.fontFamily != Journal.titleFamily ||
        style.fontWeight != FontWeight.w400;
  }
  return style.fontFamily != Journal.bodyFamily;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('main page headings and UI copy use WenKai across the app', (
    tester,
  ) async {
    expect(Journal.titleFamily, 'LXGW WenKai Screen');
    expect(Journal.bodyFamily, 'LXGW WenKai Screen');
    await initializeDateFormatting('zh_CN');
    TestStorageSeeder.autoSyncDisabled();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = _buildScope();
    addTearDown(scope.dispose);
    final now = DateTime(2026, 11, 18, 10);

    final pages = <({String title, Widget child})>[
      (title: '课业手记', child: const AssignmentListScreen()),
      (title: '课业日历', child: CalendarScreen(clock: () => now)),
      (title: '课业统计', child: StatsScreen(clock: () => now)),
      (title: '我的手记', child: const ProfileScreen()),
    ];

    for (final page in pages) {
      await tester.pumpWidget(
        JournalScope(
          data: scope,
          child: MaterialApp(
            theme: StudyAssistantTheme.light,
            home: Scaffold(body: page.child),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final titleStyle = _renderedStyle(tester, find.text(page.title));
      expect(
        titleStyle.fontFamily,
        Journal.titleFamily,
        reason: '${page.title} title family',
      );
      expect(
        titleStyle.fontWeight,
        Journal.tabTitle.fontWeight,
        reason: '${page.title} title weight',
      );
      expect(
        titleStyle.fontSize,
        Journal.tabTitle.fontSize,
        reason: '${page.title} title size',
      );
      expect(
        titleStyle.height,
        Journal.tabTitle.height,
        reason: '${page.title} title height',
      );
    }

    await tester.pumpWidget(
      JournalScope(
        data: scope,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: const Scaffold(body: ProfileScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      _renderedStyle(tester, find.text('外观与交互')).fontFamily,
      Journal.bodyFamily,
    );
  });

  testWidgets('settings, inputs, dialogs and floating navigation use WenKai', (
    tester,
  ) async {
    TestStorageSeeder.autoSyncDisabled();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope = _buildScope();
    addTearDown(scope.dispose);

    await tester.pumpWidget(
      JournalScope(
        data: scope,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: const DisplaySettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['首页显示', '紧凑密度']) {
      expect(
        _renderedStyle(tester, find.text(label)).fontFamily,
        Journal.bodyFamily,
        reason: label,
      );
    }

    await tester.pumpWidget(
      JournalScope(
        data: scope,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: const LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final inputs = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(inputs, isNotEmpty);
    for (final input in inputs) {
      expect(input.style.fontFamily, Journal.bodyFamily);
    }

    await tester.pumpWidget(
      JournalScope(
        data: scope,
        child: MaterialApp(
          theme: StudyAssistantTheme.light,
          home: const Scaffold(body: ProfileScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('关于我们'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('关于我们'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于我们'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-about-dialog')), findsOneWidget);
    expect(
      _renderedStyle(tester, find.text('学习通课业手记')).fontFamily,
      Journal.bodyFamily,
    );

    final router = GoRouter(
      initialLocation: '/assignments',
      routes: [
        ShellRoute(
          builder: (_, __, child) => AppShell(scope: scope, child: child),
          routes: [
            GoRoute(
              path: '/assignments',
              builder: (_, __) => const AssignmentListScreen(),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      JournalScope(
        data: scope,
        child: MaterialApp.router(
          theme: StudyAssistantTheme.light,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['首页', '日历', '统计', '我的']) {
      expect(
        _renderedStyle(tester, find.text(label)).fontFamily,
        Journal.bodyFamily,
        reason: 'bottom navigation $label',
      );
    }
  });

  testWidgets(
    'StudyAssistantApp applies the font choice to tabs, nav bar and menus',
    (tester) async {
      await initializeDateFormatting('zh_CN');
      TestStorageSeeder.autoSyncDisabled();
      tester.binding.platformDispatcher.defaultRouteNameTestValue =
          '/assignments';
      addTearDown(
        tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
      );
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scope = _buildScope(authenticated: true);
      addTearDown(scope.dispose);

      await tester.pumpWidget(
        StudyAssistantApp(
          scope: scope,
          notificationService: FakeNotificationService(),
        ),
      );
      await tester.pumpAndSettle();

      TextStyle rendered(String text) =>
          _renderedStyle(tester, find.text(text));
      TextStyle sizeWeightHeight(TextStyle style) => TextStyle(
        fontSize: style.fontSize,
        fontWeight: style.fontWeight,
        height: style.height,
      );
      Future<TextStyle> openMoreMenuAndRead() async {
        await tester.tap(find.byTooltip('更多'));
        await tester.pumpAndSettle();
        final label = find.text('同步详情');
        expect(label, findsOneWidget);
        final style = _renderedStyle(tester, label);
        // Dismiss through the barrier so the next tap starts from a clean page.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(label, findsNothing);
        return style;
      }

      final wenkaiTitle = rendered('课业手记');
      final wenkaiNav = rendered('日历');
      final wenkaiMenu = await openMoreMenuAndRead();
      expect(wenkaiTitle.fontFamily, 'LXGW WenKai Screen');
      expect(wenkaiNav.fontFamily, 'LXGW WenKai Screen');
      expect(wenkaiMenu.fontFamily, 'LXGW WenKai Screen');

      final error = await scope.display.saveDisplay(
        scope.display.display.copyWith(fontChoice: FontChoice.system),
      );
      expect(error, isNull);
      await tester.pumpAndSettle();

      final systemTitle = rendered('课业手记');
      final systemNav = rendered('日历');
      final systemMenu = await openMoreMenuAndRead();
      expect(systemTitle.fontFamily, isNot('LXGW WenKai Screen'));
      expect(systemNav.fontFamily, isNot('LXGW WenKai Screen'));
      expect(systemMenu.fontFamily, isNot('LXGW WenKai Screen'));
      expect(sizeWeightHeight(systemTitle), sizeWeightHeight(wenkaiTitle));
      expect(sizeWeightHeight(systemNav), sizeWeightHeight(wenkaiNav));
      expect(sizeWeightHeight(systemMenu), sizeWeightHeight(wenkaiMenu));

      await scope.display.saveDisplay(
        scope.display.display.copyWith(fontChoice: FontChoice.wenkai),
      );
      await tester.pumpAndSettle();
      expect(rendered('课业手记').fontFamily, 'LXGW WenKai Screen');
      expect(rendered('日历').fontFamily, 'LXGW WenKai Screen');
      expect((await openMoreMenuAndRead()).fontFamily, 'LXGW WenKai Screen');
    },
  );

  testWidgets('font role contract rejects bold headlines and sans body text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: StudyAssistantTheme.light,
        home: const Scaffold(
          body: Column(
            children: [
              Text(
                '错误标题',
                style: TextStyle(
                  fontFamily: Journal.titleFamily,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text('错误正文', style: TextStyle(fontFamily: 'sans-serif')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      _wrongRole(title: true, style: _renderedStyle(tester, find.text('错误标题'))),
      isTrue,
    );
    expect(
      _wrongRole(
        title: false,
        style: _renderedStyle(tester, find.text('错误正文')),
      ),
      isTrue,
    );
  });

  test('WenKai role styles are unchanged by the font choice plumbing', () {
    // The shipped look must not move: every role handed out by the default
    // palette equals the original `Journal.<role>.copyWith(color)`.
    const palette = JournalPalette.light;
    expect(palette.fontChoice, FontChoice.wenkai);
    expect(palette.display, Journal.display.copyWith(color: palette.ink));
    expect(palette.tabTitle, Journal.tabTitle.copyWith(color: palette.ink));
    expect(palette.pageTitle, Journal.pageTitle.copyWith(color: palette.ink));
    expect(
      palette.dayHeading,
      Journal.dayHeading.copyWith(color: palette.muted),
    );
    expect(palette.section, Journal.section.copyWith(color: palette.ink));
    expect(palette.entryTitle, Journal.entryTitle.copyWith(color: palette.ink));
    expect(palette.metadata, Journal.metadata.copyWith(color: palette.muted));
    expect(palette.time, Journal.time.copyWith(color: palette.ink));
    expect(palette.statHero, Journal.statHero.copyWith(color: palette.ink));
    expect(palette.pillLabel, Journal.pillLabel.copyWith(color: palette.ink));
    expect(
      JournalPalette.dark.tabTitle,
      Journal.tabTitle.copyWith(color: JournalPalette.dark.ink),
    );

    // The default theme is the same instance the shell built before.
    expect(
      StudyAssistantTheme.light,
      same(StudyAssistantTheme.forFont(FontChoice.wenkai, Brightness.light)),
    );
    expect(
      StudyAssistantTheme.light.textTheme.bodyMedium?.fontFamily,
      Journal.bodyFamily,
    );
    expect(
      StudyAssistantTheme.dark.textTheme.bodyMedium?.fontFamily,
      Journal.bodyFamily,
    );
  });

  testWidgets('system font choice swaps only the family of home text roles', (
    tester,
  ) async {
    await initializeDateFormatting('zh_CN');
    TestStorageSeeder.autoSyncDisabled();
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Compare the same role resolved from both palettes: only the family and
    // its fallback may differ.
    List<Object?> comparable(TextStyle style) => [
      style.fontSize,
      style.fontWeight?.value,
      style.height,
      style.color?.toARGB32(),
      style.letterSpacing,
      style.fontFeatures?.length,
    ];

    for (final choice in FontChoice.values) {
      final palette = JournalPalette.light.copyWith(fontChoice: choice);
      expect(palette.tabTitle.fontFamily, Journal.familyFor(choice));
      expect(palette.entryTitle.fontFamily, Journal.familyFor(choice));
      expect(
        comparable(palette.tabTitle),
        comparable(JournalPalette.light.tabTitle),
        reason: '${choice.name} tab title keeps size, weight and height',
      );
      expect(
        comparable(palette.entryTitle),
        comparable(JournalPalette.light.entryTitle),
        reason: '${choice.name} entry title keeps size, weight and height',
      );
    }

    // A real screen: every rendered text (title and body) switches family
    // while size, weight and height stay exactly as under WenKai.
    Future<Map<String, TextStyle>> renderHome(FontChoice choice) async {
      final scope = _buildScope();
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        JournalScope(
          data: scope,
          child: MaterialApp(
            theme: StudyAssistantTheme.forFont(choice, Brightness.light),
            home: const Scaffold(body: AssignmentListScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final styles = <String, TextStyle>{};
      for (final element in find.byType(Text).evaluate()) {
        final widget = element.widget as Text;
        final text = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        if (text.trim().isEmpty) continue;
        styles.putIfAbsent(text, () => _renderedStyle(tester, find.text(text)));
      }
      expect(styles, isNotEmpty);
      return styles;
    }

    final wenkaiStyles = await renderHome(FontChoice.wenkai);
    final systemStyles = await renderHome(FontChoice.system);
    expect(systemStyles.keys, contains('课业手记'));
    for (final entry in systemStyles.entries) {
      expect(
        entry.value.fontFamily,
        isNot('LXGW WenKai Screen'),
        reason: '"${entry.key}" renders without WenKai under system font',
      );
      final wenkai = wenkaiStyles[entry.key];
      expect(wenkai, isNotNull, reason: '"${entry.key}" exists under WenKai');
      expect(wenkai!.fontFamily, 'LXGW WenKai Screen');
      expect(
        comparable(entry.value),
        comparable(wenkai),
        reason: '"${entry.key}" keeps size, weight and height',
      );
    }
    final systemTitle = systemStyles['课业手记']!;
    expect(systemTitle.fontFamily, isNot('LXGW WenKai Screen'));
    expect(systemTitle.fontSize, Journal.tabTitle.fontSize);
    expect(systemTitle.fontWeight, Journal.tabTitle.fontWeight);
  });
}
