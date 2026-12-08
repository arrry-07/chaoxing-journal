import 'package:test/test.dart';
import 'package:journal_core/journal_core.dart';

void main() {
  const defaultStable = 'https://default.example/update-stable.json';
  const defaultManual = 'https://default.example/update-manual.json';

  group('BuildEnvConfig.resolveUpdateManifestUrls', () {
    test('uses official defaults only when all switches are empty', () {
      final resolved = BuildEnvConfig.resolveUpdateManifestUrls(
        legacyUrl: '',
        stableUrl: '',
        manualUrl: '',
        defaultStableUrl: defaultStable,
        defaultManualUrl: defaultManual,
      );
      expect(
        resolved,
        const UpdateManifestUrlResolution(
          manifestUrl: '',
          stableManifestUrl: defaultStable,
          manualManifestUrl: defaultManual,
          officialDualSource: true,
        ),
      );
    });

    test(
      'preserves whitespace-only overrides as explicit custom/legacy values',
      () {
        final blankLegacy = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: '   ',
          stableUrl: 'https://stable.example/s.json',
          manualUrl: 'https://manual.example/m.json',
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          blankLegacy,
          const UpdateManifestUrlResolution(
            manifestUrl: '   ',
            stableManifestUrl: '',
            manualManifestUrl: '',
            officialDualSource: false,
          ),
        );

        final allBlank = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: '',
          stableUrl: '\t',
          manualUrl: '\n ',
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          allBlank,
          const UpdateManifestUrlResolution(
            manifestUrl: '',
            stableManifestUrl: '\t',
            manualManifestUrl: '\n ',
            officialDualSource: false,
          ),
        );
      },
    );

    test('legacy switch alone overrides defaults and disables dual source', () {
      final resolved = BuildEnvConfig.resolveUpdateManifestUrls(
        legacyUrl: '  https://legacy.example/manifest.json  ',
        stableUrl: '',
        manualUrl: '',
        defaultStableUrl: defaultStable,
        defaultManualUrl: defaultManual,
      );
      expect(
        resolved,
        const UpdateManifestUrlResolution(
          manifestUrl: 'https://legacy.example/manifest.json',
          stableManifestUrl: '',
          manualManifestUrl: '',
          officialDualSource: false,
        ),
      );
    });

    test('legacy switch takes precedence over stable, manual, or both', () {
      for (final (stable, manual) in const [
        ('https://stable.example/s.json', ''),
        ('', 'https://manual.example/m.json'),
        ('https://stable.example/s.json', 'https://manual.example/m.json'),
      ]) {
        final resolved = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: ' https://legacy.example/override.json ',
          stableUrl: stable,
          manualUrl: manual,
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          resolved,
          const UpdateManifestUrlResolution(
            manifestUrl: 'https://legacy.example/override.json',
            stableManifestUrl: '',
            manualManifestUrl: '',
            officialDualSource: false,
          ),
        );
      }
    });

    test(
      'stable-only, manual-only, and dual custom switches trim surrounding spaces',
      () {
        final stableOnly = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: '',
          stableUrl: ' https://custom.example/stable.json ',
          manualUrl: '',
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          stableOnly,
          const UpdateManifestUrlResolution(
            manifestUrl: '',
            stableManifestUrl: 'https://custom.example/stable.json',
            manualManifestUrl: '',
            officialDualSource: false,
          ),
        );

        final manualOnly = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: '',
          stableUrl: '',
          manualUrl: '\nhttps://custom.example/manual.json ',
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          manualOnly,
          const UpdateManifestUrlResolution(
            manifestUrl: '',
            stableManifestUrl: '',
            manualManifestUrl: 'https://custom.example/manual.json',
            officialDualSource: false,
          ),
        );

        final bothCustom = BuildEnvConfig.resolveUpdateManifestUrls(
          legacyUrl: '',
          stableUrl: ' https://custom.example/s.json',
          manualUrl: 'https://custom.example/m.json ',
          defaultStableUrl: defaultStable,
          defaultManualUrl: defaultManual,
        );
        expect(
          bothCustom,
          const UpdateManifestUrlResolution(
            manifestUrl: '',
            stableManifestUrl: 'https://custom.example/s.json',
            manualManifestUrl: 'https://custom.example/m.json',
            officialDualSource: false,
          ),
        );
      },
    );
  });

  test('default compile-time values preserve existing fallbacks', () {
    expect(
      BuildEnvConfig.feedbackSupabaseBaseUrl,
      'https://pooyjftjyjfjswyxfstz.supabase.co',
    );
    expect(BuildEnvConfig.perfDiagnostics, isFalse);
    expect(BuildEnvConfig.authDiagnostics, isFalse);
    expect(BuildEnvConfig.demoMode, isFalse);
  });
}
