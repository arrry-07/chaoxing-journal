@Tags(<String>['golden'])
library;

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

  setUpAll(() async {
    ensureGoldenUtcTimezone();
    await loadGoldenFonts();
  });

  group('Component gallery route gating & baselines', () {
    test(
      'UTC timezone guard rejects non-UTC offsets and explicit non-UTC TZ values',
      () {
        expect(
          checkGoldenUtcTimezone(
            timeZoneOffset: Duration.zero,
            timeZoneName: 'UTC',
            tzEnv: 'UTC',
          ),
          isNull,
        );
        expect(
          checkGoldenUtcTimezone(
            timeZoneOffset: Duration.zero,
            timeZoneName: 'UTC',
            tzEnv: '',
          ),
          isNull,
        );

        final nonZeroFailure = checkGoldenUtcTimezone(
          timeZoneOffset: const Duration(hours: -8),
          timeZoneName: 'PST',
          tzEnv: '',
        );
        expect(nonZeroFailure, isNotNull);
        expect(nonZeroFailure!.split('\n').first, contains('TZ=UTC'));
        expect(nonZeroFailure, contains('-08:00'));

        final explicitTzFailure = checkGoldenUtcTimezone(
          timeZoneOffset: Duration.zero,
          timeZoneName: 'CST',
          tzEnv: 'Asia/Shanghai',
        );
        expect(explicitTzFailure, isNotNull);
        expect(explicitTzFailure!.split('\n').first, contains('TZ=UTC'));
        expect(explicitTzFailure, contains('Asia/Shanghai'));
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

    for (final mode in const <JournalThemeMode>[
      JournalThemeMode.light,
      JournalThemeMode.dark,
    ]) {
      final suffix = mode == JournalThemeMode.light ? 'light' : 'dark';
      final brightness = mode == JournalThemeMode.light
          ? Brightness.light
          : Brightness.dark;
      testWidgets('component_gallery ($suffix)', (tester) async {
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
