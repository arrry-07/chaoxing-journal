import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:journal_core/journal_core.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/app/app_shell.dart';
import 'package:study_assistant_mobile/src/demo/demo_data_catalog.dart';
import 'package:study_assistant_mobile/src/features/debug/component_gallery_screen.dart';
import 'package:study_assistant_mobile/src/navigation/app_router.dart';

import '../support/golden_font_loader.dart';

/// Deterministic component-gallery baselines (`393x852 @ 2.0x`, `TZ=UTC`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Component gallery route gating & timezone guard', () {
    test(
      'UTC timezone guard rejects non-UTC offsets, explicit non-UTC TZ values, and unset-TZ DST hosts',
      () {
        expect(
          checkGoldenUtcTimezone(
            timeZoneOffset: Duration.zero,
            timeZoneName: 'UTC',
            fixtureTimeZoneOffset: Duration.zero,
            januaryTimeZoneOffset: Duration.zero,
            julyTimeZoneOffset: Duration.zero,
            tzEnv: 'UTC',
            isWindows: false,
          ),
          isNull,
        );
        expect(
          checkGoldenUtcTimezone(
            timeZoneOffset: Duration.zero,
            timeZoneName: 'UTC',
            fixtureTimeZoneOffset: Duration.zero,
            januaryTimeZoneOffset: Duration.zero,
            julyTimeZoneOffset: Duration.zero,
            tzEnv: '',
            isWindows: false,
          ),
          isNull,
        );
        // Explicit TZ=UTC on Windows is allowed even when UCRT adds host DST to Oct 15.
        expect(
          checkGoldenUtcTimezone(
            timeZoneOffset: Duration.zero,
            timeZoneName: 'PST',
            fixtureTimeZoneOffset: const Duration(hours: 1),
            januaryTimeZoneOffset: Duration.zero,
            julyTimeZoneOffset: const Duration(hours: 1),
            tzEnv: 'UTC',
            isWindows: true,
          ),
          isNull,
        );

        final nonZeroFailure = checkGoldenUtcTimezone(
          timeZoneOffset: const Duration(hours: -8),
          timeZoneName: 'PST',
          fixtureTimeZoneOffset: const Duration(hours: -7),
          januaryTimeZoneOffset: const Duration(hours: -8),
          julyTimeZoneOffset: const Duration(hours: -7),
          tzEnv: '',
          isWindows: true,
        );
        expect(nonZeroFailure, isNotNull);
        expect(nonZeroFailure!.split('\n').first, contains('TZ=UTC'));
        expect(nonZeroFailure, contains('-08:00'));

        final explicitTzFailure = checkGoldenUtcTimezone(
          timeZoneOffset: Duration.zero,
          timeZoneName: 'CST',
          fixtureTimeZoneOffset: Duration.zero,
          januaryTimeZoneOffset: Duration.zero,
          julyTimeZoneOffset: Duration.zero,
          tzEnv: 'Asia/Shanghai',
          isWindows: true,
        );
        expect(explicitTzFailure, isNotNull);
        expect(explicitTzFailure!.split('\n').first, contains('TZ=UTC'));
        expect(explicitTzFailure, contains('Asia/Shanghai'));

        // Winter Europe/London host with unset TZ: now is +00:00 but fixture
        // 2026-10-15T06:30Z shifts to BST (+01:00). Must fail fast.
        final winterLondonFailure = checkGoldenUtcTimezone(
          timeZoneOffset: Duration.zero,
          timeZoneName: 'GMT',
          fixtureTimeZoneOffset: const Duration(hours: 1),
          januaryTimeZoneOffset: Duration.zero,
          julyTimeZoneOffset: const Duration(hours: 1),
          tzEnv: '',
          isWindows: false,
        );
        expect(winterLondonFailure, isNotNull);
        expect(winterLondonFailure!.split('\n').first, contains('TZ=UTC'));
        expect(
          winterLondonFailure,
          contains('2026-10-15T06:30Z offset: +01:00'),
        );
      },
    );

    test('debug gallery route is enabled only in debug or demo builds', () {
      expect(
        isDebugGalleryRouteEnabled(debugMode: false, demoMode: false),
        isFalse,
      );
      expect(
        isDebugGalleryRouteEnabled(debugMode: true, demoMode: false),
        isTrue,
      );
      expect(
        isDebugGalleryRouteEnabled(debugMode: false, demoMode: true),
        isTrue,
      );
      expect(
        isDebugGalleryRouteEnabled(debugMode: true, demoMode: true),
        isTrue,
      );
    });
  });

  group('Component gallery baselines (2 light/dark goldens)', () {
    setUpAll(() async {
      ensureGoldenUtcTimezone();
      await loadGoldenFonts();
    });

    for (final mode in const <JournalThemeMode>[
      JournalThemeMode.light,
      JournalThemeMode.dark,
    ]) {
      final suffix = mode == JournalThemeMode.light ? 'light' : 'dark';
      final brightness = mode == JournalThemeMode.light
          ? Brightness.light
          : Brightness.dark;
      testWidgets('component_gallery ($suffix)', tags: <String>['golden'], (
        tester,
      ) async {
        configureGoldenViewport(tester, brightness: brightness);

        final demo = await assembleDemoAppContext(
          DemoScenario.componentTokensAndStates,
          themeModeOverride: mode,
        );
        try {
          await tester.pumpWidget(
            StudyAssistantApp(
              assignmentStore: demo.assignmentStore,
              notificationService: demo.notificationService,
              campusStore: demo.campusStore,
              updateController: demo.updateController,
              clock: () => demo.scenario.clockNow,
              permissionSettingsService: demo.permissionSettingsService,
              backupService: demo.backupService,
              updateService: demo.updateService,
              externalLinkService: demo.externalLinkService,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          final router = GoRouter.of(tester.element(find.byType(AppShell)));
          router.go('/debug/gallery');
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump(const Duration(milliseconds: 150));

          expect(tester.takeException(), isNull);
          expect(find.byType(ComponentGalleryScreen), findsOneWidget);

          await expectLater(
            find.byType(StudyAssistantApp),
            matchesGoldenFile('gallery/component_gallery_$suffix.png'),
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          demo.dispose();
        }
      });
    }
  });
}
