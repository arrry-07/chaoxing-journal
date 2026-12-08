import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/journal.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/src/features/assignment_detail_screen.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/login_screen.dart';
import 'package:study_assistant_mobile/src/features/widgets/journal_floating_nav_bar.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import '../support/test_assembler.dart';

void main() {
  setUp(() => TestStorageSeeder.empty());

  Future<_RouterTestHandle> launch(
    WidgetTester tester,
    String location, {
    bool authenticated = false,
  }) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = location;
    addTearDown(
      tester.binding.platformDispatcher.clearDefaultRouteNameTestValue,
    );
    final store = _RouterTestHandle(authenticated: authenticated);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      StudyAssistantApp(
        scope: store.scope,
        notificationService: LocalNotificationService(),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> login(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).at(0), 'synthetic-student');
    await tester.enterText(find.byType(TextField).at(1), 'synthetic-password');
    await tester.pump();
    // Agreement defaults to unchecked after F07. Keep this helper compatible
    // while the independently owned login screen is being updated.
    final checkbox = find.byType(Checkbox);
    if (checkbox.evaluate().isNotEmpty &&
        tester.widget<Checkbox>(checkbox).value != true) {
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pump();
    }
    final button = find.text('登录学习通');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('real app router retains incoming assignment through login', (
    tester,
  ) async {
    await launch(tester, 'studyassistant:///assignments/cx%3Awork%3A1%3A2%3A3');
    expect(find.byType(LoginScreen), findsOneWidget);
    await login(tester);
    expect(find.byType(AssignmentDetailScreen), findsOneWidget);
    expect(
      tester
          .widget<AssignmentDetailScreen>(find.byType(AssignmentDetailScreen))
          .assignmentId,
      'cx:work:1:2:3',
    );
  });

  testWidgets('real app router refuses external login return target', (
    tester,
  ) async {
    await launch(
      tester,
      '/login?from=https%3A%2F%2Fevil.example%2Fassignments%2F3',
    );
    await login(tester);
    expect(find.byType(AssignmentListScreen), findsOneWidget);
  });

  testWidgets('ordinary login goes to assignment home', (tester) async {
    await launch(tester, '/login');
    await login(tester);
    expect(find.byType(AssignmentListScreen), findsOneWidget);
  });

  testWidgets(
    'malformed encoded internal login target falls back without crashing',
    (tester) async {
      await launch(tester, '/login?from=%2Fassignments%2F%25FF');
      expect(tester.takeException(), isNull);
      await login(tester);
      expect(find.byType(AssignmentListScreen), findsOneWidget);
    },
  );

  testWidgets('mounted home follows system and respects saved theme overrides', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    final store = await launch(tester, '/assignments', authenticated: true);

    Color? homeHeadingColor() =>
        tester.widget<Text>(find.text('课业手记')).style?.color;
    // Override 1: home top bar exposes sound toggle instead of theme toggle.
    expect(find.byKey(const ValueKey('home-theme-toggle')), findsNothing);
    final soundToggle = find.byKey(const ValueKey('home-sound-toggle'));
    expect(soundToggle, findsOneWidget);
    expect(Journal.of(tester.element(soundToggle)).primaryFill, Journal.slate);

    await store.saveDisplay(
      store.display.copyWith(themeMode: JournalThemeMode.dark),
    );
    await tester.pump();
    // Mid-transition lerp must interpolate cleanly without TextStyle assertions.
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(homeHeadingColor(), JournalPalette.dark.ink);
    expect(
      Theme.of(tester.element(soundToggle)).scaffoldBackgroundColor,
      JournalPalette.dark.paper,
    );
    expect(
      Journal.of(tester.element(soundToggle)).primaryFill,
      const Color(0xFFE56B55),
    );
    await store.saveDisplay(
      store.display.copyWith(themeMode: JournalThemeMode.light),
    );
    await tester.pumpAndSettle();
    expect(homeHeadingColor(), Journal.ink);
    await store.saveDisplay(
      store.display.copyWith(themeMode: JournalThemeMode.system),
    );
    await tester.pumpAndSettle();
    expect(store.display.themeMode, JournalThemeMode.system);
    expect(homeHeadingColor(), Journal.ink);
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(homeHeadingColor(), JournalPalette.dark.ink);

    await store.saveDisplay(
      store.display.copyWith(themeMode: JournalThemeMode.light),
    );
    await tester.pumpAndSettle();
    expect(homeHeadingColor(), Journal.ink);

    await store.saveDisplay(
      store.display.copyWith(themeMode: JournalThemeMode.dark),
    );
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(homeHeadingColor(), JournalPalette.dark.ink);
    final prefs = await SharedPreferences.getInstance();
    expect(
      DisplayPreferences.decode(
        prefs.getString('display_preferences_v1'),
      ).themeMode,
      JournalThemeMode.dark,
    );

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(
      Journal.of(tester.element(find.text('检查更新'))).primaryFill,
      JournalPalette.dark.primaryFill,
    );
  });

  for (final location in ['/courses', '/records', '/help']) {
    testWidgets('secondary subpage $location hides floating navigation bar', (
      tester,
    ) async {
      await launch(tester, location, authenticated: true);
      expect(find.byType(JournalFloatingNavBar), findsNothing);
    });
  }

  testWidgets(
    'profile root route displays floating navigation bar at index 3',
    (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await launch(tester, '/assignments', authenticated: true);
      final homeHeight = tester
          .getRect(find.byType(JournalFloatingNavBar))
          .height;
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final nav = tester.widget<JournalFloatingNavBar>(
        find.byType(JournalFloatingNavBar),
      );
      expect(nav.selectedIndex, 3);
      expect(
        tester.getRect(find.byType(JournalFloatingNavBar)).height,
        homeHeight,
      );
    },
  );
}

class _AuthSignal extends ChangeNotifier {
  void trigger() => notifyListeners();
}

class _RouterSession extends DelegatingSessionAuthActions {
  _RouterSession(super.base, {required this.authenticated});

  bool authenticated;
  final _auth = _AuthSignal();

  @override
  Listenable get authListenable => _auth;

  @override
  bool get isAuthenticated => authenticated;

  @override
  Future<void> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) async {
    if (!agreementAccepted) return;
    authenticated = true;
    _auth.trigger();
  }

  void dispose() => _auth.dispose();
}

class _RouterSync extends DelegatingSyncStatusFeed {
  _RouterSync(super.base);

  @override
  Future<bool> runDueAutoSync({DateTime? now}) async => false;
}

class _RouterHome extends DelegatingHomeCourseworkFeed {
  _RouterHome(super.base);

  @override
  Assignment? findAssignment(String id) => Assignment(
    id: id,
    courseName: '合成课程',
    title: '合成作业',
    deadlineAt: null,
    requirementsText: '',
    status: 'pending',
    lastSyncedAt: DateTime.utc(2026),
  );
}

class _RouterTestHandle {
  _RouterTestHandle({required bool authenticated})
    : controllers = JournalTestHarness.createControllers(
        sessionStore: SecureSessionStore(),
        notificationService: LocalNotificationService(),
        widgetSnapshotService: FakeWidgetSnapshotService(),
      ) {
    _session = _RouterSession(
      controllers.session,
      authenticated: authenticated,
    );
    scope = TestJournalScope(
      base: controllers,
      session: _session,
      sync: _RouterSync(controllers.sync),
      home: _RouterHome(controllers.home),
    );
  }

  final JournalControllers controllers;
  late final _RouterSession _session;
  late final TestJournalScope scope;

  DisplayPreferences get display => controllers.display.display;
  Future<String?> saveDisplay(DisplayPreferences next) =>
      controllers.display.saveDisplay(next);

  void dispose() {
    _session.dispose();
    controllers.dispose();
  }
}
