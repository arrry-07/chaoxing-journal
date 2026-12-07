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
            final startLine = line;
            final multiline = quote.length == 3;
            if (isRaw) noComments.write('r');
            noComments.write(quote);
            noStrings.write('""');
            i += quote.length;
            final seg = StringBuffer();
            while (i < n) {
              if (source.startsWith(quote, i)) {
                noComments.write(quote);
                i += quote.length;
                break;
              }
              final ch = source[i];
              if (!multiline && ch == '\n') {
                break;
              }
              if (!isRaw && ch == '\\') {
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
              if (!isRaw && ch == '\$' && i + 1 < n) {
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
                  while (i < n && RegExp(r'[A-Za-z0-9_]').hasMatch(source[i])) {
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
        "// 'chaoxing_journal_v2'\n/* \"notebook_v1\" */\nconst x = 'safe';",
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
