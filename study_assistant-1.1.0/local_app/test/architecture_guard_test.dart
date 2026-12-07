import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:journal_core/journal_core.dart';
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
    const allowedLocalToServices = {
      'src/local/local_assignment_repository.dart->src/services/background_check_settings.dart',
      'src/local/local_assignment_repository.dart->src/services/background_reminder_gateway.dart',
      'src/local/local_assignment_repository.dart->src/services/reminder_rule_store.dart',
    };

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
    'test/ forbids test-to-test imports and freezes snapshot-named filenames',
    () {
      final testToTestImport = RegExp(
        r'''^\s*(?:import|export)\s+['"](?!package:flutter_test/)([^'"]+_test\.dart)['"]''',
        multiLine: true,
      );
      final testImporters = <String>[];
      for (final file
          in testDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final rel = normalizeRel(file, testDir);
        for (final match in testToTestImport.allMatches(
          file.readAsStringSync(),
        )) {
          testImporters.add('$rel -> ${match.group(1)}');
        }
      }
      expect(
        testImporters,
        isEmpty,
        reason:
            'Executable *_test.dart files must not import other *_test.dart files; '
            'extract shared fixtures into test/support/.',
      );

      const legacySnapshotNamedTests = {
        'assignment_card_accessibility_1815_test.dart',
        'aud001_notification_privacy_test.dart',
        'batch1c_cookie_gesture_feedback_test.dart',
        'batch1c_perf_and_router_test.dart',
        'batch1c_stats_and_parsers_test.dart',
        'batch2a_parsers_and_time_1826_test.dart',
        'calendar_layout_1815_test.dart',
        'concurrency_isolation_1825_test.dart',
        'coursework_grouping_1808_test.dart',
        'coursework_grouping_ui_1808_test.dart',
        'display_cache_1805_test.dart',
        'exam_display_projection_1801_test.dart',
        'exam_presentation_1801_test.dart',
        'exam_schedule_views_1802_test.dart',
        'exam_timeline_card_1803_test.dart',
        'home_calendar_layout_1802_test.dart',
        'home_course_labels_1815_test.dart',
        'home_filter_accessibility_1815_test.dart',
        'home_query_fix_1804_test.dart',
        'home_scope_fixes_1805_test.dart',
        'home_scope_sort_1806_test.dart',
        'home_unfinished_1807_test.dart',
        'journal_secondary_pages_1811_test.dart',
        'phase1_ui_evidence_test.dart',
        'phase2_ui_test.dart',
        'phase3_ui_test.dart',
        'pr33_display_regression_test.dart',
        'sync_and_exam_boundary_190_test.dart',
        'sync_issue_presentation_1805_test.dart',
        'ui_stabilization_1825_test.dart',
        'v1830_calendar_m5_test.dart',
        'v1830_manual_detail_m6_test.dart',
        'v1830_notification_m7_test.dart',
        'v1830_readability_localization_test.dart',
        'v1832_manual_agenda_swipe_test.dart',
        'v1833_course_term_and_promo_test.dart',
        'v1833_ui_and_notification_test.dart',
        'v1834_ui_polish_and_course_grouping_test.dart',
        'v3_deadline_detail_test.dart',
        'v3_pagination_preview_test.dart',
        'v3_returned_reopen_integration_test.dart',
        'widget_exam_timeline_1801_test.dart',
      };
      final snapshotPattern = RegExp(
        r'(?:^v\d|^batch\d|^pr\d|^phase\d|^aud\d|_\d{3,4}_test\.dart$)',
      );
      final newSnapshotFiles =
          testDir
              .listSync()
              .whereType<File>()
              .map((f) => f.uri.pathSegments.last)
              .where(
                (name) =>
                    name.endsWith('_test.dart') &&
                    snapshotPattern.hasMatch(name) &&
                    !legacySnapshotNamedTests.contains(name),
              )
              .toList()
            ..sort();
      expect(
        newSnapshotFiles,
        isEmpty,
        reason:
            'Name new test files after the domain/module under test rather than '
            'version, batch, phase, or PR numbers.',
      );
    },
  );
}
