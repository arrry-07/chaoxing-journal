import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
import 'package:journal_data/journal_data.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/services/cloud_sync_transport.dart';

void main() {
  final appRoot = Directory.current;
  final workspaceRoot = appRoot.parent;
  final repoRoot = workspaceRoot.parent;
  final libDir = Directory('${appRoot.path}/lib');
  final testDir = Directory('${appRoot.path}/test');
  final packagesDir = Directory('${workspaceRoot.path}/packages');
  final purePackageDirs = <String, Directory>{
    'journal_core': Directory('${packagesDir.path}/journal_core'),
    'chaoxing_client': Directory('${packagesDir.path}/chaoxing_client'),
    'campus_client': Directory('${packagesDir.path}/campus_client'),
    'journal_data': Directory('${packagesDir.path}/journal_data'),
  };
  final workspaceLibDirs = <String, Directory>{
    'local_app': libDir,
    for (final entry in purePackageDirs.entries)
      entry.key: Directory('${entry.value.path}/lib'),
  };
  final kotlinDir = Directory(
    '${appRoot.path}/android/app/src/main/kotlin/com/example/studyassistant',
  );
  final migrationsDir = Directory('${repoRoot.path}/supabase/migrations');

  final directivePattern = RegExp(
    r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  final partPattern = RegExp(
    r'''^\s*part\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );
  final partOfPattern = RegExp(
    r'''^\s*part\s+of\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  String normalizeRel(File file, Directory base) {
    final full = file.absolute.uri.normalizePath().toFilePath();
    final root = base.absolute.uri.normalizePath().toFilePath();
    return full
        .substring(root.length)
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/'), '');
  }

  File? resolveLibTarget(File sourceFile, String uriText) {
    if (uriText.startsWith('dart:')) return null;
    if (uriText.startsWith('package:')) {
      const prefix = 'package:study_assistant_mobile/';
      if (!uriText.startsWith(prefix)) return null;
      return File('${libDir.path}/${uriText.substring(prefix.length)}');
    }
    return File.fromUri(sourceFile.absolute.uri.resolve(uriText));
  }

  test('lib/ has zero file-level import/export cycles across libraries', () {
    final allDart = libDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .toList();

    final partToOwner = <String, String>{};
    final contentsByRel = <String, (File, String)>{};
    for (final file in allDart) {
      final rel = normalizeRel(file, libDir);
      final content = file.readAsStringSync();
      contentsByRel[rel] = (file, content);
      for (final match in partPattern.allMatches(content)) {
        final partFile = resolveLibTarget(file, match.group(1)!);
        if (partFile != null && partFile.existsSync()) {
          partToOwner[normalizeRel(partFile, libDir)] = rel;
        }
      }
    }

    final graph = <String, Set<String>>{};
    for (final entry in contentsByRel.entries) {
      final rel = entry.key;
      final (file, content) = entry.value;
      if (partOfPattern.hasMatch(content)) continue;
      final edges = graph.putIfAbsent(rel, () => <String>{});
      for (final match in directivePattern.allMatches(content)) {
        final target = resolveLibTarget(file, match.group(1)!);
        if (target == null || !target.existsSync()) continue;
        final targetRel = normalizeRel(target, libDir);
        final ownerRel = partToOwner[targetRel] ?? targetRel;
        if (ownerRel != rel) edges.add(ownerRel);
      }
    }

    var index = 0;
    final indices = <String, int>{};
    final lowlink = <String, int>{};
    final stack = <String>[];
    final onStack = <String>{};
    final cycles = <List<String>>[];

    void strongConnect(String v) {
      indices[v] = index;
      lowlink[v] = index;
      index++;
      stack.add(v);
      onStack.add(v);

      for (final w in graph[v] ?? const <String>{}) {
        if (!indices.containsKey(w)) {
          strongConnect(w);
          final nextLow = lowlink[w]!;
          if (nextLow < lowlink[v]!) lowlink[v] = nextLow;
        } else if (onStack.contains(w)) {
          final nextIdx = indices[w]!;
          if (nextIdx < lowlink[v]!) lowlink[v] = nextIdx;
        }
      }

      if (lowlink[v] == indices[v]) {
        final component = <String>[];
        while (true) {
          final w = stack.removeLast();
          onStack.remove(w);
          component.add(w);
          if (w == v) break;
        }
        if (component.length > 1) {
          cycles.add(component..sort());
        }
      }
    }

    for (final node in graph.keys) {
      if (!indices.containsKey(node)) strongConnect(node);
    }

    expect(
      cycles,
      isEmpty,
      reason: 'Found circular library dependencies in lib/: $cycles',
    );
  });

  test('lib/ respects layered module DAG boundaries (ADR-0001)', () {
    const allowedLocalToServices = <String>{};
    expect(allowedLocalToServices, isEmpty);

    final violations = <String>[];
    final allDart = libDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final file in allDart) {
      final src = normalizeRel(file, libDir);
      final content = file.readAsStringSync();
      if (partOfPattern.hasMatch(content)) continue;
      for (final match in directivePattern.allMatches(content)) {
        final target = resolveLibTarget(file, match.group(1)!);
        if (target == null || !target.existsSync()) continue;
        final dst = normalizeRel(target, libDir);

        if (src.startsWith('src/models/') && !dst.startsWith('src/models/')) {
          violations.add('models upward edge: $src -> $dst');
        }
        if (src.startsWith('src/local/') &&
            !dst.startsWith('src/models/') &&
            !dst.startsWith('src/local/') &&
            !allowedLocalToServices.contains('$src->$dst')) {
          violations.add('local forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/platform/') &&
            !dst.startsWith('src/platform/')) {
          violations.add('platform forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/services/') &&
            !dst.startsWith('src/models/') &&
            !dst.startsWith('src/local/') &&
            !dst.startsWith('src/platform/') &&
            !dst.startsWith('src/services/') &&
            dst != 'src/app/app_version.dart') {
          violations.add('services forbidden edge: $src -> $dst');
        }
        if (src.startsWith('src/app/')) {
          if (dst.startsWith('src/local/')) {
            violations.add('app -> local bypass: $src -> $dst');
          }
          if (dst.startsWith('src/navigation/')) {
            violations.add('app -> navigation upward edge: $src -> $dst');
          }
          if (dst.startsWith('src/features/') &&
              !dst.startsWith('src/features/widgets/')) {
            violations.add('app -> screen forbidden edge: $src -> $dst');
          }
        }
        if (src.startsWith('src/navigation/') && dst.startsWith('src/local/')) {
          violations.add('navigation -> local bypass: $src -> $dst');
        }
        if (src.startsWith('src/features/') && dst.startsWith('src/local/')) {
          violations.add('features -> local bypass: $src -> $dst');
        }
        if (src.startsWith('src/features/') &&
            dst.startsWith('src/navigation/')) {
          violations.add('features -> navigation upward edge: $src -> $dst');
        }
        if (src.startsWith('src/features/widgets/') &&
            dst.startsWith('src/features/') &&
            !dst.startsWith('src/features/widgets/')) {
          violations.add('widgets -> screen upward edge: $src -> $dst');
        }
      }
    }

    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('pure Dart packages stay Flutter-free and respect package DAG', () {
    const forbiddenPureDeps = {
      'flutter',
      'flutter_localizations',
      'flutter_test',
      'flutter_lints',
      'flutter_secure_storage',
      'flutter_local_notifications',
      'go_router',
      'home_widget',
      'path_provider',
      'shared_preferences',
    };
    const allowedInternalDeps = <String, Set<String>>{
      'journal_core': <String>{},
      'chaoxing_client': {'journal_core'},
      'campus_client': {'journal_core'},
      'journal_data': {'journal_core'},
    };
    final internalPkgNames = {
      'study_assistant_mobile',
      ...purePackageDirs.keys,
    };

    final violations = <String>[];
    for (final entry in purePackageDirs.entries) {
      final pkgName = entry.key;
      final pkgDir = entry.value;
      final pubspecFile = File('${pkgDir.path}/pubspec.yaml');
      expect(pubspecFile.existsSync(), isTrue, reason: '$pkgName pubspec.yaml');
      final pubspec = pubspecFile.readAsStringSync();
      if (!RegExp(
        r'^\s*resolution:\s*workspace\s*$',
        multiLine: true,
      ).hasMatch(pubspec)) {
        violations.add('$pkgName/pubspec.yaml missing resolution: workspace');
      }
      for (final forbidden in forbiddenPureDeps) {
        if (RegExp(
          '^\\s*${RegExp.escape(forbidden)}\\s*:',
          multiLine: true,
        ).hasMatch(pubspec)) {
          violations.add('$pkgName/pubspec.yaml forbids dependency $forbidden');
        }
      }
      final pkgLib = Directory('${pkgDir.path}/lib');
      for (final file
          in pkgLib
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '$pkgName/${normalizeRel(file, pkgLib)}';
        final text = file.readAsStringSync();
        for (final match in directivePattern.allMatches(text)) {
          final uri = match.group(1)!;
          if (!uri.startsWith('package:')) continue;
          final targetPkg = uri.substring('package:'.length).split('/').first;
          if (forbiddenPureDeps.contains(targetPkg)) {
            violations.add('$rel imports forbidden Flutter/plugin $uri');
          }
          if (internalPkgNames.contains(targetPkg) &&
              targetPkg != pkgName &&
              !allowedInternalDeps[pkgName]!.contains(targetPkg)) {
            violations.add('$rel violates package DAG: $pkgName -> $targetPkg');
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('PlatformChannels and DeadlineChannelIds match Android Kotlin SSOT', () {
    // 1. No raw 'study_assistant/...' strings in workspace lib/ outside platform_channels.dart.
    final rawChannelLiteral = RegExp(r'''['"]study_assistant/[a-z0-9_]+['"]''');
    final rawChannelLeaks = <String>[];
    for (final entry in workspaceLibDirs.entries) {
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        if (rel == 'journal_core/src/models/platform_channels.dart') continue;
        if (rawChannelLiteral.hasMatch(file.readAsStringSync())) {
          rawChannelLeaks.add(rel);
        }
      }
    }
    expect(
      rawChannelLeaks,
      isEmpty,
      reason: 'Use PlatformChannels.* instead of raw channel strings',
    );

    // 2. Exact 1-to-1 equality with PlatformChannels.kt.
    final ktChannelsText = File(
      '${kotlinDir.path}/PlatformChannels.kt',
    ).readAsStringSync();
    final ktChannels = RegExp(
      r'"(study_assistant/[a-z0-9_]+)"',
    ).allMatches(ktChannelsText).map((m) => m.group(1)!).toSet();
    expect(ktChannels, PlatformChannels.all);

    // 3. Exact 1-to-1 equality between DeadlineChannelIds and DeadlineChannelPolicy.kt.
    final ktPolicyText = File(
      '${kotlinDir.path}/DeadlineChannelPolicy.kt',
    ).readAsStringSync();
    final ktChannelIds = RegExp(
      r'const val CHANNEL_\w+\s*=\s*"([^"]+)"',
    ).allMatches(ktPolicyText).map((m) => m.group(1)!).toSet();
    expect(ktChannelIds, {
      DeadlineChannelIds.assignment,
      DeadlineChannelIds.assignmentV2,
      DeadlineChannelIds.assignmentV3,
      DeadlineChannelIds.assignmentSilent,
      DeadlineChannelIds.assignmentUpdates,
      DeadlineChannelIds.assignmentUpdatesV2,
      DeadlineChannelIds.assignmentUpdatesV3,
      DeadlineChannelIds.summary,
      DeadlineChannelIds.summaryV2,
      DeadlineChannelIds.summaryV3,
      DeadlineChannelIds.manual,
      DeadlineChannelIds.manualV2,
      DeadlineChannelIds.manualV3,
    });
  });

  test(
    'cross-language reminder policies and Supabase SQL contracts stay aligned',
    () {
      // 1. DaytimeCheckPolicy <-> NativeReminderPolicy.kt
      final nativeReminderKt = File(
        '${kotlinDir.path}/NativeReminderPolicy.kt',
      ).readAsStringSync();
      expect(
        nativeReminderKt,
        contains(
          'const val DAYTIME_START_HOUR = ${DaytimeCheckPolicy.startHour}',
        ),
      );
      expect(
        nativeReminderKt,
        contains(
          'const val DEFAULT_DAYTIME_INTERVAL_MINUTES = '
          '${DaytimeCheckPolicy.defaultIntervalMinutes}',
        ),
      );

      // 2. DeadlineQuietHoursPolicy / DeadlineUrgencyPolicy <-> DeadlineQuietHoursPolicy.kt
      final quietKt = File(
        '${kotlinDir.path}/DeadlineQuietHoursPolicy.kt',
      ).readAsStringSync();
      expect(
        quietKt,
        contains(
          'QUIET_START_MINUTE = ${DeadlineQuietHoursPolicy.quietStartHour} * 60 + '
          '${DeadlineQuietHoursPolicy.quietStartMinute}',
        ),
      );
      expect(
        quietKt,
        contains(
          'QUIET_END_MINUTE = ${DeadlineQuietHoursPolicy.quietEndHour} * 60 + '
          '${DeadlineQuietHoursPolicy.quietEndMinute}',
        ),
      );
      expect(
        quietKt,
        contains(
          'MORNING_CRITICAL_END_HOUR = '
          '${DeadlineUrgencyPolicy.morningCriticalEndHour}',
        ),
      );
      expect(
        quietKt,
        contains(
          'URGENT_BREAKTHROUGH_MAX_MINUTES = '
          '${DeadlineQuietHoursPolicy.urgentBreakthroughMaxMinutes}L',
        ),
      );

      // 3. Cloud Sync Dart constants <-> Supabase SQL migrations
      final manualSql = File(
        '${migrationsDir.path}/202612010001_cloud_sync_manual_entries.sql',
      ).readAsStringSync();
      final settingsSql = File(
        '${migrationsDir.path}/202612020001_cloud_sync_settings.sql',
      ).readAsStringSync();
      expect(manualSql, contains('not between 1 and $cloudSyncPushLimit'));
      expect(
        manualSql,
        contains('expected::bigint > $cloudSyncMaxExpectedVersion'),
      );
      expect(settingsSql, contains('not between 1 and $cloudSyncPushLimit'));
      expect(
        settingsSql,
        contains('expected::bigint > $cloudSyncMaxExpectedVersion'),
      );
      expect(settingsSql, contains('pin_count <> $cloudSettingsPinShardCount'));
    },
  );

  test(
    'clock injection and HTML entity decoding have a single canonical path',
    () {
      final clockBypassPattern = RegExp(r'\bDateTime\.now\s*\(\s*\)');
      final clockLeaks = <String>[];
      final clockGuardedFiles = <String, File>{
        for (final rel in [
          'src/services/assignment_store.dart',
          'src/services/assignment_store_personal.dart',
          'src/services/assignment_store_reminders.dart',
          'src/services/assignment_store_session.dart',
          'src/services/assignment_store_sync.dart',
          'src/local/local_assignment_repository.dart',
        ])
          'local_app/$rel': File('${libDir.path}/$rel'),
        for (final rel in [
          'src/chaoxing_local_client.dart',
          'src/chaoxing_coursework_client.dart',
          'src/chaoxing_exam_client.dart',
          'src/chaoxing_session_client.dart',
          'src/chaoxing_transport_client.dart',
        ])
          'chaoxing_client/$rel': File(
            '${purePackageDirs['chaoxing_client']!.path}/lib/$rel',
          ),
      };
      for (final entry in clockGuardedFiles.entries) {
        expect(
          entry.value.existsSync(),
          isTrue,
          reason: 'Missing ${entry.key}',
        );
        if (clockBypassPattern.hasMatch(entry.value.readAsStringSync())) {
          clockLeaks.add(entry.key);
        }
      }
      expect(
        clockLeaks,
        isEmpty,
        reason: 'Use injected _clock() instead of raw DateTime.now()',
      );

      final entityDecoderBody = RegExp(r'String\.fromCharCode\s*\(\s*code');
      final entityDuplicates = <String>[];
      for (final entry in workspaceLibDirs.entries) {
        for (final file
            in entry.value
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))) {
          final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
          if (rel == 'journal_core/src/text/chaoxing_html_text.dart') continue;
          if (entityDecoderBody.hasMatch(file.readAsStringSync())) {
            entityDuplicates.add(rel);
          }
        }
      }
      expect(
        entityDuplicates,
        isEmpty,
        reason:
            'Use ChaoxingHtmlText.decodeEntities instead of custom decoders',
      );
    },
  );

  test(
    'AndroidManifest keeps app label and forbids battery whitelist permission',
    () {
      final manifest = File(
        '${appRoot.path}/android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, isNot(contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS')));
      expect(manifest, contains('android:label="学习通课业手记"'));
    },
  );

  test('fromEnvironment is centralized exclusively in BuildEnvConfig', () {
    final rawEnvPattern = RegExp(r'\bfromEnvironment\s*\(');
    final rawEnvLeaks = <String>[];
    for (final entry in workspaceLibDirs.entries) {
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        if (rel == 'journal_core/src/config/build_env_config.dart') continue;
        if (rawEnvPattern.hasMatch(file.readAsStringSync())) {
          rawEnvLeaks.add(rel);
        }
      }
    }
    expect(
      rawEnvLeaks,
      isEmpty,
      reason:
          'All compile-time fromEnvironment switches must live in BuildEnvConfig',
    );
  });

  test(
    'test/ forbids test-to-test imports and snapshot-named filenames across workspace',
    () {
      final workspaceTestDirs = <String, Directory>{
        'local_app': testDir,
        for (final entry in purePackageDirs.entries)
          entry.key: Directory('${entry.value.path}/test'),
      };
      final testToTestImport = RegExp(
        r'''^\s*(?:import|export)\s+['"](?!package:flutter_test/)([^'"]+_test\.dart)['"]''',
        multiLine: true,
      );
      final testImporters = <String>[];
      final snapshotPattern = RegExp(
        r'(?:^v\d|^batch\d|^pr\d|^phase\d|^aud\d|^nov_|_nov_|_v\d{2,}|_pilot_v\d|_\d{3,4}_test\.dart$|^review_.*remediation)',
      );
      final snapshotFiles = <String>[];

      for (final entry in workspaceTestDirs.entries) {
        final pkgName = entry.key;
        final dir = entry.value;
        if (!dir.existsSync()) continue;
        for (final file
            in dir
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))) {
          final rel = '$pkgName/${normalizeRel(file, dir)}';
          for (final match in testToTestImport.allMatches(
            file.readAsStringSync(),
          )) {
            testImporters.add('$rel -> ${match.group(1)}');
          }
          final name = file.uri.pathSegments.last;
          if (name.endsWith('_test.dart') && snapshotPattern.hasMatch(name)) {
            snapshotFiles.add(rel);
          }
        }
      }
      expect(
        testImporters,
        isEmpty,
        reason:
            'Executable *_test.dart files must not import other *_test.dart files; '
            'extract shared fixtures into test/support/.',
      );
      snapshotFiles.sort();
      expect(
        snapshotFiles,
        isEmpty,
        reason:
            'Name test files after the domain/module under test rather than '
            'version, batch, phase, month, remediation, or PR snapshots.',
      );
    },
  );

  test('contract raw-seeding harness is restricted to legacy contract layer and '
      'behavioral suite contains zero raw storage keys', () {
    const harnessImportPattern = 'shared_prefs_contract_harness.dart';
    final rawChannelSymbols = RegExp(
      r'\b(?:LegacyPrefsContractFixture|ContractSharedPreferencesStore)\b',
    );
    final allowedRawChannelFiles = <String>{
      'local_app/test/support/shared_prefs_contract_harness.dart',
      'local_app/test/local/legacy_prefs_format_contract_test.dart',
      'local_app/test/guards/architecture_guard_test.dart',
    };
    final allowedHarnessImportFiles = <String>{
      ...allowedRawChannelFiles,
      'local_app/test/local/repository_behavior_contract_test.dart',
    };

    final scanRoots = <String, Directory>{
      'local_app/lib': libDir,
      'local_app/test': testDir,
      for (final entry in purePackageDirs.entries) ...<String, Directory>{
        '${entry.key}/lib': Directory('${entry.value.path}/lib'),
        '${entry.key}/test': Directory('${entry.value.path}/test'),
      },
    };
    final rawChannelViolations = <String>[];
    final harnessImportViolations = <String>[];
    for (final entry in scanRoots.entries) {
      if (!entry.value.existsSync()) continue;
      for (final file
          in entry.value
              .listSync(recursive: true)
              .whereType<File>()
              .where((File f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, entry.value)}';
        final text = file.readAsStringSync();
        if (!allowedRawChannelFiles.contains(rel) &&
            rawChannelSymbols.hasMatch(text)) {
          rawChannelViolations.add(rel);
        }
        if (!allowedHarnessImportFiles.contains(rel) &&
            text.contains(harnessImportPattern)) {
          harnessImportViolations.add(rel);
        }
      }
    }
    expect(
      rawChannelViolations,
      isEmpty,
      reason:
          'LegacyPrefsContractFixture / ContractSharedPreferencesStore must '
          'only be used in shared_prefs_contract_harness.dart and '
          'legacy_prefs_format_contract_test.dart so business/UI tests '
          'cannot bypass setMockInitialValues/seedRaw ratchets.',
    );
    expect(
      harnessImportViolations,
      isEmpty,
      reason:
          'shared_prefs_contract_harness.dart is restricted to the P2.3 '
          'contract test entrypoints.',
    );

    final lists = LocalAssignmentRepository.storageKeyListsForTest;
    final forbiddenRawKeys = <String>{
      ...lists.scopedKeys,
      ...lists.notebookCheckpointKeys,
      ...lists.settingsCheckpointKeys,
      ...lists.publicationKeys,
      ...lists.accountReloadKeys,
      'journal_account_owner',
      'journal_account_switch',
      'journal_account_archive_',
      'journal_account_unverified_active_',
      'journal_account_switch_recovery_owner',
      'notification_schedule_v2_journal_',
      'notification_schedule_v2_active_',
      'notification_summary_evidence_v1',
      'local_assignments',
      'local_hidden_completed_assignment_ids',
    };
    final stringLiteralPattern = RegExp(
      r"""r?(?:'''[\s\S]*?'''|\"\"\"[\s\S]*?\"\"\"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\")""",
    );
    final behaviorFiles = <String, File>{
      'journal_data/lib/src/testing/repository_contract_suite.dart': File(
        '${purePackageDirs['journal_data']!.path}/lib/src/testing/repository_contract_suite.dart',
      ),
      'local_app/test/local/repository_behavior_contract_test.dart': File(
        '${testDir.path}/local/repository_behavior_contract_test.dart',
      ),
    };
    final rawKeyLeaks = <String>[];
    for (final entry in behaviorFiles.entries) {
      expect(entry.value.existsSync(), isTrue, reason: entry.key);
      final text = entry.value.readAsStringSync();
      for (final match in stringLiteralPattern.allMatches(text)) {
        final literal = match.group(0)!;
        for (final key in forbiddenRawKeys) {
          if (literal.contains(key)) {
            rawKeyLeaks.add('${entry.key}: literal $literal contains $key');
          }
        }
      }
    }
    expect(
      rawKeyLeaks,
      isEmpty,
      reason:
          'Behavioral contract layer must never reference raw physical '
          'storage keys (13.1 #2).',
    );
  });

  test('StorageKeyRegistry owns all physical storage key literals and '
      'shared_preferences stays scoped to local storage layer (P2.6)', () {
    final registeredKeys = StorageKeyRegistry.allRegisteredKeysAndPrefixes;
    final dynamicPrefixes = <String>[
      for (final spec in StorageKeyRegistry.allSpecs)
        if (spec.valueKind == StorageValueKind.dynamicMapPrefix) spec.key,
    ];
    expect(registeredKeys.length, greaterThanOrEqualTo(80));
    expect(dynamicPrefixes, isNotEmpty);

    ({
      String codeWithoutComments,
      String codeWithoutCommentsOrStrings,
      List<({int line, String text})> stringSegments,
    })
    lexDartSource(String source) {
      final noComments = StringBuffer();
      final noStrings = StringBuffer();
      final segments = <({int line, String text})>[];
      var i = 0;
      var line = 1;
      final n = source.length;

      String decodeEscape(int start, void Function(int next) setNext) {
        if (start >= n) {
          setNext(start);
          return '';
        }
        final ch = source[start];
        switch (ch) {
          case 'n':
            setNext(start + 1);
            return '\n';
          case 'r':
            setNext(start + 1);
            return '\r';
          case 't':
            setNext(start + 1);
            return '\t';
          case 'b':
            setNext(start + 1);
            return '\b';
          case 'f':
            setNext(start + 1);
            return '\f';
          case 'v':
            setNext(start + 1);
            return '\v';
          case 'x':
            if (start + 3 <= n) {
              final hex = int.tryParse(
                source.substring(start + 1, start + 3),
                radix: 16,
              );
              if (hex != null) {
                setNext(start + 3);
                return String.fromCharCode(hex);
              }
            }
            setNext(start + 1);
            return ch;
          case 'u':
            if (start + 1 < n && source[start + 1] == '{') {
              final close = source.indexOf('}', start + 2);
              if (close != -1) {
                final hex = int.tryParse(
                  source.substring(start + 2, close),
                  radix: 16,
                );
                if (hex != null) {
                  setNext(close + 1);
                  return String.fromCharCode(hex);
                }
              }
            } else if (start + 5 <= n) {
              final hex = int.tryParse(
                source.substring(start + 1, start + 5),
                radix: 16,
              );
              if (hex != null) {
                setNext(start + 5);
                return String.fromCharCode(hex);
              }
            }
            setNext(start + 1);
            return ch;
          default:
            if (ch == '\n') line++;
            setNext(start + 1);
            return ch;
        }
      }

      ({int pos, int line, bool isRaw, String quote, String betweenNoComments})?
      peekConcatenatedString(int fromPos, int fromLine) {
        var j = fromPos;
        var jLine = fromLine;
        var sawPlus = false;
        final between = StringBuffer();
        while (j < n) {
          final ch = source[j];
          if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
            if (ch == '\n') jLine++;
            between.write(ch);
            j++;
            continue;
          }
          if (source.startsWith('//', j)) {
            j += 2;
            while (j < n && source[j] != '\n') {
              j++;
            }
            continue;
          }
          if (source.startsWith('/*', j)) {
            j += 2;
            while (j < n && !source.startsWith('*/', j)) {
              if (source[j] == '\n') {
                jLine++;
                between.write('\n');
              }
              j++;
            }
            if (j < n) j += 2;
            between.write(' ');
            continue;
          }
          if (!sawPlus &&
              ch == '+' &&
              (j + 1 >= n || (source[j + 1] != '+' && source[j + 1] != '='))) {
            sawPlus = true;
            between.write('+');
            j++;
            continue;
          }
          break;
        }
        if (j >= n) return null;
        var nextIsRaw = false;
        var k = j;
        if ((source[k] == 'r' || source[k] == 'R') &&
            k + 1 < n &&
            (source[k + 1] == '\'' || source[k + 1] == '"')) {
          nextIsRaw = true;
          k++;
        }
        String? nextQuote;
        if (source.startsWith("'''", k)) {
          nextQuote = "'''";
        } else if (source.startsWith('"""', k)) {
          nextQuote = '"""';
        } else if (source[k] == '\'') {
          nextQuote = '\'';
        } else if (source[k] == '"') {
          nextQuote = '"';
        }
        if (nextQuote == null) return null;
        return (
          pos: k + nextQuote.length,
          line: jLine,
          isRaw: nextIsRaw,
          quote: nextQuote,
          betweenNoComments: between.toString(),
        );
      }

      void parseDart({required bool untilClosingBrace}) {
        var braceDepth = 0;
        while (i < n) {
          if (source.startsWith('//', i)) {
            i += 2;
            while (i < n && source[i] != '\n') {
              i++;
            }
            continue;
          }
          if (source.startsWith('/*', i)) {
            i += 2;
            while (i < n && !source.startsWith('*/', i)) {
              if (source[i] == '\n') {
                line++;
                noComments.write('\n');
                noStrings.write('\n');
              }
              i++;
            }
            if (i < n) i += 2;
            noComments.write(' ');
            noStrings.write(' ');
            continue;
          }

          var isRaw = false;
          String? quote;
          if ((source[i] == 'r' || source[i] == 'R') &&
              i + 1 < n &&
              (source[i + 1] == '\'' || source[i + 1] == '"')) {
            isRaw = true;
            i++;
          }
          if (source.startsWith("'''", i)) {
            quote = "'''";
          } else if (source.startsWith('"""', i)) {
            quote = '"""';
          } else if (source[i] == '\'') {
            quote = '\'';
          } else if (source[i] == '"') {
            quote = '"';
          }

          if (quote != null) {
            var activeQuote = quote;
            var activeRaw = isRaw;
            final startLine = line;
            var multiline = activeQuote.length == 3;
            if (activeRaw) noComments.write('r');
            noComments.write(activeQuote);
            noStrings.write('""');
            i += activeQuote.length;
            final seg = StringBuffer();
            while (true) {
              while (i < n) {
                if (source.startsWith(activeQuote, i)) {
                  noComments.write(activeQuote);
                  i += activeQuote.length;
                  break;
                }
                final ch = source[i];
                if (!multiline && ch == '\n') {
                  break;
                }
                if (!activeRaw && ch == '\\') {
                  noComments.write('\\');
                  var nextIdx = i + 1;
                  final decoded = decodeEscape(i + 1, (nxt) => nextIdx = nxt);
                  if (nextIdx <= n) {
                    noComments.write(source.substring(i + 1, nextIdx));
                  }
                  seg.write(decoded);
                  i = nextIdx;
                  continue;
                }
                if (!activeRaw && ch == '\$' && i + 1 < n) {
                  final nextCh = source[i + 1];
                  if (nextCh == '{') {
                    segments.add((line: startLine, text: seg.toString()));
                    seg.clear();
                    noComments.write('\${');
                    noStrings.write(' ');
                    i += 2;
                    parseDart(untilClosingBrace: true);
                    noComments.write('}');
                    noStrings.write(' ""');
                    continue;
                  } else if (RegExp(r'[A-Za-z_]').hasMatch(nextCh)) {
                    segments.add((line: startLine, text: seg.toString()));
                    seg.clear();
                    noComments.write('\$');
                    i++;
                    while (i < n &&
                        RegExp(r'[A-Za-z0-9_]').hasMatch(source[i])) {
                      noComments.write(source[i]);
                      noStrings.write(source[i]);
                      i++;
                    }
                    noStrings.write(' ""');
                    continue;
                  }
                }
                if (ch == '\n') line++;
                noComments.write(ch);
                seg.write(ch);
                i++;
              }
              final chained = peekConcatenatedString(i, line);
              if (chained == null) {
                break;
              }
              noComments.write(chained.betweenNoComments);
              for (var c = 0; c < chained.betweenNoComments.length; c++) {
                if (chained.betweenNoComments[c] == '\n') {
                  noStrings.write('\n');
                }
              }
              if (chained.isRaw) noComments.write('r');
              noComments.write(chained.quote);
              i = chained.pos;
              line = chained.line;
              activeRaw = chained.isRaw;
              activeQuote = chained.quote;
              multiline = activeQuote.length == 3;
            }
            segments.add((line: startLine, text: seg.toString()));
            continue;
          }

          final ch = source[i];
          if (ch == '\n') line++;
          if (untilClosingBrace) {
            if (ch == '{') {
              braceDepth++;
            } else if (ch == '}') {
              if (braceDepth == 0) {
                i++;
                return;
              }
              braceDepth--;
            }
          }
          noComments.write(ch);
          noStrings.write(ch);
          i++;
        }
      }

      parseDart(untilClosingBrace: false);
      return (
        codeWithoutComments: noComments.toString(),
        codeWithoutCommentsOrStrings: noStrings.toString(),
        stringSegments: segments,
      );
    }

    List<String> splitTopLevelCallArgs(String argsSource) {
      final result = <String>[];
      final current = StringBuffer();
      var paren = 0;
      var bracket = 0;
      var brace = 0;
      var i = 0;
      final n = argsSource.length;
      while (i < n) {
        final ch = argsSource[i];
        if (ch == '\'' || ch == '"') {
          String quote = ch;
          if (argsSource.startsWith("'''", i)) {
            quote = "'''";
          } else if (argsSource.startsWith('"""', i)) {
            quote = '"""';
          }
          current.write(quote);
          i += quote.length;
          while (i < n) {
            if (argsSource.startsWith(quote, i)) {
              current.write(quote);
              i += quote.length;
              break;
            }
            if (argsSource[i] == '\\' && i + 1 < n) {
              current.write(argsSource[i]);
              current.write(argsSource[i + 1]);
              i += 2;
              continue;
            }
            current.write(argsSource[i]);
            i++;
          }
          continue;
        }
        if (ch == '(') {
          paren++;
        } else if (ch == ')') {
          if (paren > 0) paren--;
        } else if (ch == '[') {
          bracket++;
        } else if (ch == ']') {
          if (bracket > 0) bracket--;
        } else if (ch == '{') {
          brace++;
        } else if (ch == '}') {
          if (brace > 0) brace--;
        } else if (ch == ',' && paren == 0 && bracket == 0 && brace == 0) {
          result.add(current.toString().trim());
          current.clear();
          i++;
          continue;
        }
        current.write(ch);
        i++;
      }
      final tail = current.toString().trim();
      if (tail.isNotEmpty) {
        result.add(tail);
      }
      return result;
    }

    String? extractBalancedDelimited(
      String text,
      int openIndex,
      String openCh,
      String closeCh,
    ) {
      if (openIndex < 0 ||
          openIndex >= text.length ||
          text[openIndex] != openCh) {
        return null;
      }
      var depth = 0;
      var i = openIndex;
      final n = text.length;
      while (i < n) {
        final ch = text[i];
        if (ch == '\'' || ch == '"') {
          String quote = ch;
          if (text.startsWith("'''", i)) {
            quote = "'''";
          } else if (text.startsWith('"""', i)) {
            quote = '"""';
          }
          i += quote.length;
          while (i < n) {
            if (text.startsWith(quote, i)) {
              i += quote.length;
              break;
            }
            if (text[i] == '\\' && i + 1 < n) {
              i += 2;
              continue;
            }
            i++;
          }
          continue;
        }
        if (ch == openCh) {
          depth++;
        } else if (ch == closeCh) {
          depth--;
          if (depth == 0) {
            return text.substring(openIndex + 1, i);
          }
        }
        i++;
      }
      return null;
    }

    String? extractBalancedCallArgs(String text, int openParenIndex) =>
        extractBalancedDelimited(text, openParenIndex, '(', ')');

    int lineOfOffset(String text, int offset) {
      var line = 1;
      for (var i = 0; i < offset && i < text.length; i++) {
        if (text[i] == '\n') line++;
      }
      return line;
    }

    List<String> detectStorageCallKeyViolations(
      String relPath,
      String codeWithoutComments,
    ) {
      final violations = <String>[];

      // 1) Identify SharedPreferences-typed variables & callback handles.
      final prefsVars = <String>{};
      for (final m in RegExp(
        r'\bSharedPreferences\??\s+([A-Za-z_]\w*)\b',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'\b([A-Za-z_]\w*)\s*=\s*(?:[A-Za-z_]\w*\s*\?\?\s*)?await\s+SharedPreferences\.getInstance\s*\(',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'SharedPreferences\.getInstance\s*\(\s*\)\s*\.then\s*\(\s*\(\s*(?:SharedPreferences\s+)?([A-Za-z_]\w*)\s*\)',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }
      for (final m in RegExp(
        r'\b_?runScopedWrite(?:<[^>]+>)?\s*\((?:[^()]*,\s*)?\(\s*(?:SharedPreferences\s+)?([A-Za-z_]\w*)\s*\)',
      ).allMatches(codeWithoutComments)) {
        prefsVars.add(m.group(1)!);
      }

      const externalRegistryAliases = <String>{
        'LocalAssignmentRepository.allowUrgentNightBreakthroughKey',
        'LocalAssignmentRepository.deadlineNotificationChannelKey',
        'LocalAssignmentRepository.deadlineChannelV3AutoMigratedKey',
        'AssignmentChangeLog.key',
      };

      bool evalRegistryKeyExpr(
        String rawExpr,
        Set<String> activeIds,
        Set<String> activeFns,
      ) {
        var expr = rawExpr.trim();
        while (expr.startsWith('(') && expr.endsWith(')')) {
          final inner = extractBalancedCallArgs(expr, 0);
          if (inner != null && inner.length == expr.length - 2) {
            expr = inner.trim();
          } else {
            break;
          }
        }
        if (expr.isEmpty) return false;
        if (externalRegistryAliases.contains(expr)) return true;
        if (RegExp(r'^StorageKeyRegistry\.[A-Za-z_]\w*$').hasMatch(expr)) {
          return true;
        }
        final registryCall = RegExp(
          r'^StorageKeyRegistry\.(singleRecoveryBackupOf|historyRecoveryBackupsOf)\s*\(([\s\S]+)\)$',
        ).firstMatch(expr);
        if (registryCall != null) {
          final innerArg = registryCall
              .group(2)!
              .trim()
              .replaceFirst(RegExp(r',\s*$'), '');
          return evalRegistryKeyExpr(innerArg, activeIds, activeFns);
        }
        if (activeIds.contains(expr)) return true;
        final fnCall = RegExp(
          r'^([A-Za-z_]\w*)\s*\(([\s\S]*)\)$',
        ).firstMatch(expr);
        if (fnCall != null && activeFns.contains(fnCall.group(1)!)) {
          return true;
        }
        if ((expr.startsWith('\'') && expr.endsWith('\'')) ||
            (expr.startsWith('"') && expr.endsWith('"'))) {
          final body = expr.substring(1, expr.length - 1);
          final interp = RegExp(
            r'^\$(?:([A-Za-z_]\w*)|\{([A-Za-z_]\w*)\})',
          ).firstMatch(body);
          if (interp != null) {
            final prefixId = interp.group(1) ?? interp.group(2)!;
            return activeIds.contains(prefixId);
          }
          return false;
        }
        return false;
      }

      bool evalRegistryCollectionExpr(
        String rawExpr,
        Set<String> activeIds,
        Set<String> activeCollections,
        Set<String> activeFns,
      ) {
        final expr = rawExpr.trim();
        if (expr.isEmpty) return false;
        if (expr.startsWith('StorageKeyRegistry.')) return true;
        if (activeCollections.contains(expr) || activeIds.contains(expr)) {
          return true;
        }
        if (expr.startsWith('[') && expr.endsWith(']')) {
          final elems = splitTopLevelCallArgs(
            expr.substring(1, expr.length - 1),
          );
          return elems.isNotEmpty &&
              elems.every((e) => evalRegistryKeyExpr(e, activeIds, activeFns));
        }
        if (expr.contains('?') && expr.contains(':')) {
          final q = expr.indexOf('?');
          final c = expr.lastIndexOf(':');
          if (q < c) {
            final left = expr.substring(q + 1, c).trim();
            final right = expr.substring(c + 1).trim();
            return (left == 'raw.keys' ||
                    evalRegistryCollectionExpr(
                      left,
                      activeIds,
                      activeCollections,
                      activeFns,
                    )) &&
                (right == 'raw.keys' ||
                    evalRegistryCollectionExpr(
                      right,
                      activeIds,
                      activeCollections,
                      activeFns,
                    ));
          }
        }
        if (RegExp(r'^[A-Za-z_]\w*\.(?:where|take|skip)\s*\(').hasMatch(expr)) {
          final recv = expr.split('.').first.trim();
          return evalRegistryCollectionExpr(
            recv,
            activeIds,
            activeCollections,
            activeFns,
          );
        }
        return false;
      }

      // 2) File-wide static/top-level constant & arrow-helper provenance.
      final allVarDecls = <String, List<String>>{};
      for (final m in RegExp(
        r'\b(?:static\s+)?(?:const|final|var|String)\s+(?:(?:List|Set|Iterable)<String>\s+|String\s+)?([A-Za-z_]\w*)\s*=\s*([^;]+);',
      ).allMatches(codeWithoutComments)) {
        allVarDecls
            .putIfAbsent(m.group(1)!, () => <String>[])
            .add(m.group(2)!.trim());
      }

      final arrowFns = <String, String>{};
      for (final m in RegExp(
        r'\bString\s+([A-Za-z_]\w*)\s*\([^)]*\)\s*=>\s*([^;]+);',
      ).allMatches(codeWithoutComments)) {
        arrowFns[m.group(1)!] = m.group(2)!.trim();
      }

      final baseRegistryIds = <String>{};
      final baseRegistryCollections = <String>{};
      final baseRegistryFns = <String>{};
      var baseChanged = true;
      while (baseChanged) {
        baseChanged = false;
        for (final entry in allVarDecls.entries) {
          final id = entry.key;
          if (!baseRegistryIds.contains(id) &&
              entry.value.isNotEmpty &&
              entry.value.every(
                (rhs) =>
                    evalRegistryKeyExpr(rhs, baseRegistryIds, baseRegistryFns),
              )) {
            baseRegistryIds.add(id);
            baseChanged = true;
          }
          if (!baseRegistryCollections.contains(id) &&
              entry.value.isNotEmpty &&
              entry.value.every(
                (rhs) => evalRegistryCollectionExpr(
                  rhs,
                  baseRegistryIds,
                  baseRegistryCollections,
                  baseRegistryFns,
                ),
              )) {
            baseRegistryCollections.add(id);
            baseChanged = true;
          }
        }
        for (final entry in arrowFns.entries) {
          if (!baseRegistryFns.contains(entry.key) &&
              evalRegistryKeyExpr(
                entry.value,
                baseRegistryIds,
                baseRegistryFns,
              )) {
            baseRegistryFns.add(entry.key);
            baseChanged = true;
          }
        }
      }

      // 3) Parse function/method scopes so local variables (`final key = ...`)
      //    are validated per-method without cross-method name collisions.
      final fnScopes =
          <
            ({
              String name,
              int bodyOffset,
              String body,
              List<({String name, bool isKeyParam})> params,
              Set<String> validKeyParams,
            })
          >[];
      final declCallOffsets = <int>{};
      final fnHeaderPattern = RegExp(
        r'\b(?:Future<[^>()]+>|void|bool|int|String\??|Object\??|[A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*\(',
      );
      for (final m in fnHeaderPattern.allMatches(codeWithoutComments)) {
        final fnName = m.group(1)!;
        if (const <String>{
          'if',
          'for',
          'while',
          'switch',
          'catch',
          'return',
          'await',
          'throw',
          'new',
          'const',
        }.contains(fnName)) {
          continue;
        }
        final openParenIdx = m.end - 1;
        final rawParams = extractBalancedCallArgs(
          codeWithoutComments,
          openParenIdx,
        );
        if (rawParams == null) continue;
        final afterParen = openParenIdx + rawParams.length + 2;
        var cursor = afterParen;
        while (cursor < codeWithoutComments.length &&
            RegExp(r'\s').hasMatch(codeWithoutComments[cursor])) {
          cursor++;
        }
        if (cursor < codeWithoutComments.length &&
            codeWithoutComments.startsWith('async', cursor)) {
          cursor += 5;
          if (cursor < codeWithoutComments.length &&
              codeWithoutComments[cursor] == '*') {
            cursor++;
          }
          while (cursor < codeWithoutComments.length &&
              RegExp(r'\s').hasMatch(codeWithoutComments[cursor])) {
            cursor++;
          }
        }
        String? body;
        var bodyOffset = cursor;
        if (cursor < codeWithoutComments.length &&
            codeWithoutComments[cursor] == '{') {
          final inner = extractBalancedDelimited(
            codeWithoutComments,
            cursor,
            '{',
            '}',
          );
          if (inner == null) continue;
          body = inner;
          bodyOffset = cursor + 1;
        } else if (cursor < codeWithoutComments.length &&
            codeWithoutComments.startsWith('=>', cursor)) {
          final semi = codeWithoutComments.indexOf(';', cursor + 2);
          if (semi == -1) continue;
          body = codeWithoutComments.substring(cursor + 2, semi);
          bodyOffset = cursor + 2;
        } else {
          continue;
        }

        final nameIdx = codeWithoutComments.lastIndexOf(fnName, openParenIdx);
        if (nameIdx >= 0) {
          declCallOffsets.add(nameIdx);
        }

        final cleanedParams = rawParams
            .replaceAll('{', '')
            .replaceAll('}', '')
            .replaceAll('[', '')
            .replaceAll(']', '');
        final parts = splitTopLevelCallArgs(cleanedParams);
        final recorded = <({String name, bool isKeyParam})>[];
        final validKeyParams = <String>{};
        for (final part in parts) {
          final eqIdx = part.indexOf('=');
          final lhs = (eqIdx == -1 ? part : part.substring(0, eqIdx)).trim();
          final defaultRhs = eqIdx == -1
              ? null
              : part.substring(eqIdx + 1).trim();
          final defaultTainted =
              defaultRhs != null &&
              !evalRegistryKeyExpr(
                defaultRhs,
                baseRegistryIds,
                baseRegistryFns,
              );
          final strMatch = RegExp(
            r'(?:required\s+)?(?:final\s+)?String\??\s+([A-Za-z_]\w*)$',
          ).firstMatch(lhs);
          final iterMatch = RegExp(
            r'(?:required\s+)?(?:final\s+)?(?:Iterable|List|Set)<String>\s+([A-Za-z_]\w*)$',
          ).firstMatch(lhs);
          if (strMatch != null) {
            final pName = strMatch.group(1)!;
            if (!defaultTainted) {
              validKeyParams.add(pName);
            }
            recorded.add((name: pName, isKeyParam: true));
          } else if (iterMatch != null) {
            final pName = iterMatch.group(1)!;
            if (!defaultTainted) {
              validKeyParams.add(pName);
            }
            recorded.add((name: pName, isKeyParam: true));
          } else {
            final anyMatch = RegExp(r'([A-Za-z_]\w*)$').firstMatch(lhs);
            recorded.add((name: anyMatch?.group(1) ?? '', isKeyParam: false));
          }
        }
        fnScopes.add((
          name: fnName,
          bodyOffset: bodyOffset,
          body: body,
          params: recorded,
          validKeyParams: validKeyParams,
        ));
      }

      const uniquePrefsMethods = <String>{
        'getBool',
        'getInt',
        'getDouble',
        'getString',
        'getStringList',
        'setBool',
        'setInt',
        'setDouble',
        'setString',
        'setStringList',
      };
      const sharedAmbiguousMethods = <String>{'get', 'remove', 'containsKey'};
      final prefsCallPattern = RegExp(
        r'(?:([A-Za-z_]\w*)|SharedPreferences\.getInstance\s*\(\s*\)\s*\)?)\s*\.\s*(get|getBool|getInt|getDouble|getString|getStringList|setBool|setInt|setDouble|setString|setStringList|remove|containsKey)\s*\(',
      );

      final helperKeyParamIndices = <String, Set<int>>{};

      void checkScope({
        required String scopeName,
        required String scopeBody,
        required int scopeOffset,
        required List<({String name, bool isKeyParam})> params,
        required Set<String> validKeyParams,
      }) {
        final localIds = <String>{...baseRegistryIds, ...validKeyParams};
        final localCollections = <String>{
          ...baseRegistryCollections,
          ...validKeyParams,
        };
        final localFns = <String>{...baseRegistryFns};

        final localVarDecls = <String, List<String>>{};
        for (final m in RegExp(
          r'\b(?:const|final|var|String)\s+(?:(?:List|Set|Iterable)<String>\s+|String\s+)?([A-Za-z_]\w*)\s*=\s*([^;]+);',
        ).allMatches(scopeBody)) {
          localVarDecls
              .putIfAbsent(m.group(1)!, () => <String>[])
              .add(m.group(2)!.trim());
        }
        final localForLoops = <String, List<String>>{};
        for (final m in RegExp(
          r'\bfor\s*\(\s*(?:final|var|String)\s+(?:String\s+)?([A-Za-z_]\w*)\s+in\s+([^)]+)\)',
        ).allMatches(scopeBody)) {
          localForLoops
              .putIfAbsent(m.group(1)!, () => <String>[])
              .add(m.group(2)!.trim());
        }

        var changed = true;
        while (changed) {
          changed = false;
          for (final entry in localVarDecls.entries) {
            final id = entry.key;
            if (!localIds.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (rhs) => evalRegistryKeyExpr(rhs, localIds, localFns),
                )) {
              localIds.add(id);
              changed = true;
            }
            if (!localCollections.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (rhs) => evalRegistryCollectionExpr(
                    rhs,
                    localIds,
                    localCollections,
                    localFns,
                  ),
                )) {
              localCollections.add(id);
              changed = true;
            }
          }
          for (final entry in localForLoops.entries) {
            final id = entry.key;
            if (!localIds.contains(id) &&
                entry.value.isNotEmpty &&
                entry.value.every(
                  (iter) => evalRegistryCollectionExpr(
                    iter,
                    localIds,
                    localCollections,
                    localFns,
                  ),
                )) {
              localIds.add(id);
              changed = true;
            }
          }
        }

        for (final entry in localVarDecls.entries) {
          if (!entry.value.every(
            (rhs) =>
                evalRegistryKeyExpr(rhs, localIds, localFns) ||
                evalRegistryCollectionExpr(
                  rhs,
                  localIds,
                  localCollections,
                  localFns,
                ),
          )) {
            localIds.remove(entry.key);
          }
        }

        for (final m in prefsCallPattern.allMatches(scopeBody)) {
          final recv = m.group(1);
          final meth = m.group(2)!;
          final isDirectGetInstance = recv == null;
          final isPrefsCall =
              uniquePrefsMethods.contains(meth) ||
              (sharedAmbiguousMethods.contains(meth) &&
                  (isDirectGetInstance || prefsVars.contains(recv)));
          if (!isPrefsCall) continue;
          final rawArgs = extractBalancedCallArgs(scopeBody, m.end - 1);
          if (rawArgs == null) continue;
          final args = splitTopLevelCallArgs(rawArgs);
          if (args.isEmpty) continue;
          final keyArg = args.first;
          for (var idx = 0; idx < params.length; idx++) {
            if (params[idx].isKeyParam && params[idx].name == keyArg) {
              helperKeyParamIndices
                  .putIfAbsent(scopeName, () => <int>{})
                  .add(idx);
            }
          }
          if (!evalRegistryKeyExpr(keyArg, localIds, localFns)) {
            final ln = lineOfOffset(codeWithoutComments, scopeOffset + m.start);
            final targetLabel = recv ?? 'SharedPreferences.getInstance()';
            violations.add(
              '$relPath:$ln: unregistered storage key expression "$keyArg" in $targetLabel.$meth(...)',
            );
          }
        }
      }

      if (fnScopes.isEmpty) {
        checkScope(
          scopeName: '<top>',
          scopeBody: codeWithoutComments,
          scopeOffset: 0,
          params: const <({String name, bool isKeyParam})>[],
          validKeyParams: const <String>{},
        );
      } else {
        for (final sc in fnScopes) {
          checkScope(
            scopeName: sc.name,
            scopeBody: sc.body,
            scopeOffset: sc.bodyOffset,
            params: sc.params,
            validKeyParams: sc.validKeyParams,
          );
        }
      }

      // 4) Check call sites of local helper functions whose `String` parameter
      //    is forwarded into a SharedPreferences operation (transitively).
      for (var pass = 0; pass < 2; pass++) {
        for (final entry in Map<String, Set<int>>.of(
          helperKeyParamIndices,
        ).entries) {
          final fnName = entry.key;
          final keyParamIndices = entry.value;
          final callPattern = RegExp('\\b${RegExp.escape(fnName)}\\s*\\(');
          for (final sc in fnScopes) {
            final localIds = <String>{...baseRegistryIds, ...sc.validKeyParams};
            for (final cm in callPattern.allMatches(sc.body)) {
              final absOffset = sc.bodyOffset + cm.start;
              if (declCallOffsets.contains(absOffset)) continue;
              final rawArgs = extractBalancedCallArgs(sc.body, cm.end - 1);
              if (rawArgs == null) continue;
              final args = splitTopLevelCallArgs(rawArgs);
              for (final idx in keyParamIndices) {
                if (idx >= args.length) continue;
                final passed = args[idx];
                for (var pIdx = 0; pIdx < sc.params.length; pIdx++) {
                  if (sc.params[pIdx].isKeyParam &&
                      sc.params[pIdx].name == passed) {
                    helperKeyParamIndices
                        .putIfAbsent(sc.name, () => <int>{})
                        .add(pIdx);
                  }
                }
                if (pass == 1 &&
                    !evalRegistryKeyExpr(passed, localIds, baseRegistryFns)) {
                  final ln = lineOfOffset(codeWithoutComments, absOffset);
                  violations.add(
                    '$relPath:$ln: unregistered storage key expression "$passed" passed to $fnName(...)',
                  );
                }
              }
            }
          }
        }
      }

      // 5) Resolve simple multi-variable string assembly (e.g.
      //    `const a = 'notebook_'; const b = '${a}v1';` or `a + 'v1'`).
      final resolvedStrings = <String, String>{};
      String? tryEvalStaticString(String rawExpr) {
        final expr = rawExpr.trim();
        if (resolvedStrings.containsKey(expr)) return resolvedStrings[expr];
        if (expr.contains('+') &&
            !expr.startsWith('\'') &&
            !expr.startsWith('"')) {
          final parts = expr.split('+');
          final buf = StringBuffer();
          for (final part in parts) {
            final v = tryEvalStaticString(part);
            if (v == null) return null;
            buf.write(v);
          }
          return buf.toString();
        }
        if ((expr.startsWith('\'') && expr.endsWith('\'')) ||
            (expr.startsWith('"') && expr.endsWith('"'))) {
          var body = expr.substring(1, expr.length - 1);
          var unresolved = false;
          body = body.replaceAllMapped(
            RegExp(r'\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))'),
            (Match im) {
              final ref = im.group(1) ?? im.group(2)!;
              final val = resolvedStrings[ref];
              if (val == null) {
                unresolved = true;
                return '';
              }
              return val;
            },
          );
          return unresolved ? null : body;
        }
        return null;
      }

      for (var pass = 0; pass < 3; pass++) {
        for (final entry in allVarDecls.entries) {
          if (entry.value.length != 1) continue;
          final val = tryEvalStaticString(entry.value.single);
          if (val != null) {
            resolvedStrings[entry.key] = val;
          }
        }
      }
      for (final entry in resolvedStrings.entries) {
        final value = entry.value;
        if (registeredKeys.contains(value)) {
          violations.add(
            '$relPath: assembled registered key literal "$value" in "${entry.key}"',
          );
        }
      }

      return violations;
    }

    List<String> detectKeyLiteralViolations(String relPath, String source) {
      final lexed = lexDartSource(source);
      final found = <String>[];
      for (final seg in lexed.stringSegments) {
        final value = seg.text;
        if (value.isEmpty) continue;
        if (registeredKeys.contains(value)) {
          found.add('$relPath:${seg.line}: registered key literal "$value"');
          continue;
        }
        var matchedPrefix = false;
        for (final prefix in dynamicPrefixes) {
          if (value.contains(prefix)) {
            found.add(
              '$relPath:${seg.line}: dynamic storage prefix "$prefix" in "$value"',
            );
            matchedPrefix = true;
            break;
          }
        }
        if (matchedPrefix) continue;
        if (value.endsWith(StorageKeyRegistry.singleRecoverySuffix) ||
            value.endsWith(StorageKeyRegistry.historyRecoverySuffix)) {
          found.add(
            '$relPath:${seg.line}: recovery backup key suffix in "$value"',
          );
        }
      }
      found.addAll(
        detectStorageCallKeyViolations(relPath, lexed.codeWithoutComments),
      );
      return found;
    }

    final sharedPrefsPackagePattern = RegExp(r'package:shared_preferences/');
    final sharedPrefsSymbolPattern = RegExp(
      r'\bSharedPreferences(?:Async|WithCache|StorePlatform)?\b',
    );

    bool usesSharedPreferences(String source) {
      final lexed = lexDartSource(source);
      return sharedPrefsPackagePattern.hasMatch(lexed.codeWithoutComments) ||
          sharedPrefsSymbolPattern.hasMatch(lexed.codeWithoutCommentsOrStrings);
    }

    // Self-test the guard scanners against false-green edge cases.
    expect(
      detectKeyLiteralViolations(
        'synthetic.dart',
        "// 'chaoxing_journal_v2'\n"
            '/* "notebook_v1" */\n'
            "const x = 'safe';\n"
            'static const _k = StorageKeyRegistry.notebookV1;\n'
            'Future<void> ok(SharedPreferences prefs, Map<String, Object?> m) async {\n'
            "  if (m.containsKey('owner')) m.remove('alternateKey');\n"
            "  await prefs.setString(_k, 'payload');\n"
            "  await prefs.setString(StorageKeyRegistry.homeFiltersV1, 'payload');\n"
            '}',
      ),
      isEmpty,
    );
    for (final badSnippet in <String>[
      "const k = 'chaoxing_journal_v2';",
      'const k = "notebook_v1";',
      "const k = r'sync_report_v1';",
      "const k = '''cloud_sync_meta_v1''';",
      r"const k = 'chaoxing_\x6aournal_v2';",
      r"final k = 'outer ${fn('pinned_assignments_v2')}';",
      r"final k = 'journal_account_archive_$hash';",
      "const k = 'custom_slot_recovery_backup';",
      "Future<void> p1(SharedPreferences prefs) async { await prefs.setString('notebook_' 'v1', 'v'); }",
      "const k = 'notebook_' /* split */ \"v1\";",
      "const k = 'notebook_' + 'v1';",
      "Future<void> p2(SharedPreferences prefs) async { await prefs.setString('c2_unregistered_setting_v1', 'v'); }",
      "const _u = 'c2_unregistered_setting_v1'; Future<void> p3(SharedPreferences prefs) async { await prefs.setString(_u, 'v'); }",
      r"Future<void> p4(SharedPreferences prefs, String id) async { await prefs.setString('c2_unregistered_$id', 'v'); }",
      "Future<void> p5(SharedPreferences prefs) async { prefs.get('c2_unregistered'); }",
      "Future<void> p6(SharedPreferences prefs) async { await prefs.remove('c2_unregistered'); }",
      "Future<void> p7(SharedPreferences prefs) async { prefs.containsKey('c2_unregistered'); }",
      "Future<void> _h(SharedPreferences p, String key) => p.setString(key, 'v'); Future<void> p8(SharedPreferences p) => _h(p, 'c2_unregistered');",
      "Future<void> p9() async { await (await SharedPreferences.getInstance()).remove('c2_unregistered'); }",
      r"const _a = 'notebook_'; const _b = '${_a}v1';",
      "const _a = 'notebook_'; const _b = _a + 'v1';",
    ]) {
      expect(
        detectKeyLiteralViolations('synthetic.dart', badSnippet),
        isNotEmpty,
        reason: 'Key literal guard failed to detect: $badSnippet',
      );
    }
    expect(
      usesSharedPreferences(
        "// import 'package:shared_preferences/shared_preferences.dart';\n"
        "const copy = 'Android 使用加密 SharedPreferences';\n"
        'const encryptedSharedPreferences = true;',
      ),
      isFalse,
    );
    expect(
      usesSharedPreferences(
        "import 'package:shared_preferences/shared_preferences.dart';",
      ),
      isTrue,
    );
    expect(
      usesSharedPreferences('Future<void> f(SharedPreferences p) async {}'),
      isTrue,
    );

    const registryFileRel =
        'journal_data/src/registry/storage_key_registry.dart';
    const allowedSharedPreferencesLibFiles = <String>{
      'local_app/src/demo/demo_memory_storage.dart',
      'local_app/src/local/local_assignment_repository.dart',
      'local_app/src/local/native_shared_prefs_adapter.dart',
      'local_app/src/local/reminder_and_background_prefs_codec.dart',
      'local_app/src/local/shared_prefs_campus_cache_repository.dart',
      'local_app/src/local/shared_prefs_device_settings_repository.dart',
      'local_app/src/local/shared_prefs_notification_ledger_repository.dart',
      'local_app/src/local/shared_prefs_personal_state_direct_writes_repository.dart',
      'local_app/src/local/shared_prefs_reminder_settings_direct_writes_repository.dart',
      'local_app/src/local/shared_prefs_sync_metadata_repository.dart',
    };

    final keyLiteralViolations = <String>[];
    final sharedPrefsViolations = <String>[];
    final seenAllowedSharedPrefsFiles = <String>{};

    for (final entry in workspaceLibDirs.entries) {
      final dir = entry.value;
      if (!dir.existsSync()) continue;
      for (final file
          in dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = '${entry.key}/${normalizeRel(file, dir)}';
        final text = file.readAsStringSync();
        if (rel != registryFileRel) {
          keyLiteralViolations.addAll(detectKeyLiteralViolations(rel, text));
        }
        final hasSharedPrefs = usesSharedPreferences(text);
        if (allowedSharedPreferencesLibFiles.contains(rel)) {
          if (hasSharedPrefs) {
            seenAllowedSharedPrefsFiles.add(rel);
          }
        } else if (hasSharedPrefs) {
          sharedPrefsViolations.add(rel);
        }
      }
    }

    expect(
      keyLiteralViolations,
      isEmpty,
      reason:
          'Physical storage key literals outside StorageKeyRegistry are '
          'forbidden:\n${keyLiteralViolations.join('\n')}',
    );
    expect(
      sharedPrefsViolations,
      isEmpty,
      reason:
          'package:shared_preferences / SharedPreferences usage outside the '
          'repository implementation layer and NativeSharedPrefsAdapter is '
          'forbidden:\n${sharedPrefsViolations.join('\n')}',
    );
    expect(
      seenAllowedSharedPrefsFiles,
      equals(allowedSharedPreferencesLibFiles),
      reason:
          'Remove stale entries from allowedSharedPreferencesLibFiles when a '
          'file stops using SharedPreferences.',
    );
  });
}
