import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'fake JournalScope contract pairs stay in their assigned part files',
    () {
      final supportDir = Directory('${Directory.current.path}/test/support');
      final rootFile = File('${supportDir.path}/fake_journal_scope.dart');
      const expectedParts = <String, List<String>>{
        'fake_journal_scope_session.dart': <String>[
          'DelegatingSessionAuthActions',
          '_StubSessionActions',
        ],
        'fake_journal_scope_display.dart': <String>[
          'DelegatingDisplayPreferencesActions',
          '_StubDisplayActions',
        ],
        'fake_journal_scope_sync.dart': <String>[
          'DelegatingSyncStatusFeed',
          '_StubSyncFeed',
        ],
        'fake_journal_scope_reminders.dart': <String>[
          'DelegatingReminderSettingsActions',
          '_StubReminderActions',
        ],
        'fake_journal_scope_cloud_sync.dart': <String>[
          'DelegatingCloudSyncActions',
          '_StubCloudSyncActions',
        ],
        'fake_journal_scope_home.dart': <String>[
          'DelegatingHomeCourseworkFeed',
          '_StubHomeFeed',
        ],
        'fake_journal_scope_course_catalog.dart': <String>[
          'DelegatingCourseCatalogActions',
          '_StubCourseCatalogActions',
        ],
        'fake_journal_scope_manual_notebook.dart': <String>[
          'DelegatingManualNotebookActions',
          '_StubNotebookActions',
        ],
      };

      List<String> declaredClasses(String source) => RegExp(
        r'^class\s+([A-Za-z_][A-Za-z0-9_]*)',
        multiLine: true,
      ).allMatches(source).map((match) => match.group(1)!).toList();

      final rootSource = rootFile.readAsStringSync();
      final declaredParts = RegExp(
        r"^part\s+'([^']+)';",
        multiLine: true,
      ).allMatches(rootSource).map((match) => match.group(1)!).toList();
      expect(declaredParts, orderedEquals(expectedParts.keys));

      for (final entry in expectedParts.entries) {
        final partFile = File('${supportDir.path}/${entry.key}');
        expect(partFile.existsSync(), isTrue, reason: entry.key);
        final source = partFile.readAsStringSync();
        expect(source, isNot(matches(RegExp(r'^import\s', multiLine: true))));
        expect(declaredClasses(source), orderedEquals(entry.value));
        for (final className in entry.value) {
          expect(declaredClasses(rootSource), isNot(contains(className)));
        }
      }
    },
  );
}
