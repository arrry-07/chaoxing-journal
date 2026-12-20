import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('journal design-system roles stay in their assigned part files', () {
    final appDir = Directory('${Directory.current.path}/lib/src/app');
    final rootFile = File('${appDir.path}/journal.dart');
    const expectedParts = <String, List<String>>{
      'journal_theme.dart': <String>[
        'JournalRadius',
        'Journal',
        'JournalPalette',
      ],
      'journal_layout.dart': <String>['JournalLayout'],
      'journal_widgets.dart': <String>[
        'JournalTabTitleScale',
        'JournalHeading',
        'CourseMark',
      ],
    };

    List<String> declaredClasses(String source) => RegExp(
      r'\bclass\s+([A-Za-z_][A-Za-z0-9_]*)',
      multiLine: true,
    ).allMatches(source).map((match) => match.group(1)!).toList();

    final rootSource = rootFile.readAsStringSync();
    final declaredParts = RegExp(
      r"^part\s+'([^']+)';",
      multiLine: true,
    ).allMatches(rootSource).map((match) => match.group(1)!).toList();
    expect(declaredParts, orderedEquals(expectedParts.keys));
    expect(declaredClasses(rootSource), isEmpty);

    for (final entry in expectedParts.entries) {
      final partFile = File('${appDir.path}/${entry.key}');
      expect(partFile.existsSync(), isTrue, reason: entry.key);
      final source = partFile.readAsStringSync();
      expect(source, isNot(matches(RegExp(r'^import\s', multiLine: true))));
      expect(declaredClasses(source), orderedEquals(entry.value));
      for (final className in entry.value) {
        expect(declaredClasses(rootSource), isNot(contains(className)));
      }
    }

    final widgetsSource = File(
      '${appDir.path}/journal_widgets.dart',
    ).readAsStringSync();
    expect(widgetsSource, contains('final _courseIconRules'));
    expect(widgetsSource, contains('IconData courseIconFor(String name)'));
  });
}
