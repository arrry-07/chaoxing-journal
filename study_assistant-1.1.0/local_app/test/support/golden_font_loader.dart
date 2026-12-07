import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fixed logical viewport shared by all P1 golden tests (`393x852 @ 2.0x`).
const Size kGoldenLogicalSize = Size(393, 852);
const double kGoldenDevicePixelRatio = 2.0;

const Set<String> _acceptedUtcTzNames = <String>{
  'UTC',
  'UTC0',
  'GMT',
  'GMT0',
  'ETC/UTC',
  'ETC/GMT',
  'Z',
};

/// Fixed demo instant (`2026-10-15T14:30:00+08:00` == `2026-10-15T06:30:00Z`)
/// used to detect DST-observing non-UTC hosts (such as `Europe/London` in winter)
/// whose current offset happens to be `+00:00` while fixture dates shift to `+01:00`.
final DateTime kGoldenFixtureUtcInstant = DateTime.utc(2026, 10, 15, 6, 30);

/// Validates that golden tests run under a UTC process timezone (`offset == 0`)
/// and not under an explicit non-UTC `TZ` value (which Windows UCRT silently
/// parses as offset `0`) or an unset-`TZ` DST-observing host (such as
/// `Europe/London` in winter, where `DateTime.now()` has offset `0` but the
/// demo fixture date `2026-10-15T06:30Z` shifts to `+01:00`).
///
/// Note on Windows UCRT: even under explicit `TZ=UTC`, Windows UCRT still adds
/// host DST offsets to historical dates inside the host's DST window; therefore
/// seasonal probe offsets are enforced whenever `TZ` is unset or on non-Windows
/// hosts.
///
/// Returns `null` when valid, or a multi-line failure message whose first line
/// states the `TZ=UTC` requirement and exact invocation commands.
String? checkGoldenUtcTimezone({
  Duration? timeZoneOffset,
  String? timeZoneName,
  Duration? fixtureTimeZoneOffset,
  Duration? januaryTimeZoneOffset,
  Duration? julyTimeZoneOffset,
  String? tzEnv,
  bool? isWindows,
}) {
  final now = DateTime.now();
  final offset = timeZoneOffset ?? now.timeZoneOffset;
  final zoneName = timeZoneName ?? now.timeZoneName;
  final fixtureOffset =
      fixtureTimeZoneOffset ??
      kGoldenFixtureUtcInstant.toLocal().timeZoneOffset;
  final janOffset =
      januaryTimeZoneOffset ??
      DateTime.utc(2026, 1, 15, 6, 30).toLocal().timeZoneOffset;
  final julOffset =
      julyTimeZoneOffset ??
      DateTime.utc(2026, 7, 15, 6, 30).toLocal().timeZoneOffset;
  final rawTz = tzEnv ?? Platform.environment['TZ'];
  final trimmedTz = rawTz?.trim() ?? '';
  final onWindows = isWindows ?? Platform.isWindows;
  final explicitNonUtcTz =
      trimmedTz.isNotEmpty &&
      !_acceptedUtcTzNames.contains(trimmedTz.toUpperCase());
  final checkSeasonalOffsets = trimmedTz.isEmpty || !onWindows;
  final seasonalNonZero =
      checkSeasonalOffsets &&
      (fixtureOffset != Duration.zero ||
          janOffset != Duration.zero ||
          julOffset != Duration.zero);

  if (offset == Duration.zero && !explicitNonUtcTz && !seasonalNonZero) {
    return null;
  }

  final formattedOffset = _formatUtcOffset(offset);
  final formattedFixtureOffset = _formatUtcOffset(fixtureOffset);
  final formattedJanOffset = _formatUtcOffset(janOffset);
  final formattedJulOffset = _formatUtcOffset(julOffset);
  final tzDetail = trimmedTz.isEmpty ? '<unset>' : trimmedTz;
  return 'Golden tests require TZ=UTC. Run with PowerShell: '
      "\$env:TZ = 'UTC'; flutter test --no-pub test/goldens/ "
      'or Git Bash: TZ=UTC flutter test --no-pub test/goldens/ '
      '(full gate: TZ=UTC python scripts/verify_local_gate.py --mode full).\n'
      'Detected process timezone offset: $formattedOffset '
      '(timeZoneName: "$zoneName", TZ: $tzDetail, '
      'fixture 2026-10-15T06:30Z offset: $formattedFixtureOffset, '
      'Jan/Jul offsets: $formattedJanOffset/$formattedJulOffset).\n'
      'Refusing to execute or update golden baselines outside UTC so '
      'host-local `.toLocal()` timestamps and quiet-hour windows cannot '
      'produce false diffs or overwrite committed PNG baselines.';
}

/// Fails fast before any golden test executes (or `--update-goldens` writes)
/// unless the process timezone is UTC.
void ensureGoldenUtcTimezone() {
  final failureMessage = checkGoldenUtcTimezone();
  if (failureMessage != null) {
    fail(failureMessage);
  }
}

String _formatUtcOffset(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final absMinutes = offset.inMinutes.abs();
  final hours = (absMinutes ~/ 60).toString().padLeft(2, '0');
  final minutes = (absMinutes % 60).toString().padLeft(2, '0');
  return '$sign$hours:$minutes';
}

bool _goldenFontsLoaded = false;

/// Loads the repository's bundled WenKai typeface together with the Flutter
/// SDK's MaterialIcons and Roboto font files into [FontLoader] so golden tests
/// render deterministically without relying on host OS fallback fonts.
Future<void> loadGoldenFonts() async {
  if (_goldenFontsLoaded) return;

  final wenKaiBytes = await _readBundledAssetBytes(
    'assets/type/LXGWWenKaiScreen.ttf',
  );
  final wenKaiLoader = FontLoader('LXGW WenKai Screen')
    ..addFont(Future<ByteData>.value(wenKaiBytes));
  await wenKaiLoader.load();

  final materialFontsDir = _resolveMaterialFontsDirectory();
  final materialIconsFile = _findFileCaseInsensitive(
    materialFontsDir,
    'MaterialIcons-Regular.otf',
  );
  if (materialIconsFile == null) {
    throw StateError(
      'Unable to locate MaterialIcons-Regular.otf under '
      '${materialFontsDir.path}.',
    );
  }
  final iconsLoader = FontLoader('MaterialIcons')
    ..addFont(_readFileAsByteData(materialIconsFile));
  await iconsLoader.load();

  const robotoWeights = <String>[
    'Roboto-Thin.ttf',
    'Roboto-Light.ttf',
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Black.ttf',
  ];
  final robotoFiles = <File>[];
  for (final name in robotoWeights) {
    final file = _findFileCaseInsensitive(materialFontsDir, name);
    if (file != null) {
      robotoFiles.add(file);
    }
  }
  if (robotoFiles.isEmpty) {
    throw StateError(
      'Unable to locate Roboto font files under ${materialFontsDir.path}.',
    );
  }
  final robotoBytesList = <ByteData>[
    for (final file in robotoFiles) await _readFileAsByteData(file),
  ];

  // Register deterministic SDK Roboto for tabular/system fallback families so
  // TextSpans with `fontFamily: null` and `fontFamilyFallback: Journal.bodyFallback`
  // (e.g. `Journal.statHero`) never hit flutter_test's Ahem tofu fallback or
  // host OS system fonts. Register repo WenKai for the CJK fallback family.
  for (final family in const <String>[
    'Roboto',
    'HarmonyOS Sans SC',
    'MiSans',
    'PingFang SC',
    'sans-serif',
  ]) {
    final loader = FontLoader(family);
    for (final bytes in robotoBytesList) {
      loader.addFont(Future<ByteData>.value(bytes));
    }
    await loader.load();
  }
  final cjkFallbackLoader = FontLoader('Noto Sans CJK SC')
    ..addFont(Future<ByteData>.value(wenKaiBytes));
  await cjkFallbackLoader.load();

  _goldenFontsLoaded = true;
}

/// Applies the canonical golden viewport (`393x852`, `devicePixelRatio: 2.0`,
/// `TextScaler.noScaling`, platform system font disabled) and registers
/// teardowns to restore the test binding after each case.
void configureGoldenViewport(
  WidgetTester tester, {
  required Brightness brightness,
}) {
  tester.view.devicePixelRatio = kGoldenDevicePixelRatio;
  tester.view.physicalSize = Size(
    kGoldenLogicalSize.width * kGoldenDevicePixelRatio,
    kGoldenLogicalSize.height * kGoldenDevicePixelRatio,
  );
  tester.platformDispatcher.textScaleFactorTestValue = 1.0;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.systemFontFamily = null;

  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    tester.platformDispatcher.resetSystemFontFamily();
  });
}

Future<ByteData> _readBundledAssetBytes(String assetPath) async {
  final candidates = <File>[
    File(assetPath),
    File('study_assistant-1.1.0/local_app/$assetPath'),
  ];
  for (final file in candidates) {
    if (file.existsSync()) {
      return _readFileAsByteData(file);
    }
  }
  return rootBundle.load(assetPath);
}

Future<ByteData> _readFileAsByteData(File file) async {
  final bytes = await file.readAsBytes();
  return ByteData.sublistView(bytes);
}

Directory _resolveMaterialFontsDirectory() {
  final checked = <String>[];

  final envRoot = Platform.environment['FLUTTER_ROOT']?.trim();
  if (envRoot != null && envRoot.isNotEmpty) {
    final candidate = Directory(
      '$envRoot${Platform.pathSeparator}bin${Platform.pathSeparator}cache'
      '${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts',
    );
    checked.add(candidate.path);
    if (candidate.existsSync()) return candidate;
  }

  final executablePath = File(
    Platform.resolvedExecutable,
  ).resolveSymbolicLinksSync();
  var dir = File(executablePath).parent;
  for (var depth = 0; depth < 12; depth++) {
    final candidate = Directory(
      '${dir.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache'
      '${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts',
    );
    checked.add(candidate.path);
    if (candidate.existsSync()) return candidate;

    final directArtifacts = Directory(
      '${dir.path}${Platform.pathSeparator}material_fonts',
    );
    if (directArtifacts.existsSync()) return directArtifacts;

    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }

  throw StateError(
    'Unable to locate Flutter SDK material_fonts directory. Checked: '
    '${checked.join(', ')}',
  );
}

File? _findFileCaseInsensitive(Directory dir, String filename) {
  final target = filename.toLowerCase();
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is File) {
      final base = entity.uri.pathSegments.isEmpty
          ? entity.path
          : entity.uri.pathSegments.last;
      if (base.toLowerCase() == target) {
        return entity;
      }
    }
  }
  return null;
}
